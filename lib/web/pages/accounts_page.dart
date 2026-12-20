import "dart:ui" show PlatformDispatcher;

import "package:flow/web/accounts_view.dart";
import "package:flow/web/analytics.dart";
import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/presets.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/widgets/entity_avatar.dart";
import "package:flow/web/widgets/panel.dart";
import "package:flutter/material.dart";
import "package:intl/intl.dart";

const List<String> _accountTypes = [
  "debit",
  "savings",
  "creditLine",
  "loan",
  "asset",
  "other",
];

/// The browser's currency (e.g. MXN for es-MX), EUR if unknown.
String guessCurrency() {
  try {
    final String code = NumberFormat.simpleCurrency(
      locale: PlatformDispatcher.instance.locale.toLanguageTag().replaceAll(
        "-",
        "_",
      ),
    ).currencyName!;
    return code.length == 3 ? code : "EUR";
  } catch (_) {
    return "EUR";
  }
}

Future<void> _guard(
  BuildContext context,
  Future<void> Function() action,
) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } on ConflictException {
    messenger.showSnackBar(SnackBar(content: Text(S.get("conflict"))));
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text("${S.get("error")}: $error")),
    );
  }
}

/// Accounts and categories: create, rename, change icon, archive.
class AccountsPage extends StatelessWidget {
  final CloudStore store;

  const AccountsPage({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final bool wide = constraints.maxWidth >= 900.0;
          final double padding = wide ? 32.0 : 16.0;
          final Widget accounts = _AccountsPanel(store: store);
          final Widget categories = _CategoriesPanel(store: store);

          return ListView(
            padding: EdgeInsets.fromLTRB(padding, wide ? 0 : 16, padding, 32),
            children: [
              if (store.accounts.isEmpty) ...[
                QuickSetupCard(store: store),
                const SizedBox(height: 16.0),
              ],
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16.0,
                  children: [
                    Expanded(child: accounts),
                    Expanded(child: categories),
                  ],
                )
              else ...[
                accounts,
                const SizedBox(height: 16.0),
                categories,
              ],
            ],
          );
        },
      ),
    );
  }
}

class _AccountsPanel extends StatelessWidget {
  final CloudStore store;

  const _AccountsPanel({required this.store});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DateTime now = DateTime.now();
    final Map<String, double> earned = {
      for (final String currency in {
        for (final CloudRow a in store.accounts) a.str("currency") ?? "",
      })
        ...yieldsByAccount(
          store.transactions,
          currency,
          Period.thisMonth.rangeAt(now)!,
        ),
    };
    return Panel(
      title: S.get("accounts"),
      subtitle: S.get("accountsHint"),
      trailing: FilledButton.tonalIcon(
        onPressed: () => showAccountDialog(context, store),
        icon: const Icon(Icons.add_rounded),
        label: Text(S.get("newAccount")),
      ),
      child: store.accounts.isEmpty
          ? _Empty(text: S.get("noAccountsYet"))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final AccountGroup group in groupAccounts(
                  store,
                  includeArchived: true,
                )) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4.0, 12.0, 4.0, 4.0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            group.label.toUpperCase(),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mutedColor(context),
                              letterSpacing: 0.8,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          group.totalLabel,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: mutedColor(context),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final CloudRow account in group.accounts)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: EntityAvatar(row: account, size: 36.0),
                      title: Text(
                        account.str("name") ?? "—",
                        style: TextStyle(
                          decoration: account.flag("archived")
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      subtitle: Text(
                        [
                          accountDetail(store, account, earned[account.uuid]),
                          if (account.flag("excludeFromTotalBalance"))
                            S.get("excludedFromTotal"),
                        ].join(" · "),
                      ),
                      trailing: Text(
                        formatMoney(
                          accountDisplayBalance(store, account),
                          account.str("currency") ?? "",
                        ),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      onTap: () =>
                          showAccountDialog(context, store, existing: account),
                    ),
                ],
              ],
            ),
    );
  }
}

class _CategoriesPanel extends StatelessWidget {
  final CloudStore store;

  const _CategoriesPanel({required this.store});

  Future<void> _addSuggested(BuildContext context) => _guard(context, () {
    return store.saveAll("category", {
      for (final CategoryPreset preset in categoryPresets)
        if (store.row("category", preset.uuid)?.deleted != false &&
            store.withName("category", preset.name) == null)
          preset.uuid: store.categoryJson(
            uuid: preset.uuid,
            name: preset.name,
            iconCode: iconCodeOf(preset.icon),
          ),
    });
  });

  @override
  Widget build(BuildContext context) {
    final List<CloudRow> categories = store.categories;
    final String currency = primaryCurrency(store);
    final Map<String?, double> spent = {
      for (final CategorySpend spend in categoryBreakdown(
        store.transactions,
        currency,
        Period.thisMonth.rangeAt(DateTime.now())!,
      ))
        spend.categoryUuid: spend.amount,
    };
    return Panel(
      title: S.get("categories"),
      subtitle: S.get("categoriesHint"),
      trailing: FilledButton.tonalIcon(
        onPressed: () => showCategoryDialog(context, store),
        icon: const Icon(Icons.add_rounded),
        label: Text(S.get("newCategory")),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12.0,
        children: [
          if (categories.isEmpty) _Empty(text: S.get("noCategoriesYet")),
          Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: [
              for (final CloudRow category in categories)
                ActionChip(
                  avatar: EntityAvatar(row: category, size: 22.0),
                  label: Text(
                    [
                      category.str("name") ?? "—",
                      if (spent[category.uuid] case final double amount
                          when amount > 0)
                        formatMoneyCompact(amount, currency),
                    ].join("  ·  "),
                  ),
                  tooltip: S.get("categorySpentHint"),
                  onPressed: () =>
                      showCategoryDialog(context, store, existing: category),
                ),
            ],
          ),
          if (categories.length < 5)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _addSuggested(context),
                icon: const Icon(Icons.auto_awesome_rounded),
                label: Text(
                  S
                      .get("addSuggestedCategories")
                      .replaceAll("{count}", "${categoryPresets.length}"),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;

  const _Empty({required this.text});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16.0),
    child: Text(text, style: TextStyle(color: mutedColor(context))),
  );
}

// ---- Quick setup -----------------------------------------------------------

/// First steps when the cloud has no accounts: the app's suggested accounts
/// and categories in one click.
class QuickSetupCard extends StatefulWidget {
  final CloudStore store;

  const QuickSetupCard({super.key, required this.store});

  @override
  State<QuickSetupCard> createState() => _QuickSetupCardState();
}

class _QuickSetupCardState extends State<QuickSetupCard> {
  String _currency = guessCurrency();
  final Set<String> _accounts = {
    for (final AccountPreset preset in accountPresets) preset.uuid,
  };
  bool _categories = true;
  bool _busy = false;

  Future<void> _create() async {
    final CloudStore store = widget.store;
    setState(() => _busy = true);
    await _guard(context, () async {
      int order = 0;
      await store.saveAll("account", {
        for (final AccountPreset preset in accountPresets)
          if (_accounts.contains(preset.uuid) &&
              store.withName("account", preset.name) == null)
            preset.uuid: store.accountJson(
              uuid: preset.uuid,
              name: preset.name,
              currency: _currency,
              iconCode: iconCodeOf(preset.icon),
              excludeFromTotalBalance: preset.excludeFromTotalBalance,
              sortOrder: order++,
            ),
      });
      if (_categories) {
        await store.saveAll("category", {
          for (final CategoryPreset preset in categoryPresets)
            if (store.withName("category", preset.name) == null)
              preset.uuid: store.categoryJson(
                uuid: preset.uuid,
                name: preset.name,
                iconCode: iconCodeOf(preset.icon),
              ),
        });
      }
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Panel(
      title: S.get("setup.title"),
      subtitle: S.get("setup.subtitle"),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12.0,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 260.0,
              child: CurrencyField(
                initialValue: _currency,
                onChanged: (value) => setState(() => _currency = value),
              ),
            ),
          ),
          Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: [
              for (final AccountPreset preset in accountPresets)
                FilterChip(
                  avatar: Icon(preset.icon, size: 18.0),
                  label: Text(preset.name),
                  selected: _accounts.contains(preset.uuid),
                  onSelected: (selected) => setState(
                    () => selected
                        ? _accounts.add(preset.uuid)
                        : _accounts.remove(preset.uuid),
                  ),
                ),
            ],
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _categories,
            onChanged: (value) => setState(() => _categories = value!),
            title: Text(
              S
                  .get("addSuggestedCategories")
                  .replaceAll("{count}", "${categoryPresets.length}"),
            ),
            subtitle: Text(
              "${categoryPresets.take(6).map((c) => c.name).join(", ")}…",
              style: theme.textTheme.bodySmall,
            ),
          ),
          Row(
            spacing: 12.0,
            children: [
              FilledButton.icon(
                onPressed:
                    _busy ||
                        _currency.length != 3 ||
                        (_accounts.isEmpty && !_categories)
                    ? null
                    : _create,
                icon: _busy
                    ? const SizedBox.square(
                        dimension: 16.0,
                        child: CircularProgressIndicator(strokeWidth: 2.0),
                      )
                    : const Icon(Icons.check_rounded),
                label: Text(S.get("setup.create")),
              ),
              TextButton(
                onPressed: () => showAccountDialog(
                  context,
                  widget.store,
                  currency: _currency,
                ),
                child: Text(S.get("setup.manual")),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---- Editors ---------------------------------------------------------------

/// Currency picker: common currencies, any 3-letter ISO code typed.
class CurrencyField extends StatelessWidget {
  final String initialValue;
  final ValueChanged<String> onChanged;
  final bool enabled;

  const CurrencyField({
    super.key,
    required this.initialValue,
    required this.onChanged,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return Autocomplete<String>(
      initialValue: TextEditingValue(text: initialValue),
      optionsBuilder: (value) {
        final String query = value.text.trim().toUpperCase();
        return [
          ...commonCurrencies.where((code) => code.startsWith(query)),
          if (query.length == 3 && !commonCurrencies.contains(query)) query,
        ];
      },
      onSelected: onChanged,
      fieldViewBuilder: (context, controller, focusNode, onSubmit) => TextField(
        controller: controller,
        focusNode: focusNode,
        enabled: enabled,
        maxLength: 3,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(
          labelText: S.get("currency"),
          helperText: enabled ? null : S.get("currencyLocked"),
          counterText: "",
        ),
        onChanged: (value) => onChanged(value.trim().toUpperCase()),
        onSubmitted: (_) => onSubmit(),
      ),
    );
  }
}

class _IconPicker extends StatelessWidget {
  final List<IconData> icons;

  /// Emoji choices, shown first: the app stores them like any icon.
  final List<String> emojis;
  final String? selected;
  final ValueChanged<String> onSelected;

  const _IconPicker({
    required this.icons,
    required this.selected,
    required this.onSelected,
    this.emojis = const [],
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 4.0,
      runSpacing: 4.0,
      children: [
        for (final String emoji in emojis)
          IconButton(
            isSelected: emojiIconCode(emoji) == selected,
            style: IconButton.styleFrom(
              backgroundColor: emojiIconCode(emoji) == selected
                  ? colors.primary.withValues(alpha: 0.15)
                  : null,
            ),
            icon: Text(emoji, style: const TextStyle(fontSize: 20.0)),
            onPressed: () => onSelected(emojiIconCode(emoji)),
          ),
        for (final IconData icon in icons)
          IconButton(
            isSelected: iconCodeOf(icon) == selected,
            style: IconButton.styleFrom(
              backgroundColor: iconCodeOf(icon) == selected
                  ? colors.primary.withValues(alpha: 0.15)
                  : null,
            ),
            color: iconCodeOf(icon) == selected ? colors.primary : null,
            icon: Icon(icon),
            onPressed: () => onSelected(iconCodeOf(icon)),
          ),
      ],
    );
  }
}

Future<void> showAccountDialog(
  BuildContext context,
  CloudStore store, {
  CloudRow? existing,
  String? currency,
}) => showDialog<void>(
  context: context,
  builder: (context) => _AccountDialog(
    store: store,
    existing: existing,
    currency:
        currency ??
        existing?.str("currency") ??
        (store.activeAccounts.isEmpty
            ? guessCurrency()
            : primaryCurrency(store)),
  ),
);

class _AccountDialog extends StatefulWidget {
  final CloudStore store;
  final CloudRow? existing;
  final String currency;

  const _AccountDialog({
    required this.store,
    required this.existing,
    required this.currency,
  });

  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.str("name"),
  );
  late String _currency = widget.currency;
  late String _type = widget.existing?.str("type") ?? "debit";
  late String _icon =
      widget.existing?.str("iconCode") ?? emojiIconCode(accountEmojis.first);
  late bool _excluded =
      widget.existing?.flag("excludeFromTotalBalance") ?? false;
  late bool _archived = widget.existing?.flag("archived") ?? false;
  late final AccountYield? _yield = widget.store.yields[widget.existing?.uuid];
  late bool _earns = _yield?.enabled ?? false;
  late final TextEditingController _rate = TextEditingController(
    text: _yield?.annualRate == null ? "" : formatRate(_yield!.annualRate!),
  );
  late final TextEditingController _keywords = TextEditingController(
    text: _yield?.emailKeywords.join(", ") ?? "",
  );
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _rate.dispose();
    _keywords.dispose();
    super.dispose();
  }

  double? get _parsedRate => parseUserNumber(_rate.text);

  Future<void> _save() async {
    final String name = _name.text.trim();
    final String? problem = name.isEmpty
        ? S.get("nameRequired")
        : widget.store.withName(
                "account",
                name,
                exceptUuid: widget.existing?.uuid,
              ) !=
              null
        ? S.get("nameTaken")
        : !RegExp(r"^[A-Z]{3}$").hasMatch(_currency)
        ? S.get("invalidCurrency")
        : _earns &&
              !(_parsedRate != null && _parsedRate! >= 0 && _parsedRate! < 100)
        ? S.get("yield.invalidRate")
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() => _busy = true);
    final NavigatorState navigator = Navigator.of(context);
    await _guard(context, () async {
      final String uuid = await widget.store.saveAccount(
        uuid: widget.existing?.uuid,
        name: name,
        currency: _currency,
        type: _type,
        iconCode: _icon,
        excludeFromTotalBalance: _excluded,
        archived: _archived,
      );
      if (_earns || _yield != null) {
        await widget.store.saveYield(
          uuid,
          enabled: _earns,
          annualRate: _parsedRate,
          emailKeywords: [
            for (final String word in _keywords.text.split(","))
              if (word.trim().isNotEmpty) word.trim(),
          ],
        );
      }
      navigator.pop();
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final bool currencyLocked =
        widget.existing != null &&
        widget.store.accountHasTransactions(widget.existing!.uuid);

    return AlertDialog(
      title: Text(
        S.get(widget.existing == null ? "newAccount" : "editAccount"),
      ),
      content: SizedBox(
        width: 440.0,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14.0,
            children: [
              TextField(
                controller: _name,
                autofocus: widget.existing == null,
                maxLength: 48,
                decoration: InputDecoration(
                  labelText: S.get("name"),
                  counterText: "",
                ),
                onSubmitted: (_) => _save(),
              ),
              Row(
                spacing: 12.0,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: CurrencyField(
                      initialValue: _currency,
                      enabled: !currencyLocked,
                      onChanged: (value) => _currency = value,
                    ),
                  ),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _accountTypes.contains(_type)
                          ? _type
                          : "debit",
                      isExpanded: true,
                      decoration: InputDecoration(labelText: S.get("type")),
                      items: [
                        for (final String type in _accountTypes)
                          DropdownMenuItem(
                            value: type,
                            child: Text(S.get("accountType.$type")),
                          ),
                      ],
                      onChanged: (value) => setState(() => _type = value!),
                    ),
                  ),
                ],
              ),
              Text(
                S.get("icon"),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              _IconPicker(
                emojis: accountEmojis,
                icons: accountIcons,
                selected: _icon,
                onSelected: (value) => setState(() => _icon = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _excluded,
                onChanged: (value) => setState(() => _excluded = value),
                title: Text(S.get("excludeFromTotal")),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _earns,
                onChanged: (value) => setState(() => _earns = value),
                title: Text(S.get("yield.earns")),
                subtitle: Text(S.get("yield.earnsHint")),
              ),
              if (_earns) ...[
                TextField(
                  controller: _rate,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: S.get("yield.rate"),
                    suffixText: "% E.A.",
                    helperText: _yield?.rateSince == null
                        ? null
                        : S
                              .get("yield.since")
                              .replaceAll(
                                "{date}",
                                formatShortDate(_yield!.rateSince!),
                              )
                              .replaceAll(
                                "{source}",
                                S.get("yield.source.${_yield.rateSource}"),
                              ),
                  ),
                ),
                TextField(
                  controller: _keywords,
                  decoration: InputDecoration(
                    labelText: S.get("yield.keywords"),
                    hintText: "nu.com.co, Cajitas",
                    helperText: S.get("yield.keywordsHint"),
                    helperMaxLines: 3,
                  ),
                ),
              ],
              if (widget.existing != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _archived,
                  onChanged: (value) => setState(() => _archived = value),
                  title: Text(S.get("archive")),
                  subtitle: Text(S.get("archiveHint")),
                ),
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
        if (widget.existing != null)
          TextButton.icon(
            onPressed: _busy
                ? null
                : () => showBalanceDialog(
                    context,
                    widget.store,
                    widget.existing!,
                  ),
            icon: const Icon(Icons.account_balance_wallet_outlined),
            label: Text(S.get("balance.update")),
          ),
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

/// Asks for an account's real balance and records the difference.
Future<void> showBalanceDialog(
  BuildContext context,
  CloudStore store,
  CloudRow account,
) => showDialog<void>(
  context: context,
  builder: (context) => _BalanceDialog(store: store, account: account),
);

class _BalanceDialog extends StatefulWidget {
  final CloudStore store;
  final CloudRow account;

  const _BalanceDialog({required this.store, required this.account});

  @override
  State<_BalanceDialog> createState() => _BalanceDialogState();
}

class _BalanceDialogState extends State<_BalanceDialog> {
  late final TextEditingController _balance = TextEditingController();
  late final bool _hasYield =
      widget.store.yields[widget.account.uuid]?.enabled ?? false;
  late bool _asInterest = _hasYield;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _balance.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final double? balance = parseUserNumber(_balance.text);
    if (balance == null) {
      setState(() => _error = S.get("balance.invalid"));
      return;
    }
    setState(() => _busy = true);
    final NavigatorState navigator = Navigator.of(context);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final String currency = widget.account.str("currency") ?? "";
    await _guard(context, () async {
      final Map<String, dynamic> result = await widget.store.setAccountBalance(
        widget.account.uuid,
        balance,
        asInterest: _hasYield ? _asInterest : null,
      );
      final double difference = (result["difference"] as num).toDouble();
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            difference == 0
                ? S.get("balance.unchanged")
                : S
                      .get("balance.recorded.${result["recorded_as"]}")
                      .replaceAll(
                        "{amount}",
                        formatMoney(difference, currency),
                      ),
          ),
        ),
      );
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final String currency = widget.account.str("currency") ?? "";
    return AlertDialog(
      title: Text(S.get("balance.update")),
      content: SizedBox(
        width: 380.0,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12.0,
          children: [
            Text(
              S
                  .get("balance.current")
                  .replaceAll("{account}", widget.account.str("name") ?? "")
                  .replaceAll(
                    "{amount}",
                    formatMoney(
                      widget.store.balanceOf(widget.account.uuid),
                      currency,
                    ),
                  ),
            ),
            TextField(
              controller: _balance,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: InputDecoration(
                labelText: S.get("balance.real"),
                suffixText: currency,
                errorText: _error,
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (_hasYield)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _asInterest,
                onChanged: (value) =>
                    setState(() => _asInterest = value ?? true),
                title: Text(S.get("balance.asInterest")),
                subtitle: Text(S.get("balance.asInterestHint")),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(S.get("cancel")),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(S.get("save")),
        ),
      ],
    );
  }
}

Future<void> showCategoryDialog(
  BuildContext context,
  CloudStore store, {
  CloudRow? existing,
}) => showDialog<void>(
  context: context,
  builder: (context) => _CategoryDialog(store: store, existing: existing),
);

class _CategoryDialog extends StatefulWidget {
  final CloudStore store;
  final CloudRow? existing;

  const _CategoryDialog({required this.store, required this.existing});

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.str("name"),
  );
  late final TextEditingController _emoji = TextEditingController(
    text:
        (widget.existing?.str("iconCode") ?? "").startsWith(
          "CharacterFlowIcon:",
        )
        ? widget.existing!.str("iconCode")!.substring(18)
        : "",
  );
  late String _icon =
      widget.existing?.str("iconCode") ?? iconCodeOf(categoryIcons.first);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _emoji.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final String name = _name.text.trim();
    final String? problem = name.isEmpty
        ? S.get("nameRequired")
        : widget.store.withName(
                "category",
                name,
                exceptUuid: widget.existing?.uuid,
              ) !=
              null
        ? S.get("nameTaken")
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() => _busy = true);
    final NavigatorState navigator = Navigator.of(context);
    await _guard(context, () async {
      await widget.store.saveCategory(
        uuid: widget.existing?.uuid,
        name: name,
        iconCode: _icon,
      );
      navigator.pop();
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        S.get(widget.existing == null ? "newCategory" : "editCategory"),
      ),
      content: SizedBox(
        width: 440.0,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14.0,
            children: [
              TextField(
                controller: _name,
                autofocus: widget.existing == null,
                maxLength: 48,
                decoration: InputDecoration(
                  labelText: S.get("name"),
                  counterText: "",
                ),
                onSubmitted: (_) => _save(),
              ),
              Text(
                S.get("icon"),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              _IconPicker(
                emojis: categoryEmojis,
                icons: categoryIcons,
                selected: _icon,
                onSelected: (value) => setState(() {
                  _icon = value;
                  _emoji.clear();
                }),
              ),
              TextField(
                controller: _emoji,
                decoration: InputDecoration(
                  labelText: S.get("emoji"),
                  hintText: "🛒",
                ),
                onChanged: (value) => setState(() {
                  if (value.characters.isNotEmpty) {
                    _icon = emojiIconCode(value);
                  }
                }),
              ),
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
