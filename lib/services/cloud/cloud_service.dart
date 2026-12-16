import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:math";

import "package:crypto/crypto.dart";
import "package:flow/constants.dart";
import "package:flow/services/cloud/cloud_sync_service.dart";
import "package:flutter/foundation.dart";
import "package:home_widget/home_widget.dart";
import "package:logging/logging.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:sign_in_with_apple/sign_in_with_apple.dart";
import "package:supabase_flutter/supabase_flutter.dart";
import "package:uuid/uuid.dart";

final Logger _log = Logger("CloudService");

/// Connection details of the user's Flow Cloud (a Supabase project).
///
/// Can be baked into the build with
/// `--dart-define=FLOW_CLOUD_URL=... --dart-define=FLOW_CLOUD_ANON_KEY=...`
/// or entered by the user in Preferences › Flow Cloud.
class CloudConfig {
  final String url;
  final String anonKey;

  const CloudConfig({required this.url, required this.anonKey});

  static const String _builtInUrl = String.fromEnvironment("FLOW_CLOUD_URL");
  static const String _builtInAnonKey = String.fromEnvironment(
    "FLOW_CLOUD_ANON_KEY",
  );

  static const String _urlKey = "flow.cloud.url";
  static const String _anonKeyKey = "flow.cloud.anonKey";

  bool get isValid =>
      Uri.tryParse(url)?.hasScheme == true && anonKey.trim().isNotEmpty;

  String get ingestUrl =>
      "${url.replaceAll(RegExp(r"/+$"), "")}"
      "/functions/v1/ingest";

  static Future<CloudConfig?> load() async {
    if (_builtInUrl.isNotEmpty && _builtInAnonKey.isNotEmpty) {
      return const CloudConfig(url: _builtInUrl, anonKey: _builtInAnonKey);
    }

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? url = prefs.getString(_urlKey);
    final String? anonKey = prefs.getString(_anonKeyKey);
    if (url == null || anonKey == null) return null;

    final CloudConfig config = CloudConfig(url: url, anonKey: anonKey);
    return config.isValid ? config : null;
  }

  Future<void> save() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_urlKey, url.trim());
    await prefs.setString(_anonKeyKey, anonKey.trim());
  }

  static bool get isBuiltIn =>
      _builtInUrl.isNotEmpty && _builtInAnonKey.isNotEmpty;
}

/// Entry point for everything Flow Cloud: configuration, sign in, personal
/// ingest tokens (Apple Pay / Gmail) and kicking off [CloudSyncService].
class CloudService {
  static CloudService? _instance;

  factory CloudService() => _instance ??= CloudService._internal();

  CloudService._internal();

  CloudConfig? _config;
  CloudConfig? get config => _config;

  final ValueNotifier<User?> user = ValueNotifier<User?>(null);

  bool get isConfigured => _config != null;
  bool get isSignedIn => user.value != null;

  SupabaseClient get client => Supabase.instance.client;

  StreamSubscription<AuthState>? _authSubscription;

  String? _deviceId;

  /// Stable per-install identifier, used as the `writer` of pushed changes.
  Future<String> deviceId() async {
    if (_deviceId != null) return _deviceId!;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    _deviceId = prefs.getString("flow.cloud.deviceId");
    if (_deviceId == null) {
      _deviceId = "${Platform.operatingSystem}:${const Uuid().v4()}";
      await prefs.setString("flow.cloud.deviceId", _deviceId!);
    }
    return _deviceId!;
  }

  /// Safe to call on every launch; does nothing until a config exists.
  Future<void> initialize() async {
    try {
      final CloudConfig? config = await CloudConfig.load();
      if (config == null) {
        _log.fine("Flow Cloud is not configured");
        return;
      }
      await _connect(config);
    } catch (e, stackTrace) {
      _log.severe("Failed to initialize Flow Cloud", e, stackTrace);
    }
  }

  Future<void> configure(CloudConfig config) async {
    if (!config.isValid) {
      throw ArgumentError("Invalid Flow Cloud URL or key");
    }
    if (_config != null &&
        (_config!.url != config.url || _config!.anonKey != config.anonKey)) {
      // supabase_flutter can only be initialized once per process
      await config.save();
      throw StateError("restartRequired");
    }
    await config.save();
    await _connect(config);
  }

  Future<void> _connect(CloudConfig config) async {
    if (_config != null) return;

    await Supabase.initialize(url: config.url, publishableKey: config.anonKey);
    _config = config;
    user.value = client.auth.currentUser;

    _authSubscription = client.auth.onAuthStateChange.listen((state) {
      final User? previous = user.value;
      user.value = state.session?.user;

      if (user.value != null && previous?.id != user.value!.id) {
        unawaited(_onSignedIn());
      } else if (user.value == null) {
        unawaited(CloudSyncService().stop());
      }
    });

    if (user.value != null) {
      unawaited(_onSignedIn());
    }
  }

  /// True while waiting for the user to choose, on the first sign-in of this
  /// device, between replacing local data with the cloud's or merging both.
  final ValueNotifier<bool> pendingFirstSync = ValueNotifier<bool>(false);

  Future<void> _onSignedIn() async {
    try {
      final String userId = user.value!.id;
      if (await CloudSyncService.hasSyncedBefore(userId) ||
          !await CloudSyncService().remoteHasData()) {
        await CloudSyncService().start();
        return;
      }
      pendingFirstSync.value = true;
    } catch (e, stackTrace) {
      _log.severe("Failed to start sync after sign in", e, stackTrace);
    }
  }

  Future<void> resolveFirstSync({required bool replaceLocal}) async {
    pendingFirstSync.value = false;
    if (replaceLocal) {
      await CloudSyncService().replaceLocalWithCloud();
    } else {
      await CloudSyncService().start();
    }
  }

  Future<void> updatePassword(String password) =>
      client.auth.updateUser(UserAttributes(password: password));

  /// Deep link the OAuth provider returns to. `flow-mn` is already registered
  /// on iOS and Android (Info.plist / AndroidManifest.xml); add it to
  /// Supabase › Authentication › URL Configuration › Redirect URLs.
  static const String oauthRedirect = "flow-mn://login-callback/";

  /// Google sign-in through Supabase OAuth (PKCE). Opens the browser and
  /// comes back via [oauthRedirect]; supabase_flutter picks up the session.
  Future<void> signInWithGoogle() async {
    await client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: oauthRedirect,
      authScreenLaunchMode: LaunchMode.inAppBrowserView,
    );
  }

  /// Native "Sign in with Apple" sheet on iOS; browser OAuth elsewhere.
  Future<void> signInWithApple() async {
    if (!Platform.isIOS) {
      await client.auth.signInWithOAuth(
        OAuthProvider.apple,
        redirectTo: oauthRedirect,
        authScreenLaunchMode: LaunchMode.inAppBrowserView,
      );
      return;
    }

    // Apple receives the hashed nonce, Supabase verifies the raw one
    final Random random = Random.secure();
    final String rawNonce = base64Url.encode(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    final String hashedNonce = sha256.convert(utf8.encode(rawNonce)).toString();

    final AuthorizationCredentialAppleID credential =
        await SignInWithApple.getAppleIDCredential(
          scopes: [AppleIDAuthorizationScopes.email],
          nonce: hashedNonce,
        );

    final String? idToken = credential.identityToken;
    if (idToken == null) {
      throw const AuthException("Apple didn't return an identity token");
    }

    await client.auth.signInWithIdToken(
      provider: OAuthProvider.apple,
      idToken: idToken,
      nonce: rawNonce,
    );
  }

  Future<void> resetPassword(String email) => client.auth.resetPasswordForEmail(
    email.trim(),
    redirectTo: oauthRedirect,
  );

  Future<void> signIn({required String email, required String password}) =>
      client.auth.signInWithPassword(email: email.trim(), password: password);

  /// Returns true when the account is ready, false when the user must confirm
  /// their e-mail first.
  Future<bool> signUp({required String email, required String password}) async {
    final AuthResponse response = await client.auth.signUp(
      email: email.trim(),
      password: password,
    );
    return response.session != null;
  }

  Future<void> signOut() async {
    pendingFirstSync.value = false;
    await CloudSyncService().stop();
    await client.auth.signOut();
    await _clearIngestBridge();
  }

  /// Creates a personal token for Apple Pay / Gmail ingestion. The plain token
  /// is only returned once; the server stores its hash.
  Future<String> createIngestToken(String name) async {
    final dynamic token = await client.rpc(
      "create_ingest_token",
      params: {"token_name": name},
    );
    return token as String;
  }

  /// Hands the ingest URL + token to the native "Log Card Payment" intent
  /// through the shared App Group, so Apple Pay automations post directly to
  /// the cloud.
  Future<void> enableApplePayCloudIngest() async {
    if (!Platform.isIOS) return;
    final String token = await createIngestToken("iPhone · Apple Pay");
    await HomeWidget.setAppGroupId(iOSAppGroupId);
    await HomeWidget.saveWidgetData<String>(
      "flowCloudIngestUrl",
      _config!.ingestUrl,
    );
    await HomeWidget.saveWidgetData<String>("flowCloudIngestToken", token);
  }

  Future<bool> isApplePayCloudIngestEnabled() async {
    if (!Platform.isIOS) return false;
    await HomeWidget.setAppGroupId(iOSAppGroupId);
    final String? token = await HomeWidget.getWidgetData<String>(
      "flowCloudIngestToken",
    );
    return token?.startsWith("flw_") == true;
  }

  Future<void> _clearIngestBridge() async {
    if (!Platform.isIOS) return;
    try {
      await HomeWidget.setAppGroupId(iOSAppGroupId);
      await HomeWidget.saveWidgetData<String>("flowCloudIngestToken", null);
    } catch (e) {
      _log.warning("Failed to clear Apple Pay ingest token", e);
    }
  }

  void dispose() {
    _authSubscription?.cancel();
  }
}
