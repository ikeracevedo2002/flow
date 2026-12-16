import "dart:async";
import "dart:io";

import "package:flow/l10n/flow_localizations.dart";
import "package:flow/services/cloud/ai_settings.dart";
import "package:flow/services/cloud/cloud_service.dart";
import "package:flow/services/cloud/cloud_sync_service.dart";
import "package:flow/services/cloud/receipt_scanner.dart";
import "package:flow/theme/helpers.dart";
import "package:flow/widgets/cloud/ai_settings_card.dart";
import "package:flow/widgets/cloud/scan_receipt_dialog.dart";
import "package:flow/widgets/general/frame.dart";
import "package:flow/widgets/general/info_text.dart";
import "package:flow/widgets/general/list_header.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:material_symbols_icons_flow/symbols.dart";
import "package:moment_dart/moment_dart.dart";
import "package:simple_icons_flow/simple_icons_flow.dart";
import "package:supabase_flutter/supabase_flutter.dart" show User;

/// Preferences › Flow Cloud: connect to the user's Supabase project, sign in,
/// sync with the web app, and set up Apple Pay / Gmail ingestion.
class CloudPreferencesPage extends StatefulWidget {
  const CloudPreferencesPage({super.key});

  @override
  State<CloudPreferencesPage> createState() => _CloudPreferencesPageState();
}

class _CloudPreferencesPageState extends State<CloudPreferencesPage> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _anonKey = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();

  bool _busy = false;
  bool _applePayCloud = false;
  late final AiSettingsRepository _ai = AiSettingsRepository(
    CloudService().client,
  );

  @override
  void initState() {
    super.initState();
    _url.text = CloudService().config?.url ?? "";
    _anonKey.text = CloudService().config?.anonKey ?? "";
    unawaited(_refreshApplePay());
  }

  @override
  void dispose() {
    _url.dispose();
    _anonKey.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _refreshApplePay() async {
    final bool enabled = await CloudService().isApplePayCloudIngestEnabled();
    if (mounted) setState(() => _applePayCloud = enabled);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      final String message = e is StateError && e.message == "restartRequired"
          ? "preferences.cloud.restartRequired".t(context)
          : e.toString();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text("preferences.cloud".t(context))),
      body: SafeArea(
        child: ValueListenableBuilder<User?>(
          valueListenable: CloudService().user,
          builder: (context, user, _) => ListView(
            padding: const EdgeInsets.only(bottom: 24.0),
            children: [
              Frame(
                child: InfoText(
                  child: Text("preferences.cloud.description".t(context)),
                ),
              ),
              const SizedBox(height: 16.0),
              if (!CloudService().isConfigured)
                ..._buildConfigure(context)
              else if (user == null)
                ..._buildSignIn(context)
              else
                ..._buildConnected(context, user),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildConfigure(BuildContext context) => [
    ListHeader("preferences.cloud.server".t(context)),
    Frame(
      child: Column(
        spacing: 12.0,
        children: [
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: "Supabase URL",
              hintText: "https://xxxx.supabase.co",
            ),
          ),
          TextField(
            controller: _anonKey,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: "Publishable (anon) key",
            ),
          ),
          FilledButton(
            onPressed: () => _run(
              () => CloudService().configure(
                CloudConfig(url: _url.text.trim(), anonKey: _anonKey.text),
              ),
            ),
            child: Text("preferences.cloud.connect".t(context)),
          ),
        ],
      ),
    ),
  ];

  List<Widget> _buildSignIn(BuildContext context) => [
    ListHeader("preferences.cloud.account".t(context)),
    Frame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12.0,
        children: [
          FilledButton.tonalIcon(
            onPressed: () => _run(CloudService().signInWithGoogle),
            icon: const Icon(SimpleIcons.google),
            label: Text("preferences.cloud.continueWithGoogle".t(context)),
          ),
          Row(
            spacing: 12.0,
            children: [
              const Expanded(child: Divider()),
              Text(
                "preferences.cloud.orWithEmail".t(context),
                style: context.textTheme.bodySmall,
              ),
              const Expanded(child: Divider()),
            ],
          ),
          AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12.0,
              children: [
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(
                    labelText: "preferences.cloud.email".t(context),
                  ),
                ),
                TextField(
                  controller: _password,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: "preferences.cloud.password".t(context),
                  ),
                ),
              ],
            ),
          ),
          Row(
            spacing: 12.0,
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: () => _run(
                    () => CloudService().signIn(
                      email: _email.text,
                      password: _password.text,
                    ),
                  ),
                  child: Text("preferences.cloud.signIn".t(context)),
                ),
              ),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _run(() async {
                    final bool ready = await CloudService().signUp(
                      email: _email.text,
                      password: _password.text,
                    );
                    if (!ready) _toast("preferences.cloud.confirmEmail");
                  }),
                  child: Text("preferences.cloud.signUp".t(context)),
                ),
              ),
            ],
          ),
          TextButton(
            onPressed: () => _run(() async {
              if (!_email.text.contains("@")) {
                _toast("preferences.cloud.email");
                return;
              }
              await CloudService().resetPassword(_email.text);
              _toast("preferences.cloud.resetPassword.sent");
            }),
            child: Text("preferences.cloud.resetPassword".t(context)),
          ),
        ],
      ),
    ),
  ];

  void _toast(String key) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(key.t(context))));
  }

  Future<void> _changePassword() async {
    final TextEditingController controller = TextEditingController();
    final String? password = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text("preferences.cloud.changePassword".t(context)),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofillHints: const [AutofillHints.newPassword],
          decoration: InputDecoration(
            labelText: "preferences.cloud.password".t(context),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text("general.cancel".t(context)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text("general.save".t(context)),
          ),
        ],
      ),
    );
    controller.dispose();
    if (password == null || password.length < 6) return;
    await _run(() async {
      await CloudService().updatePassword(password);
      _toast("preferences.cloud.changePassword.done");
    });
  }

  /// First sign-in on a device whose cloud already has data: replace this
  /// device's data with the cloud's, or merge both.
  Widget _buildFirstSyncChoice(BuildContext context) => Frame(
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8.0,
          children: [
            Text(
              "preferences.cloud.existingData".t(context),
              style: context.textTheme.titleMedium,
            ),
            Text("preferences.cloud.existingData.description".t(context)),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8.0,
              children: [
                TextButton(
                  onPressed: () => _run(
                    () => CloudService().resolveFirstSync(replaceLocal: false),
                  ),
                  child: Text(
                    "preferences.cloud.existingData.merge".t(context),
                  ),
                ),
                FilledButton(
                  onPressed: () => _run(
                    () => CloudService().resolveFirstSync(replaceLocal: true),
                  ),
                  child: Text(
                    "preferences.cloud.existingData.replace".t(context),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  List<Widget> _buildConnected(BuildContext context, User user) => [
    ValueListenableBuilder<bool>(
      valueListenable: CloudService().pendingFirstSync,
      builder: (context, pending, _) =>
          pending ? _buildFirstSyncChoice(context) : const SizedBox.shrink(),
    ),
    ListHeader("preferences.cloud.account".t(context)),
    ListTile(
      leading: const Icon(Symbols.cloud_done_rounded),
      title: Text(user.email ?? user.id),
      subtitle: Text(CloudService().config?.url ?? ""),
      trailing: TextButton(
        onPressed: () => _run(() async {
          await CloudService().signOut();
          await _refreshApplePay();
        }),
        child: Text("preferences.cloud.signOut".t(context)),
      ),
    ),
    ListTile(
      leading: const Icon(Symbols.password_rounded),
      title: Text("preferences.cloud.changePassword".t(context)),
      onTap: _changePassword,
    ),
    ListenableBuilder(
      listenable: Listenable.merge([
        CloudSyncService().status,
        CloudSyncService().lastSyncedAt,
        CloudSyncService().lastError,
      ]),
      builder: (context, _) {
        final CloudSyncStatus status = CloudSyncService().status.value;
        final DateTime? last = CloudSyncService().lastSyncedAt.value;
        final String? error = CloudSyncService().lastError.value;

        return ListTile(
          leading: status == CloudSyncStatus.syncing
              ? const SizedBox.square(
                  dimension: 24.0,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : Icon(
                  status == CloudSyncStatus.error
                      ? Symbols.sync_problem_rounded
                      : Symbols.sync_rounded,
                  color: status == CloudSyncStatus.error
                      ? context.flowColors.expense
                      : null,
                ),
          title: Text("preferences.cloud.syncNow".t(context)),
          subtitle: Text(
            error ??
                (last == null
                    ? "preferences.cloud.neverSynced".t(context)
                    : "preferences.cloud.lastSynced".t(
                        context,
                        last.toMoment().calendar(),
                      )),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => unawaited(CloudSyncService().syncNow()),
        );
      },
    ),
    const SizedBox(height: 24.0),
    ListHeader("preferences.cloud.automaticPayments".t(context)),
    if (Platform.isIOS)
      SwitchListTile(
        secondary: const Icon(Symbols.contactless_rounded),
        title: Text("preferences.cloud.applePay".t(context)),
        subtitle: Text("preferences.cloud.applePay.description".t(context)),
        value: _applePayCloud,
        onChanged: _applePayCloud
            ? null
            : (_) => _run(() async {
                await CloudService().enableApplePayCloudIngest();
                await _refreshApplePay();
              }),
      ),
    ListTile(
      leading: const Icon(Symbols.document_scanner_rounded),
      title: Text("preferences.cloud.receipt.scan".t(context)),
      subtitle: Text("preferences.cloud.receipt.scanDescription".t(context)),
      onTap: () => unawaited(
        scanReceipt(
          context,
          scanner: ReceiptScanner(CloudService().client),
          strings: (key) => "preferences.cloud.receipt.$key".t(context),
        ),
      ),
    ),
    ListTile(
      leading: const Icon(Symbols.key_rounded),
      title: Text("preferences.cloud.createToken".t(context)),
      subtitle: Text("preferences.cloud.createToken.description".t(context)),
      onTap: () => _run(() async {
        final String token = await CloudService().createIngestToken(
          "Gmail / Shortcuts",
        );
        await Clipboard.setData(ClipboardData(text: token));
        if (!mounted) return;
        await showDialog<void>(
          context: this.context,
          builder: (context) => AlertDialog(
            title: Text("preferences.cloud.createToken".t(context)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12.0,
              children: [
                SelectableText(token),
                Text(
                  "preferences.cloud.createToken.copied".t(context),
                  style: context.textTheme.bodySmall,
                ),
                SelectableText(
                  "Endpoint: ${CloudService().config!.ingestUrl}",
                  style: context.textTheme.bodySmall,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text("general.done".t(context)),
              ),
            ],
          ),
        );
      }),
    ),
    const SizedBox(height: 24.0),
    ListHeader("preferences.cloud.ai".t(context)),
    Frame(
      child: AiSettingsCard(
        key: ValueKey(user.id),
        repository: _ai,
        strings: (key) => "preferences.cloud.ai.$key".t(context),
      ),
    ),
  ];
}
