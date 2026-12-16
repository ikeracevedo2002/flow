import "package:flow/web/web_strings.dart";
import "package:flutter/material.dart";
import "package:supabase_flutter/supabase_flutter.dart";

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool signUp}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final GoTrueClient auth = Supabase.instance.client.auth;
    try {
      if (signUp) {
        final AuthResponse response = await auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
          emailRedirectTo: Uri.base.origin + Uri.base.path,
        );
        if (response.session == null) _message = S.get("confirmEmail");
      } else {
        await auth.signInWithPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    } on AuthException catch (e) {
      _message = e.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380.0),
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16.0,
                children: [
                  Image.asset("assets/images/flow.png", height: 72.0),
                  Text(
                    "Flow",
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium,
                  ),
                  Text(
                    S.get("signInHint"),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: InputDecoration(labelText: S.get("email")),
                  ),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(labelText: S.get("password")),
                    onSubmitted: (_) => _submit(signUp: false),
                  ),
                  if (_message != null)
                    Text(_message!, style: TextStyle(color: theme.colorScheme.error)),
                  FilledButton(
                    onPressed: _busy ? null : () => _submit(signUp: false),
                    child: Text(S.get("signIn")),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _submit(signUp: true),
                    child: Text(S.get("signUp")),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
