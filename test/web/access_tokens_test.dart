import "package:flow/web/cloud_store.dart";
import "package:flow/web/pages/automation_page.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("token kinds map to scopes and back", () {
    expect(TokenKind.claudeWrite.scopes, ["mcp:read", "mcp:write"]);
    expect(TokenKind.of({"scopes": null}), TokenKind.ingest);
    expect(TokenKind.of({}), TokenKind.ingest);
    expect(
      TokenKind.of({
        "scopes": ["mcp:read"],
      }),
      TokenKind.claudeRead,
    );
    expect(
      TokenKind.of({
        "scopes": ["mcp:read", "mcp:write"],
      }),
      TokenKind.claudeWrite,
    );
    expect(TokenKind.ingest.isClaude, isFalse);
  });

  test("Claude Code command points at the MCP function", () {
    expect(
      claudeMcpCommand("https://x.supabase.co", "flw_abc"),
      'claude mcp add --transport http flow https://x.supabase.co/functions/v1/mcp --header "Authorization: Bearer flw_abc"',
    );
  });

  testWidgets("create token dialog returns name and kind", (tester) async {
    ({String name, TokenKind kind})? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog(
              context: context,
              builder: (_) => const CreateTokenDialog(),
            ),
            child: const Text("open"),
          ),
        ),
      ),
    );
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();

    expect(find.byType(RadioListTile<TokenKind>), findsNWidgets(3));
    await tester.tap(find.byType(RadioListTile<TokenKind>).last);
    await tester.pumpAndSettle();
    // The suggested name follows the kind
    expect(find.widgetWithText(TextField, "Claude Code"), findsOneWidget);

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(result?.kind, TokenKind.claudeWrite);
    expect(result?.name, "Claude Code");
  });
}
