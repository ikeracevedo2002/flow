import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/pages/accounts_page.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:supabase_flutter/supabase_flutter.dart";

CloudStore _store() => CloudStore(
  SupabaseClient(
    "http://localhost",
    "anon",
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  ),
);

Finder _field(String text) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.controller?.text == text,
);

void main() {
  test("numbers as people type them", () {
    expect(parseUserNumber("9,25"), 9.25);
    expect(parseUserNumber("9.25"), 9.25);
    expect(parseUserNumber("5.230.400"), 5230400);
    expect(parseUserNumber("5.230"), 5230);
    expect(parseUserNumber("1.234,56"), 1234.56);
    expect(parseUserNumber("1,234.56"), 1234.56);
    expect(parseUserNumber(" -250,5 "), -250.5);
    expect(parseUserNumber("9,25 %"), 9.25);
    expect(parseUserNumber("abc"), isNull);
    expect(parseUserNumber(""), isNull);
  });

  test("a yield takes the newest rate", () {
    final AccountYield accountYield = AccountYield.fromRows(
      {
        "account_uuid": "nu",
        "enabled": true,
        "email_keywords": ["nu.com.co", "Cajitas"],
      },
      [
        {
          "account_uuid": "nu",
          "annual_rate": 9.25,
          "effective_from": "2026-05-06",
          "source": "email",
        },
        {
          "account_uuid": "nu",
          "annual_rate": 9.5,
          "effective_from": "2026-04-01",
          "source": "manual",
        },
      ],
    );
    expect(accountYield.annualRate, 9.25);
    expect(accountYield.rateSince, DateTime(2026, 5, 6));
    expect(accountYield.rateSource, "email");
    expect(accountYield.emailKeywords, ["nu.com.co", "Cajitas"]);

    final AccountYield noRate = AccountYield.fromRows({
      "account_uuid": "x",
      "email_keywords": null,
    }, const []);
    expect(noRate.annualRate, isNull);
    expect(noRate.enabled, isTrue);
  });

  testWidgets("accounts show their rate; the dialog edits it", (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final CloudStore store = _store();
    store.debugLoad([
      CloudRow(
        type: "account",
        uuid: "nu",
        rev: 1,
        deleted: false,
        data: {
          "uuid": "nu",
          "name": "Nu Cajitas",
          "currency": "COP",
          "type": "savings",
          "sortOrder": 0,
        },
      ),
    ]);
    store.yields["nu"] = AccountYield(
      accountUuid: "nu",
      emailKeywords: const ["nu.com.co", "Cajitas"],
      annualRate: 9.25,
      rateSince: DateTime(2026, 5, 6),
      rateSource: "email",
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AccountsPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining("9.25 % E.A."), findsOneWidget);

    await tester.tap(find.text("Nu Cajitas"));
    await tester.pumpAndSettle();
    expect(find.text("Earns interest"), findsOneWidget);
    expect(_field("9.25"), findsOneWidget);
    expect(_field("nu.com.co, Cajitas"), findsOneWidget);
    expect(find.textContaining("read from an e-mail"), findsOneWidget);

    // An invalid rate is caught before saving
    await tester.enterText(_field("9.25"), "abc");
    await tester.tap(find.text("Save"));
    await tester.pump();
    expect(find.text("Enter the rate, e.g. 9.25"), findsOneWidget);

    await tester.tap(find.text("Update balance"));
    await tester.pumpAndSettle();
    expect(find.text("The difference is interest"), findsOneWidget);
    expect(find.textContaining("Nu Cajitas's balance in Flow"), findsOneWidget);
  });
}
