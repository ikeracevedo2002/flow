import "dart:async";
import "dart:io";

import "package:flow/l10n/flow_localizations.dart";
import "package:flow/services/cloud/cloud_service.dart";
import "package:flow/services/cloud/cloud_sync_service.dart";
import "package:flow/theme/helpers.dart";
import "package:flow/widgets/general/frame.dart";
import "package:flow/widgets/general/info_text.dart";
import "package:flow/widgets/general/list_header.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:material_symbols_icons_flow/symbols.dart";
import "package:moment_dart/moment_dart.dart";
import "package:supabase_flutter/supabase_flutter.dart" show User;

/// Preferences › Flow Cloud: connect to the user's Supabase project, sign in,
/// sync with the web app, and set up Apple Pay / Gmail ingestion.
class CloudPreferencesPage extends StatefulWidget {
  const CloudPreferencesPage({super.key});

  @override
  State<CloudPreferencesPage> createState() => _CloudPreferencesPageState();
}

class _CloudPreferencesPageState extends State<CloudPreferencesPage> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _anonKey = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();

  bool _busy = false;
  bool _applePayCloud = false;

  @override
  void initState() {
    super.initState();
    _url.text = CloudService().config?.url ?? "";
    _anonKey.text = CloudService().config?.anonKey ?? "";
    unawaited(_refreshApplePay());
  }

  @override
  void dispose() {
    _url.dispose();
    _anonKey.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _refreshApplePay() async {
    final bool enabled = await CloudService().isApplePayCloudIngestEnabled();
    if (mounted) setState(() => _applePayCloud = enabled);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      final String message = e is StateError && e.message == "restartRequired"
          ? "preferences.cloud.restartRequired".t(context)
          : e.toString();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text("preferences.cloud".t(context))),
      body: SafeArea(
        child: ValueListenableBuilder<User?>(
          valueListenable: CloudService().user,
          builder: (context, user, _) => ListView(
            padding: const EdgeInsets.only(bottom: 24.0),
            children: [
              Frame(
                child: InfoText(
                  child: Text("preferences.cloud.description".t(context)),
                ),
              ),
              const SizedBox(height: 16.0),
              if (!CloudService().isConfigured)
                ..._buildConfigure(context)
              else if (user == null)
                ..._buildSignIn(context)
              else
                ..._buildConnected(context, user),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildConfigure(BuildContext context) => [
    ListHeader("preferences.cloud.server".t(context)),
    Frame(
      child: Column(
        spacing: 12.0,
        children: [
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: "Supabase URL",
              hintText: "https://xxxx.supabase.co",
            ),
          ),
          TextField(
            controller: _anonKey,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: "Publishable (anon) key",
            ),
          ),
          FilledButton(
            onPressed: () => _run(
              () => CloudService().configure(
                CloudConfig(url: _url.text.trim(), anonKey: _anonKey.text),
              ),
            ),
            child: Text("preferences.cloud.connect".t(context)),
          ),
        ],
      ),
    ),
  ];

  List<Widget> _buildSignIn(BuildContext context) => [
    ListHeader("preferences.cloud.account".t(context)),
    Frame(
      child: AutofillGroup(
        child: Column(
          spacing: 12.0,
          children: [
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: InputDecoration(
                labelText: "preferences.cloud.email".t(context),
              ),
            ),
            TextField(
              controller: _password,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              decoration: InputDecoration(
                labelText: "preferences.cloud.password".t(context),
              ),
            ),
            Row(
              spacing: 12.0,
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () => _run(() async {
                      await CloudService().signIn(
                        email: _email.text,
                        password: _password.text,
                      );
                      await _offerReplaceIfNeeded();
                    }),
                    child: Text("preferences.cloud.signIn".t(context)),
                  ),
                ),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _run(() async {
                      final bool ready = await CloudService().signUp(
                        email: _email.text,
                        password: _password.text,
                      );
                      if (!ready && mounted) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(
                            content: Text(
                              "preferences.cloud.confirmEmail".t(this.context),
                            ),
                          ),
                        );
                      }
                    }),
                    child: Text("preferences.cloud.signUp".t(context)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  ];

  /// On a device that already has data, signing in to an account that also
  /// has data would otherwise merge both. Let the user pick.
  Future<void> _offerReplaceIfNeeded() async {
    if (!await CloudSyncService().remoteHasData() || !mounted) return;

    final bool? replace = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text("preferences.cloud.existingData".t(context)),
        content: Text("preferences.cloud.existingData.description".t(context)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text("preferences.cloud.existingData.merge".t(context)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text("preferences.cloud.existingData.replace".t(context)),
          ),
        ],
      ),
    );

    if (replace == true) {
      await CloudSyncService().replaceLocalWithCloud();
    }
  }

  List<Widget> _buildConnected(BuildContext context, User user) => [
    ListHeader("preferences.cloud.account".t(context)),
    ListTile(
      leading: const Icon(Symbols.cloud_done_rounded),
      title: Text(user.email ?? user.id),
      subtitle: Text(CloudService().config?.url ?? ""),
      trailing: TextButton(
        onPressed: () => _run(() async {
          await CloudService().signOut();
          await _refreshApplePay();
        }),
        child: Text("preferences.cloud.signOut".t(context)),
      ),
    ),
    ListenableBuilder(
      listenable: Listenable.merge([
        CloudSyncService().status,
        CloudSyncService().lastSyncedAt,
        CloudSyncService().lastError,
      ]),
      builder: (context, _) {
        final CloudSyncStatus status = CloudSyncService().status.value;
        final DateTime? last = CloudSyncService().lastSyncedAt.value;
        final String? error = CloudSyncService().lastError.value;

        return ListTile(
          leading: status == CloudSyncStatus.syncing
              ? const SizedBox.square(
                  dimension: 24.0,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : Icon(
                  status == CloudSyncStatus.error
                      ? Symbols.sync_problem_rounded
                      : Symbols.sync_rounded,
                  color: status == CloudSyncStatus.error
                      ? context.flowColors.expense
                      : null,
                ),
          title: Text("preferences.cloud.syncNow".t(context)),
          subtitle: Text(
            error ??
                (last == null
                    ? "preferences.cloud.neverSynced".t(context)
                    : "preferences.cloud.lastSynced".t(
                        context,
                        last.toMoment().calendar(),
                      )),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => unawaited(CloudSyncService().syncNow()),
        );
      },
    ),
    const SizedBox(height: 24.0),
    ListHeader("preferences.cloud.automaticPayments".t(context)),
    if (Platform.isIOS)
      SwitchListTile(
        secondary: const Icon(Symbols.contactless_rounded),
        title: Text("preferences.cloud.applePay".t(context)),
        subtitle: Text("preferences.cloud.applePay.description".t(context)),
        value: _applePayCloud,
        onChanged: _applePayCloud
            ? null
            : (_) => _run(() async {
                await CloudService().enableApplePayCloudIngest();
                await _refreshApplePay();
              }),
      ),
    ListTile(
      leading: const Icon(Symbols.key_rounded),
      title: Text("preferences.cloud.createToken".t(context)),
      subtitle: Text("preferences.cloud.createToken.description".t(context)),
      onTap: () => _run(() async {
        final String token = await CloudService().createIngestToken(
          "Gmail / Shortcuts",
        );
        await Clipboard.setData(ClipboardData(text: token));
        if (!mounted) return;
        await showDialog<void>(
          context: this.context,
          builder: (context) => AlertDialog(
            title: Text("preferences.cloud.createToken".t(context)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12.0,
              children: [
                SelectableText(token),
                Text(
                  "preferences.cloud.createToken.copied".t(context),
                  style: context.textTheme.bodySmall,
                ),
                SelectableText(
                  "Endpoint: ${CloudService().config!.ingestUrl}",
                  style: context.textTheme.bodySmall,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text("general.done".t(context)),
              ),
            ],
          ),
        );
      }),
    ),
  ];
}
