// Flow Web: serverless companion of the Flow app.
//
// Build:  flutter build web -t lib/web/main_web.dart \
//           --dart-define=FLOW_CLOUD_URL=https://xxxx.supabase.co \
//           --dart-define=FLOW_CLOUD_ANON_KEY=sb_publishable_...
//
// ObjectBox (the app's local database) doesn't run in browsers, so the web
// app reads and writes the user's Flow Cloud directly; the mobile app keeps
// its offline-first database and syncs with the same cloud.
import "package:flow/web/cloud_store.dart";
import "package:flow/web/pages/home_shell.dart";
import "package:flow/web/pages/login_page.dart";
import "package:flow/web/web_theme.dart";
import "package:flutter/material.dart";
import "package:flutter_localizations/flutter_localizations.dart";
import "package:supabase_flutter/supabase_flutter.dart";

const String _url = String.fromEnvironment("FLOW_CLOUD_URL");
const String _anonKey = String.fromEnvironment("FLOW_CLOUD_ANON_KEY");

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (_url.isEmpty || _anonKey.isEmpty) {
    runApp(const _MissingConfigApp());
    return;
  }

  await Supabase.initialize(url: _url, publishableKey: _anonKey);
  runApp(const FlowWebApp());
}

class FlowWebApp extends StatelessWidget {
  const FlowWebApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "Flow",
      debugShowCheckedModeBanner: false,
      theme: buildWebTheme(dark: false),
      darkTheme: buildWebTheme(dark: true),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale("es"), Locale("en")],
      home: StreamBuilder<AuthState>(
        stream: Supabase.instance.client.auth.onAuthStateChange,
        builder: (context, _) {
          final Session? session =
              Supabase.instance.client.auth.currentSession;
          if (session == null) return const LoginPage();
          return HomeShell(
            key: ValueKey(session.user.id),
            store: CloudStore(Supabase.instance.client),
          );
        },
      ),
    );
  }
}

class _MissingConfigApp extends StatelessWidget {
  const _MissingConfigApp();

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: buildWebTheme(dark: false),
    home: const Scaffold(
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(24.0),
          child: Text(
            "Flow Web was built without FLOW_CLOUD_URL / FLOW_CLOUD_ANON_KEY.\n"
            "See docs/cloud/README.md.",
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}
