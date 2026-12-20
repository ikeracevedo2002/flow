import "package:flow/web/pages/password_dialog.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:supabase_flutter/supabase_flutter.dart";

User _user(List<String> providers) => User.fromJson({
  "id": "u1",
  "aud": "authenticated",
  "email": "someone@example.com",
  "created_at": "2026-12-01T00:00:00Z",
  "app_metadata": <String, dynamic>{},
  "user_metadata": <String, dynamic>{},
  "identities": [
    for (final String provider in providers)
      {
        "id": provider,
        "identity_id": provider,
        "user_id": "u1",
        "provider": provider,
        "identity_data": <String, dynamic>{},
        "created_at": "2026-12-01T00:00:00Z",
        "last_sign_in_at": "2026-12-01T00:00:00Z",
        "updated_at": "2026-12-01T00:00:00Z",
      },
  ],
})!;

void main() {
  test("knows whether the account has a password", () {
    expect(hasPassword(_user(["google"])), isFalse);
    expect(hasPassword(_user(["google", "email"])), isTrue);
    expect(hasPassword(null), isFalse);
    expect(
      signInMethods(_user(["google", "email"])),
      "Google · E-mail and password",
    );
  });

  testWidgets("validates before asking Supabase", (tester) async {
    final SupabaseClient client = SupabaseClient(
      "http://localhost",
      "anon",
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPasswordDialog(context, client),
            child: const Text("open"),
          ),
        ),
      ),
    );
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();
    expect(find.text("Create a password"), findsOneWidget);

    final Finder fields = find.byType(TextField);
    await tester.enterText(fields.at(0), "short");
    await tester.tap(find.text("Save"));
    await tester.pump();
    expect(find.text("At least 8 characters"), findsNWidgets(2));

    await tester.enterText(fields.at(0), "long-enough-1");
    await tester.enterText(fields.at(1), "different-1");
    await tester.tap(find.text("Save"));
    await tester.pump();
    expect(find.text("Passwords don't match"), findsOneWidget);
  });
}
