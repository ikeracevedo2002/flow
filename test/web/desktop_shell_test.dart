import "package:flow/web/cloud_store.dart";
import "package:flow/web/desktop/desktop_shell.dart";
import "package:flow/web/web_theme.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:supabase_flutter/supabase_flutter.dart";

import "demo_data.dart";

void main() {
  testWidgets("desktop shell shows the dashboard and the table", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final CloudStore store = CloudStore(
      SupabaseClient(
        "http://localhost",
        "anon",
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      ),
    );
    store.debugLoad(demoRows(DateTime(2026, 12, 19, 16)));

    await tester.pumpWidget(
      MaterialApp(
        theme: buildWebTheme(dark: false),
        home: DesktopShell(client: store.client, store: store),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Cash flow"), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pumpAndSettle();
    expect(find.text("DATE"), findsOneWidget);
    expect(find.text("Mercadona"), findsWidgets);

    await tester.tap(find.text("Apple Store").first);
    await tester.pumpAndSettle();
    expect(find.text("Edit transaction"), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text("Edit transaction"), findsNothing);
  });
}
