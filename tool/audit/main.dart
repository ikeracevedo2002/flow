// UX audit preview: the web app with demo data and no backend.
// #login shows the sign-in page; ?dark for dark mode.
import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/lazy_fonts.dart";
import "package:flow/web/pages/home_shell.dart";
import "package:flow/web/pages/login_page.dart";
import "package:flow/web/web_theme.dart";
import "package:flutter/material.dart";
import "package:flutter_localizations/flutter_localizations.dart";
import "package:supabase_flutter/supabase_flutter.dart";

import "audit_data.dart";

class _AuditStore extends CloudStore {
  _AuditStore(super.client);

  @override
  Future<IngestSettings> loadIngestSettings() async => IngestSettings();
  @override
  Future<List<Map<String, dynamic>>> ingestTokens() async => [
    {
      "id": "1",
      "name": "Gmail",
      "token_hint": "a1b2",
      "created_at": "2026-12-01T10:00:00Z",
      "last_used_at": "2026-12-19T22:10:00Z",
      "revoked": false,
      "scopes": ["ingest"],
    },
    {
      "id": "2",
      "name": "Claude Code",
      "token_hint": "9f3e",
      "created_at": "2026-12-20T05:00:00Z",
      "last_used_at": null,
      "revoked": false,
      "scopes": ["mcp:read", "mcp:write"],
    },
  ];
  @override
  Future<List<Map<String, dynamic>>> ingestEvents() async => [
    {
      "received_at": "2026-12-19T22:10:00Z",
      "source": "email",
      "status": "imported",
      "summary": "RAPPI*RESTAURANTES · -48.900 COP",
      "transaction_uuid": "x",
    },
    {
      "received_at": "2026-12-19T19:02:00Z",
      "source": "email",
      "status": "ignored",
      "summary": "Not a payment: Tu extracto de noviembre",
      "transaction_uuid": null,
    },
    {
      "received_at": "2026-12-19T12:00:00Z",
      "source": "email",
      "status": "imported",
      "summary": "Tasa · Casa: 9,25 % E.A. · Moto: 9,25 % E.A.",
      "transaction_uuid": null,
    },
    {
      "received_at": "2026-12-18T09:40:00Z",
      "source": "apple_pay",
      "status": "duplicate",
      "summary": "Already processed",
      "transaction_uuid": null,
    },
  ];
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: "http://localhost:9", publishableKey: "audit");
  await initWebLocale();
  final bool dark = Uri.base.queryParameters.containsKey("dark");
  final bool login = Uri.base.fragment == "login";
  final SupabaseClient client = Supabase.instance.client;
  final CloudStore store = _AuditStore(client)
    ..debugLoad(auditRows(DateTime(2026, 12, 20, 11)));
  for (final String id in ["casa", "moto"]) {
    store.yields[id] = AccountYield(
      accountUuid: id,
      emailKeywords: const ["nu.com.co", "Cajitas"],
      annualRate: 9.25,
      rateSince: DateTime(2026, 12, 6),
      rateSource: "email",
    );
  }
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildWebTheme(dark: dark),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale("es"), Locale("en")],
      locale: const Locale("es"),
      home: login ? const LoginPage() : HomeShell(client: client, store: store),
    ),
  );
  preloadIconFonts();
}
