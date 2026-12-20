import "dart:async";

import "package:flow/services/cloud/ai_settings.dart";
import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/pages/transaction_dialog.dart";
import "package:flow/web/widgets/panel.dart";
import "package:flow/web/web_strings.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flow/widgets/cloud/ai_settings_card.dart";

const String _cloudUrl = String.fromEnvironment("FLOW_CLOUD_URL");

/// Apple Pay & Gmail ingestion: setup guide, import rules, access tokens and
/// a log of the payments that arrived.
class AutomationPage extends StatefulWidget {
  final CloudStore store;

  const AutomationPage({super.key, required this.store});

  @override
  State<AutomationPage> createState() => _AutomationPageState();
}

class _AutomationPageState extends State<AutomationPage> {
  IngestSettings? _settings;
  List<Map<String, dynamic>> _tokens = [];
  List<Map<String, dynamic>> _events = [];

  late final AiSettingsRepository _ai = AiSettingsRepository(
    widget.store.client,
  );

  final TextEditingController _ruleMatch = TextEditingController();
  String? _ruleCategory;
  final TextEditingController _cardName = TextEditingController();
  String? _cardAccount;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _ruleMatch.dispose();
    _cardName.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      widget.store.loadIngestSettings(),
      widget.store.ingestTokens(),
      widget.store.ingestEvents(),
    ]);
    if (!mounted) return;
    setState(() {
      _settings = results[0] as IngestSettings;
      _tokens = results[1] as List<Map<String, dynamic>>;
      _events = results[2] as List<Map<String, dynamic>>;
    });
  }

  Future<void> _saveSettings() async {
    await widget.store.saveIngestSettings(_settings!);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(S.get("saved"))));
    setState(() {});
  }

  Future<void> _createToken() async {
    final ({String name, TokenKind kind})? choice =
        await showDialog<({String name, TokenKind kind})>(
          context: context,
          builder: (context) => const CreateTokenDialog(),
        );
    if (choice == null) return;

    final String token = await widget.store.createAccessToken(
      choice.name,
      choice.kind,
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.get("createToken")),
        content: SizedBox(
          width: 560.0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12.0,
            children: [
              Text(S.get("tokenCreated")),
              _CopyField(value: token),
              if (choice.kind.isClaude) ...[
                const SizedBox(height: 4.0),
                Text(S.get("claudeCommand")),
                _CopyField(value: claudeMcpCommand(_cloudUrl, token)),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(S.get("save")),
          ),
        ],
      ),
    );
    await _load();
  }

  Map<String, dynamic>? _lastEvent(String source) {
    for (final Map<String, dynamic> event in _events) {
      if (event["source"] == source) return event;
    }
    return null;
  }

  String _eventStatus(String source) {
    final Map<String, dynamic>? event = _lastEvent(source);
    if (event == null) return S.get("integration.noEvents");
    return S
        .get("integration.lastEvent")
        .replaceAll(
          "{date}",
          formatDateTime(
            DateTime.parse(event["received_at"] as String).toLocal(),
          ),
        );
  }

  String _claudeStatus() {
    final List<Map<String, dynamic>> claude = [
      for (final Map<String, dynamic> token in _tokens)
        if (token["revoked"] != true && TokenKind.of(token).isClaude) token,
    ];
    if (claude.isEmpty) return S.get("integration.notConnected");
    final String? used = claude
        .map((t) => t["last_used_at"] as String?)
        .whereType<String>()
        .fold<String?>(null, (a, b) => a == null || b.compareTo(a) > 0 ? b : a);
    return used == null
        ? S.get("integration.connectedUnused")
        : S
              .get("integration.connected")
              .replaceAll(
                "{date}",
                formatDateTime(DateTime.parse(used).toLocal()),
              );
  }

  @override
  Widget build(BuildContext context) {
    final IngestSettings? settings = _settings;
    final ThemeData theme = Theme.of(context);
    final List<CloudRow> accounts = widget.store.accounts;
    final List<CloudRow> categories = widget.store.categories;

    if (settings == null) {
      return const Center(child: CircularProgressIndicator());
    }

    String nameOf(String type, String? key) =>
        widget.store.row(type, key)?.str("name") ?? key ?? S.get("none");

    Widget tab(List<Widget> children) => RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16.0, 20.0, 16.0, 32.0),
        children: children,
      ),
    );

    return DefaultTabController(
      length: 5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: S.get("tab.connections")),
              Tab(text: S.get("tab.rules")),
              Tab(text: S.get("tab.ai")),
              Tab(text: S.get("tokens")),
              Tab(text: S.get("activity")),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                tab([
                  _IntegrationCard(
                    icon: Icons.contactless_rounded,
                    title: S.get("applePaySetup"),
                    status: _eventStatus("apple_pay"),
                    active: _lastEvent("apple_pay") != null,
                    steps: S.get("applePaySteps"),
                    endpoint: (
                      "Shortcuts / API",
                      "$_cloudUrl/functions/v1/ingest",
                    ),
                  ),
                  _IntegrationCard(
                    icon: Icons.mail_rounded,
                    title: S.get("gmailSetup"),
                    status: _eventStatus("email"),
                    active: _lastEvent("email") != null,
                    steps: S.get("gmailSteps"),
                    endpoint: (
                      "FLOW_ENDPOINT",
                      "$_cloudUrl/functions/v1/ingest-email",
                    ),
                  ),
                  _IntegrationCard(
                    icon: Icons.auto_awesome_rounded,
                    title: S.get("claudeSetup"),
                    status: _claudeStatus(),
                    active: _tokens.any(
                      (t) => t["revoked"] != true && TokenKind.of(t).isClaude,
                    ),
                    steps: S.get("claudeSteps"),
                  ),
                ]),
                tab([
                  Text(
                    S.get("ingestSettings"),
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8.0),
                  DropdownButtonFormField<String?>(
                    initialValue: settings.defaultAccountUuid,
                    decoration: InputDecoration(
                      labelText: S.get("defaultAccount"),
                    ),
                    items: [
                      DropdownMenuItem(value: null, child: Text(S.get("none"))),
                      for (final CloudRow account in accounts)
                        DropdownMenuItem(
                          value: account.uuid,
                          child: Text(account.str("name") ?? ""),
                        ),
                    ],
                    onChanged: (value) {
                      settings.defaultAccountUuid = value;
                      unawaited(_saveSettings());
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(S.get("markPending")),
                    value: settings.markPending,
                    onChanged: (value) {
                      settings.markPending = value;
                      unawaited(_saveSettings());
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(S.get("dedupeWindow")),
                    trailing: DropdownButton<int>(
                      value: settings.dedupeWindowHours,
                      items: [
                        for (final int hours in {
                          6,
                          24,
                          48,
                          72,
                          settings.dedupeWindowHours,
                        })
                          DropdownMenuItem(
                            value: hours,
                            child: Text("$hours h"),
                          ),
                      ],
                      onChanged: (value) {
                        settings.dedupeWindowHours = value!;
                        unawaited(_saveSettings());
                      },
                    ),
                  ),
                  const SizedBox(height: 16.0),
                  Text(
                    S.get("cardAccounts"),
                    style: theme.textTheme.titleMedium,
                  ),
                  for (final MapEntry(key: card, value: account)
                      in settings.cardAccounts.entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.credit_card_rounded),
                      title: Text("$card → ${nameOf("account", account)}"),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () {
                          settings.cardAccounts.remove(card);
                          unawaited(_saveSettings());
                        },
                      ),
                    ),
                  _AddRuleRow(
                    text: _cardName,
                    textLabel: S.get("cardName"),
                    value: _cardAccount,
                    valueLabel: S.get("account"),
                    options: {
                      for (final CloudRow a in accounts)
                        a.uuid: a.str("name") ?? "",
                    },
                    onValueChanged: (value) =>
                        setState(() => _cardAccount = value),
                    onAdd: () {
                      if (_cardName.text.trim().isEmpty ||
                          _cardAccount == null) {
                        return;
                      }
                      settings.cardAccounts[_cardName.text.trim()] =
                          _cardAccount!;
                      _cardName.clear();
                      unawaited(_saveSettings());
                    },
                  ),
                  const SizedBox(height: 16.0),
                  Text(
                    S.get("merchantRules"),
                    style: theme.textTheme.titleMedium,
                  ),
                  for (final Map<String, String> rule in [
                    ...settings.merchantRules,
                  ])
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.storefront_rounded),
                      title: Text(
                        "“${rule["match"]}” → ${nameOf("category", rule["category"])}",
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () {
                          settings.merchantRules.remove(rule);
                          unawaited(_saveSettings());
                        },
                      ),
                    ),
                  _AddRuleRow(
                    text: _ruleMatch,
                    textLabel: S.get("merchantContains"),
                    value: _ruleCategory,
                    valueLabel: S.get("category"),
                    options: {
                      for (final CloudRow c in categories)
                        c.uuid: c.str("name") ?? "",
                    },
                    onValueChanged: (value) =>
                        setState(() => _ruleCategory = value),
                    onAdd: () {
                      if (_ruleMatch.text.trim().isEmpty ||
                          _ruleCategory == null) {
                        return;
                      }
                      settings.merchantRules.add({
                        "match": _ruleMatch.text.trim(),
                        "category": _ruleCategory!,
                      });
                      _ruleMatch.clear();
                      unawaited(_saveSettings());
                    },
                  ),
                ]),
                tab([
                  AiSettingsCard(
                    repository: _ai,
                    strings: (key) => S.get("ai.$key"),
                  ),
                ]),
                tab([
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          S.get("tokens"),
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _createToken,
                        icon: const Icon(Icons.key_rounded),
                        label: Text(S.get("createToken")),
                      ),
                    ],
                  ),
                  for (final Map<String, dynamic> token in _tokens)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        TokenKind.of(token).isClaude
                            ? Icons.auto_awesome_rounded
                            : Icons.key_rounded,
                      ),
                      title: Text(
                        "${token["name"]}  ·  flw_…${token["token_hint"]}",
                      ),
                      subtitle: Text(
                        token["revoked"] == true
                            ? S.get("revoked")
                            : "${S.get("tokenKind.${TokenKind.of(token).name}")} · ${S.get("lastUsed")}: ${token["last_used_at"] == null ? S.get("never") : formatDateTime(DateTime.parse(token["last_used_at"] as String).toLocal())}",
                      ),
                      trailing: token["revoked"] == true
                          ? null
                          : TextButton(
                              onPressed: () async {
                                await widget.store.revokeIngestToken(
                                  token["id"] as String,
                                );
                                await _load();
                              },
                              child: Text(S.get("revoke")),
                            ),
                    ),
                ]),
                tab([
                  if (_events.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16.0),
                      child: Text(S.get("noActivity")),
                    ),
                  for (final Map<String, dynamic> event in _events)
                    _EventTile(store: widget.store, event: event),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One activity entry, in words: "Importado · Gmail · 19 dic 22:10".
class _EventTile extends StatelessWidget {
  final CloudStore store;
  final Map<String, dynamic> event;

  const _EventTile({required this.store, required this.event});

  /// The server writes summaries in English; the common ones are translated.
  static String summaryOf(String summary) {
    if (summary == "Already processed") return S.get("event.alreadyProcessed");
    const String notPayment = "Not a payment: ";
    if (summary.startsWith(notPayment)) {
      return "${S.get("event.notPayment")}: ${summary.substring(notPayment.length)}";
    }
    return summary;
  }

  @override
  Widget build(BuildContext context) {
    final String status = event["status"] as String? ?? "";
    final String source = event["source"] as String? ?? "";
    final CloudRow? tx = store.row(
      "transaction",
      event["transaction_uuid"] as String?,
    );
    final ColorScheme colors = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        switch (status) {
          "imported" => Icons.check_circle_rounded,
          "duplicate" => Icons.merge_rounded,
          "ignored" => Icons.do_not_disturb_on_rounded,
          _ => Icons.error_rounded,
        },
        color: switch (status) {
          "imported" => colors.primary,
          "failed" || "error" => colors.error,
          _ => mutedColor(context),
        },
      ),
      title: Text(summaryOf(event["summary"] as String? ?? "")),
      subtitle: Text(
        [
          S.get("eventStatus.$status"),
          S.get("eventSource.$source"),
          formatDateTime(
            DateTime.parse(event["received_at"] as String).toLocal(),
          ),
        ].join(" · "),
      ),
      trailing: tx == null || tx.isTransactionDeleted
          ? null
          : TextButton(
              onPressed: () =>
                  showTransactionDialog(context, store, existing: tx),
              child: Text(S.get("open")),
            ),
    );
  }
}

/// An integration with its state, and how to set it up (folded once it
/// works).
class _IntegrationCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String status;
  final bool active;
  final String steps;
  final (String, String)? endpoint;

  const _IntegrationCard({
    required this.icon,
    required this.title,
    required this.status,
    required this.active,
    required this.steps,
    this.endpoint,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color dot = active ? Colors.green.shade600 : mutedColor(context);
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 12.0),
      clipBehavior: Clip.antiAlias,
      color: theme.colorScheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14.0),
        side: BorderSide(color: hairlineColor(context)),
      ),
      child: ExpansionTile(
        initiallyExpanded: !active,
        shape: const Border(),
        leading: Icon(icon, color: theme.colorScheme.primary),
        title: Text(title, style: theme.textTheme.titleMedium),
        subtitle: Row(
          spacing: 6.0,
          children: [
            Icon(Icons.circle, size: 8.0, color: dot),
            Flexible(child: Text(status)),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 16.0),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(steps, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
          if (endpoint case (final String label, final String url)) ...[
            const SizedBox(height: 12.0),
            Text(label, style: theme.textTheme.labelLarge),
            _CopyField(value: url),
          ],
        ],
      ),
    );
  }
}

/// Asks for a token's name and what it's for.
class CreateTokenDialog extends StatefulWidget {
  const CreateTokenDialog({super.key});

  @override
  State<CreateTokenDialog> createState() => CreateTokenDialogState();
}

class CreateTokenDialogState extends State<CreateTokenDialog> {
  final TextEditingController _name = TextEditingController(text: "Gmail");
  TokenKind _kind = TokenKind.ingest;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _pick(TokenKind? kind) {
    if (kind == null) return;
    // Keep a name the user typed; swap the suggested one
    if (_name.text == "Gmail" || _name.text == "Claude Code") {
      _name.text = kind.isClaude ? "Claude Code" : "Gmail";
    }
    setState(() => _kind = kind);
  }

  void _submit() => Navigator.pop(context, (name: _name.text, kind: _kind));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(S.get("createToken")),
    content: SizedBox(
      width: 420.0,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(labelText: S.get("tokenName")),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 16.0),
          Text(
            S.get("tokenKind"),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          RadioGroup<TokenKind>(
            groupValue: _kind,
            onChanged: _pick,
            child: Column(
              children: [
                for (final TokenKind kind in TokenKind.values)
                  RadioListTile<TokenKind>(
                    contentPadding: EdgeInsets.zero,
                    value: kind,
                    title: Text(S.get("tokenKind.${kind.name}")),
                    subtitle: kind == TokenKind.claudeWrite
                        ? Text(S.get("tokenKind.claudeWriteHint"))
                        : null,
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(S.get("cancel")),
      ),
      FilledButton(onPressed: _submit, child: Text(S.get("createToken"))),
    ],
  );
}

class _CopyField extends StatelessWidget {
  final String value;

  const _CopyField({required this.value});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: SelectableText(
          value,
          style: const TextStyle(fontFamily: "monospace", fontSize: 13.0),
        ),
      ),
      IconButton(
        tooltip: S.get("copy"),
        icon: const Icon(Icons.copy_rounded),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: value));
          if (!context.mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(S.get("copied"))));
        },
      ),
    ],
  );
}

class _AddRuleRow extends StatelessWidget {
  final TextEditingController text;
  final String textLabel;
  final String? value;
  final String valueLabel;
  final Map<String, String> options;
  final ValueChanged<String?> onValueChanged;
  final VoidCallback onAdd;

  const _AddRuleRow({
    required this.text,
    required this.textLabel,
    required this.value,
    required this.valueLabel,
    required this.options,
    required this.onValueChanged,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8.0),
    child: Wrap(
      spacing: 8.0,
      runSpacing: 8.0,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 240.0,
          child: TextField(
            controller: text,
            decoration: InputDecoration(labelText: textLabel, isDense: true),
          ),
        ),
        SizedBox(
          width: 240.0,
          child: DropdownButtonFormField<String>(
            initialValue: value,
            isExpanded: true,
            decoration: InputDecoration(labelText: valueLabel, isDense: true),
            items: [
              for (final MapEntry(key: id, value: label) in options.entries)
                DropdownMenuItem(value: id, child: Text(label)),
            ],
            onChanged: onValueChanged,
          ),
        ),
        FilledButton.tonal(onPressed: onAdd, child: Text(S.get("add"))),
      ],
    ),
  );
}
