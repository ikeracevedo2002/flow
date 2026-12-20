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

  static String get _redirect => Uri.base.origin + Uri.base.path;

  /// Full-page redirect to the provider; Supabase brings the user back here
  /// and supabase_flutter exchanges the PKCE code for a session.
  Future<void> _oauth(OAuthProvider provider) async {
    try {
      await Supabase.instance.client.auth.signInWithOAuth(
        provider,
        redirectTo: _redirect,
      );
    } on AuthException catch (e) {
      setState(() => _message = e.message);
    }
  }

  Future<void> _resetPassword() async {
    if (!_email.text.contains("@")) {
      setState(() => _message = S.get("email"));
      return;
    }
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(
        _email.text.trim(),
        redirectTo: _redirect,
      );
      setState(() => _message = S.get("resetSent"));
    } on AuthException catch (e) {
      setState(() => _message = e.message);
    }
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
          emailRedirectTo: _redirect,
        );
        // An existing e-mail (e.g. a Google account) comes back without
        // identities: nothing was created and no e-mail is sent
        if (response.user?.identities?.isEmpty ?? false) {
          _message = S.get("login.exists");
        } else if (response.session == null) {
          _message = S.get("confirmEmail");
        }
      } else {
        await auth.signInWithPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    } on AuthException catch (e) {
      _message = e.code == "invalid_credentials"
          ? S.get("login.invalid")
          : e.code == ErrorCode.userAlreadyExists.code
          ? S.get("login.exists")
          : e.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    final Widget form = Center(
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
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _oauth(OAuthProvider.google),
                  icon: const GoogleLogo(),
                  label: Text(S.get("continueGoogle")),
                ),
                Row(
                  spacing: 12.0,
                  children: [
                    const Expanded(child: Divider()),
                    Text(S.get("orEmail"), style: theme.textTheme.bodySmall),
                    const Expanded(child: Divider()),
                  ],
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
                  Text(
                    _message!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                FilledButton(
                  onPressed: _busy ? null : () => _submit(signUp: false),
                  child: Text(S.get("signIn")),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _submit(signUp: true),
                  child: Text(S.get("signUp")),
                ),
                TextButton(
                  onPressed: _busy ? null : _resetPassword,
                  child: Text(S.get("forgotPassword")),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < 900.0
            ? form
            : Row(
                children: [
                  const Expanded(child: _BrandPanel()),
                  Expanded(child: form),
                ],
              ),
      ),
    );
  }
}

/// The left half of the sign-in page on wide screens: what Flow does.
class _BrandPanel extends StatelessWidget {
  const _BrandPanel();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.primary,
            Color.lerp(colors.primary, Colors.black, 0.45)!,
          ],
        ),
      ),
      padding: const EdgeInsets.all(56.0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 20.0,
            children: [
              Text(
                S.get("loginTagline"),
                style: theme.textTheme.displaySmall?.copyWith(
                  color: Colors.white,
                  fontSize: 40.0,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 8.0),
              for (final (IconData icon, String key) in const [
                (Icons.bolt_rounded, "loginPoint1"),
                (Icons.trending_up_rounded, "loginPoint2"),
                (Icons.sync_rounded, "loginPoint3"),
              ])
                Row(
                  spacing: 14.0,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8.0),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10.0),
                      ),
                      child: Icon(icon, color: Colors.white, size: 20.0),
                    ),
                    Expanded(
                      child: Text(
                        S.get(key),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Google's four-colour "G", drawn so no icon font is needed.
class GoogleLogo extends StatelessWidget {
  final double size;

  const GoogleLogo({super.key, this.size = 18.0});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _GooglePainter());
}

class _GooglePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double stroke = size.width * 0.2;
    final Rect rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );
    Paint arc(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    const double degree = 3.14159265 / 180;
    // Red top, yellow left, green bottom, blue right with its bar
    canvas
      ..drawArc(
        rect,
        -150 * degree,
        110 * degree,
        false,
        arc(const Color(0xFFEA4335)),
      )
      ..drawArc(
        rect,
        150 * degree,
        60 * degree,
        false,
        arc(const Color(0xFFFBBC05)),
      )
      ..drawArc(
        rect,
        50 * degree,
        100 * degree,
        false,
        arc(const Color(0xFF34A853)),
      )
      ..drawArc(
        rect,
        -10 * degree,
        60 * degree,
        false,
        arc(const Color(0xFF4285F4)),
      )
      ..drawRect(
        Rect.fromLTWH(
          size.width * 0.5,
          size.height * 0.5 - stroke / 2,
          size.width * 0.5,
          stroke,
        ),
        Paint()..color = const Color(0xFF4285F4),
      );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Shown after opening a password-reset link (Supabase `passwordRecovery`).
class SetPasswordPage extends StatefulWidget {
  final VoidCallback onDone;

  const SetPasswordPage({super.key, required this.onDone});

  @override
  State<SetPasswordPage> createState() => _SetPasswordPageState();
}

class _SetPasswordPageState extends State<SetPasswordPage> {
  final TextEditingController _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: _password.text),
      );
      widget.onDone();
    } on AuthException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380.0),
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16.0,
            children: [
              Text(
                S.get("newPassword"),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              TextField(
                controller: _password,
                obscureText: true,
                autofillHints: const [AutofillHints.newPassword],
                decoration: InputDecoration(labelText: S.get("password")),
                onSubmitted: (_) => _save(),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(S.get("save")),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
