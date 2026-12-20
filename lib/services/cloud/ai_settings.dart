import "dart:convert";

import "package:http/http.dart" as http;
import "package:supabase_flutter/supabase_flutter.dart";

/// A model of the OpenCode Go catalog that Flow can use to read e-mails.
class OpenCodeModel {
  final String id;
  final String name;

  /// Reasoning efforts the model supports, e.g. `["low", "high"]`.
  final List<String> efforts;

  const OpenCodeModel({
    required this.id,
    required this.name,
    this.efforts = const [],
  });

  bool get supportsHighReasoning => efforts.contains("high");

  /// Reads one entry of the catalog. Returns null unless it is a chat model
  /// that accepts images, the only kind Flow offers.
  static OpenCodeModel? fromCatalogJson(Map<String, dynamic> json) {
    final Object? inputs = (json["modalities"] as Map?)?["input"];
    final bool acceptsImages =
        inputs is List &&
        inputs.any((input) => input is String && input.startsWith("image/"));
    final Object? id = json["id"];
    if (id is! String || json["type"] != "chat" || !acceptsImages) {
      return null;
    }

    final Object? efforts =
        ((json["capabilities"] as Map?)?["reasoning"] as Map?)?["effort"];
    return OpenCodeModel(
      id: id,
      name: json["name"] as String? ?? id,
      efforts: efforts is List ? efforts.map((e) => "$e").toList() : const [],
    );
  }
}

/// Something the user lets the AI do, stored in
/// `ingest_settings.ai_capabilities` under [key]. The server reads the same
/// keys and defaults (`readCapabilities` in llm_extract.ts).
enum AiCapability {
  /// Read e-mails and receipts the rules can't, and create transactions.
  createTransactions("create_transactions", true),

  /// Pick one of the user's categories when no merchant rule applies.
  assignCategories("assign_categories", true),

  /// Create a category when none fits. Needs [assignCategories].
  createCategories("create_categories", false, requires: assignCategories);

  final String key;
  final bool defaultValue;
  final AiCapability? requires;

  const AiCapability(this.key, this.defaultValue, {this.requires});
}

/// What the user configured. Null models mean the defaults.
class AiSettings {
  /// Last 4 characters of the saved API key, or null if there is none.
  final String? keyHint;
  final String? model;
  final String? fallbackModel;

  /// Stored choices; missing ones take [AiCapability.defaultValue].
  final Map<String, bool> capabilities;

  const AiSettings({
    this.keyHint,
    this.model,
    this.fallbackModel,
    this.capabilities = const {},
  });

  /// The user's choice for [capability], ignoring what it requires.
  bool chosen(AiCapability capability) =>
      capabilities[capability.key] ?? capability.defaultValue;

  /// Whether the AI actually does it: chosen, and what it needs is on.
  bool isEnabled(AiCapability capability) =>
      chosen(capability) &&
      (capability.requires == null || isEnabled(capability.requires!));
}

/// Reads and saves the user's AI settings for reading bank e-mails: their
/// own OpenCode Go API key and the models to use.
///
/// The key is write-only: it is saved through the `set_llm_api_key` function
/// and only its last 4 characters can be read back.
class AiSettingsRepository {
  /// "DeepSeek V4.1 Flash 1214"
  static const String defaultModel = "deepseek-v4.1-flash";

  /// "Muse Ember 1.1"
  static const String defaultFallbackModel = "muse-ember-1.1";

  static final Uri modelsUrl = Uri.parse(
    "https://opencode.ai/inference/go/v1/models",
  );

  /// Where users get an API key and see the plans.
  static final Uri docsUrl = Uri.parse("https://opencode.ai/docs/go/");

  final SupabaseClient client;
  final http.Client _http;

  AiSettingsRepository(this.client, {http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  /// Image-capable models of OpenCode Go, sorted by name.
  Future<List<OpenCodeModel>> fetchImageModels() async {
    final http.Response response = await _http.get(modelsUrl);
    if (response.statusCode != 200) {
      throw http.ClientException(
        "OpenCode Go models: HTTP ${response.statusCode}",
        modelsUrl,
      );
    }
    final Object? data = (jsonDecode(response.body) as Map)["data"];
    return [
      for (final Object? entry in data is List ? data : const [])
        if (entry is Map<String, dynamic>)
          ?OpenCodeModel.fromCatalogJson(entry),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<AiSettings> load() async {
    final (Object? hint, Map<String, dynamic>? settings) = await (
      client.rpc("llm_api_key_hint"),
      client
          .from("ingest_settings")
          .select("llm_model, llm_fallback_model, ai_capabilities")
          .maybeSingle(),
    ).wait;
    final Object? capabilities = settings?["ai_capabilities"];
    return AiSettings(
      keyHint: hint as String?,
      model: settings?["llm_model"] as String?,
      fallbackModel: settings?["llm_fallback_model"] as String?,
      capabilities: {
        if (capabilities is Map)
          for (final MapEntry(:key, :value) in capabilities.entries)
            if (key is String && value is bool) key: value,
      },
    );
  }

  /// Saves the key and returns its last 4 characters.
  Future<String?> saveApiKey(String apiKey) async =>
      await client.rpc("set_llm_api_key", params: {"api_key": apiKey.trim()})
          as String?;

  Future<void> removeApiKey() =>
      client.rpc("set_llm_api_key", params: {"api_key": ""});

  /// Turns one capability on or off, keeping the others as they are.
  Future<void> saveCapability(
    AiSettings current,
    AiCapability capability,
    bool enabled,
  ) async {
    final String? userId = client.auth.currentUser?.id;
    if (userId == null) throw const AuthException("Not signed in");
    await client.from("ingest_settings").upsert({
      "user_id": userId,
      "ai_capabilities": {...current.capabilities, capability.key: enabled},
    });
  }

  /// Saves the models; a null or default value stores "use the default".
  Future<void> saveModels({String? model, String? fallbackModel}) async {
    final String? userId = client.auth.currentUser?.id;
    if (userId == null) throw const AuthException("Not signed in");
    await client.from("ingest_settings").upsert({
      "user_id": userId,
      "llm_model": model == defaultModel ? null : model,
      "llm_fallback_model": fallbackModel == defaultFallbackModel
          ? null
          : fallbackModel,
    });
  }
}
