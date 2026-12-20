import "package:flow/data/flow_icon.dart";
import "package:flow/data/setup/default_accounts.dart";
import "package:flow/data/setup/default_categories.dart";
import "package:flow/entity/account.dart";
import "package:flow/entity/category.dart";
import "package:flow/web/cloud_store.dart";
import "package:flow/web/pages/accounts_page.dart";
import "package:flow/web/presets.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:supabase_flutter/supabase_flutter.dart";

CloudStore _store() => CloudStore(
  SupabaseClient(
    "http://localhost",
    "anon",
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  ),
)..debugLoad(const []);

void main() {
  test("account and category JSON round-trip through the app's models", () {
    final CloudStore store = _store();
    final Map<String, dynamic> account = store.accountJson(
      uuid: "a1",
      name: "  BBVA ",
      currency: "EUR",
      iconCode: iconCodeOf(accountIcons.first),
      type: "savings",
      excludeFromTotalBalance: true,
    );
    final Account parsed = Account.fromJson(account);
    expect(parsed.name, "BBVA");
    expect(parsed.uuid, "a1");
    expect(parsed.accountType, AccountType.savings);
    expect(parsed.excludeFromTotalBalance, isTrue);
    expect(parsed.icon, isA<IconFlowIcon>());
    expect(parsed.toJson().keys.toSet(), account.keys.toSet());

    final Map<String, dynamic> category = store.categoryJson(
      uuid: "c1",
      name: "Café",
      iconCode: emojiIconCode("☕x"),
    );
    final Category parsedCategory = Category.fromJson(category);
    expect(parsedCategory.uuid, "c1");
    expect(parsedCategory.iconCode, "CharacterFlowIcon:☕");
    expect(parsedCategory.toJson().keys.toSet(), category.keys.toSet());
  });

  test("presets match the app's setup (uuids and icons)", () {
    expect(
      accountPresets.map((p) => (p.uuid, iconCodeOf(p.icon))),
      getAccountPresets("EUR").map((a) => (a.uuid, a.iconCode)),
    );
    expect(
      categoryPresets.map((p) => (p.uuid, iconCodeOf(p.icon))),
      getCategoryPresets().map((c) => (c.uuid, c.iconCode)),
    );
  });

  test("names are unique ignoring case and spaces", () {
    final CloudStore store = _store()
      ..debugLoad([
        CloudRow(
          type: "account",
          uuid: "a1",
          rev: 1,
          deleted: false,
          data: {"name": "Principal", "sortOrder": 4},
        ),
      ]);
    expect(store.withName("account", " principal "), isNotNull);
    expect(store.withName("account", "Principal", exceptUuid: "a1"), isNull);
    expect(
      store.accountJson(
        uuid: "n",
        name: "x",
        currency: "EUR",
        iconCode: "",
      )["sortOrder"],
      5,
    );
  });

  testWidgets("an empty cloud offers the quick setup", (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AccountsPage(store: _store())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Start by creating your accounts"), findsOneWidget);
    expect(find.text("Main"), findsOneWidget);
    await tester.tap(find.text("New account"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Save"));
    await tester.pump();
    expect(find.text("Enter a name"), findsOneWidget);
  });
}
