import "dart:convert";

import "package:flow/services/cloud/ai_settings.dart";
import "package:flow/widgets/cloud/ai_settings_card.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:supabase_flutter/supabase_flutter.dart";

// A slice of https://opencode.ai/inference/go/v1/models
final Map<String, dynamic> catalog = {
  "data": [
    {
      "id": "muse-ember-1.1",
      "name": "Muse Ember 1.1",
      "type": "chat",
      "modalities": {
        "input": ["text", "image/png"],
      },
      "capabilities": {
        "reasoning": {
          "effort": ["low", "high"],
        },
      },
    },
    {
      "id": "deepseek-v4.1-flash",
      "name": "DeepSeek V4.1 Flash 1214",
      "type": "chat",
      "modalities": {
        "input": ["text", "image/jpeg"],
      },
      "capabilities": {
        "reasoning": {
          "effort": ["low", "high", "max"],
        },
      },
    },
    {
      "id": "text-only",
      "name": "Text Only",
      "type": "chat",
      "modalities": {
        "input": ["text"],
      },
    },
    {
      "id": "text-embedding-3-small",
      "type": "embedding",
      "modalities": {
        "input": ["text"],
      },
    },
  ],
};

class _FakeRepository extends AiSettingsRepository {
  AiSettings settings;
  final List<String> calls = [];

  _FakeRepository(this.settings)
    : super(
        SupabaseClient(
          "http://localhost",
          "anon",
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
        httpClient: MockClient(
          (_) async => http.Response(jsonEncode(catalog), 200),
        ),
      );

  @override
  Future<AiSettings> load() async => settings;

  @override
  Future<String?> saveApiKey(String apiKey) async {
    calls.add("key:$apiKey");
    settings = AiSettings(keyHint: apiKey.substring(apiKey.length - 4));
    return settings.keyHint;
  }

  @override
  Future<void> saveCapability(
    AiSettings current,
    AiCapability capability,
    bool enabled,
  ) async {
    calls.add("${capability.key}=$enabled");
    settings = AiSettings(
      capabilities: {...current.capabilities, capability.key: enabled},
    );
  }
}

void main() {
  test("only image-capable chat models are offered, sorted by name", () async {
    final List<OpenCodeModel> models = await _FakeRepository(
      const AiSettings(),
    ).fetchImageModels();

    expect(models.map((model) => model.id), [
      "deepseek-v4.1-flash",
      "muse-ember-1.1",
    ]);
    expect(models.first.supportsHighReasoning, isTrue);
  });

  testWidgets("shows the defaults and saves a key without showing it", (
    tester,
  ) async {
    final _FakeRepository repository = _FakeRepository(const AiSettings());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiSettingsCard(repository: repository, strings: (k) => k),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("DeepSeek V4.1 Flash 1214 · default"), findsWidgets);
    expect(find.text("Muse Ember 1.1 · default"), findsWidgets);
    expect(find.text("noKey"), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, " sk-test-1234 ");
    await tester.tap(find.text("saveKey"));
    await tester.pumpAndSettle();

    expect(repository.calls, ["key: sk-test-1234 "]);
    expect(find.text("keyStored"), findsOneWidget);
    expect(find.textContaining("sk-test"), findsNothing);

    // Let the snack bar time out
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  test("capabilities have defaults and requirements", () {
    const AiSettings defaults = AiSettings();
    expect(defaults.isEnabled(AiCapability.createTransactions), isTrue);
    expect(defaults.isEnabled(AiCapability.assignCategories), isTrue);
    expect(defaults.isEnabled(AiCapability.createCategories), isFalse);

    const AiSettings noAssign = AiSettings(
      capabilities: {"assign_categories": false, "create_categories": true},
    );
    expect(noAssign.chosen(AiCapability.createCategories), isTrue);
    expect(noAssign.isEnabled(AiCapability.createCategories), isFalse);
  });

  testWidgets("capabilities can be switched one by one", (tester) async {
    final _FakeRepository repository = _FakeRepository(const AiSettings());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiSettingsCard(repository: repository, strings: (k) => k),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    SwitchListTile tile(String name) => tester.widget<SwitchListTile>(
      find.ancestor(
        of: find.text("cap.$name"),
        matching: find.byType(SwitchListTile),
      ),
    );
    expect(tile("createTransactions").value, isTrue);
    expect(tile("createCategories").value, isFalse);

    await tester.tap(find.text("cap.createCategories"));
    await tester.pumpAndSettle();
    expect(repository.calls, ["create_categories=true"]);
    expect(tile("createCategories").value, isTrue);

    // Without assigning categories, creating them is blocked
    await tester.tap(find.text("cap.assignCategories"));
    await tester.pumpAndSettle();
    expect(repository.calls.last, "assign_categories=false");
    expect(tile("createCategories").value, isFalse);
    expect(tile("createCategories").onChanged, isNull);
    expect(find.textContaining("cap.requires"), findsOneWidget);

    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });
}
