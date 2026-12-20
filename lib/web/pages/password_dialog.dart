import "package:flow/web/web_strings.dart";
import "package:flutter/material.dart";
import "package:supabase_flutter/supabase_flutter.dart";

/// Whether the signed-in user can already sign in with e-mail and password
/// (and not only with Google).
bool hasPassword(User? user) =>
    user?.identities?.any((identity) => identity.provider == "email") ?? false;

/// Sign-in methods of the user, e.g. "Google · E-mail".
String signInMethods(User? user) {
  final List<String> methods = [
    for (final UserIdentity identity in user?.identities ?? const [])
      switch (identity.provider) {
        "google" => "Google",
        "email" => S.get("password.methodEmail"),
        final String other => other,
      },
  ];
  return methods.toSet().join(" · ");
}

/// Sets a password for the account, so someone who signed up with Google can
/// also sign in with the same e-mail and a password (and the other way
/// round: Supabase links both to the same account by the e-mail).
Future<void> showPasswordDialog(BuildContext context, SupabaseClient client) =>
    showDialog<void>(
      context: context,
      builder: (context) => _PasswordDialog(client: client),
    );

class _PasswordDialog extends StatefulWidget {
  final SupabaseClient client;

  const _PasswordDialog({required this.client});

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final TextEditingController _password = TextEditingController();
  final TextEditingController _repeat = TextEditingController();
  final TextEditingController _code = TextEditingController();

  /// Set when Supabase asks to confirm with a code sent by e-mail.
  bool _needsCode = false;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final String password = _password.text;
    final String? problem = password.length < 8
        ? S.get("password.tooShort")
        : password != _repeat.text
        ? S.get("password.mismatch")
        : _needsCode && _code.text.trim().isEmpty
        ? S.get("password.codeRequired")
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    final NavigatorState navigator = Navigator.of(context);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      await widget.client.auth.updateUser(
        UserAttributes(
          password: password,
          nonce: _needsCode ? _code.text.trim() : null,
        ),
      );
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text(S.get("password.saved"))));
    } on AuthException catch (e) {
      if (e.code == ErrorCode.reauthenticationNeeded.code && !_needsCode) {
        // Sessions that aren't recent must confirm with an e-mailed code
        await widget.client.auth.reauthenticate();
        setState(() => _needsCode = true);
      } else {
        setState(
          () => _error = e.code == ErrorCode.samePassword.code
              ? S.get("password.same")
              : e.code == ErrorCode.weakPassword.code
              ? S.get("password.weak")
              : e.message,
        );
      }
    } catch (e) {
      setState(() => _error = "$e");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final User? user = widget.client.auth.currentUser;
    final bool existing = hasPassword(user);
    final TextTheme text = Theme.of(context).textTheme;

    return AlertDialog(
      title: Text(S.get(existing ? "password.change" : "password.create")),
      content: SizedBox(
        width: 420.0,
        child: AutofillGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14.0,
            children: [
              Text(
                S
                    .get(
                      existing ? "password.changeHint" : "password.createHint",
                    )
                    .replaceAll("{email}", user?.email ?? ""),
                style: text.bodyMedium,
              ),
              if (signInMethods(user).isNotEmpty)
                Text(
                  "${S.get("password.methods")}: ${signInMethods(user)}",
                  style: text.bodySmall,
                ),
              TextField(
                controller: _password,
                autofocus: true,
                obscureText: _obscure,
                autofillHints: const [AutofillHints.newPassword],
                decoration: InputDecoration(
                  labelText: S.get("newPassword"),
                  helperText: S.get("password.tooShort"),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              TextField(
                controller: _repeat,
                obscureText: _obscure,
                autofillHints: const [AutofillHints.newPassword],
                decoration: InputDecoration(
                  labelText: S.get("password.repeat"),
                ),
                onSubmitted: (_) => _save(),
              ),
              if (_needsCode) ...[
                Text(S.get("password.codeSent"), style: text.bodySmall),
                TextField(
                  controller: _code,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  decoration: InputDecoration(
                    labelText: S.get("password.code"),
                  ),
                  onSubmitted: (_) => _save(),
                ),
              ],
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(S.get("cancel")),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(S.get("save")),
        ),
      ],
    );
  }
}
