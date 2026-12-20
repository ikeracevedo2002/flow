import "package:flow/services/cloud/receipt_scanner.dart";
import "package:flow/web/analytics.dart";
import "package:flow/web/cloud_store.dart";
import "package:flow/web/desktop/desktop_overview.dart";
import "package:flow/web/desktop/desktop_transactions.dart";
import "package:flow/web/pages/accounts_page.dart";
import "package:flow/web/pages/automation_page.dart";
import "package:flow/web/pages/password_dialog.dart";
import "package:flow/web/pages/transaction_dialog.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/web_theme.dart";
import "package:flow/web/widgets/panel.dart";
import "package:flow/web/widgets/receipt_drop.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:intl/intl.dart";
import "package:supabase_flutter/supabase_flutter.dart";

enum DesktopPage { overview, transactions, accounts, automation }

/// The web app on wide screens: a sidebar, roomy pages and keyboard
/// shortcuts. Narrow windows keep the phone layout.
class DesktopShell extends StatefulWidget {
  final SupabaseClient client;
  final CloudStore store;

  const DesktopShell({super.key, required this.client, required this.store});

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  DesktopPage _page = DesktopPage.overview;
  final TransactionsController _transactions = TransactionsController();
  final FocusNode _shortcutsFocus = FocusNode(debugLabel: "desktopShortcuts");

  CloudStore get _store => widget.store;

  @override
  void dispose() {
    _transactions.dispose();
    _shortcutsFocus.dispose();
    super.dispose();
  }

  void _go(DesktopPage page) => setState(() => _page = page);

  void _newTransaction() => showTransactionDialog(context, _store);

  void _scanReceipt() =>
      scanReceiptOnDesktop(context, scanner: ReceiptScanner(widget.client));

  void _focusSearch() {
    _go(DesktopPage.transactions);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _transactions.searchFocus.requestFocus();
      _transactions.searchText.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _transactions.searchText.text.length,
      );
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_transactions.openUuid != null) {
        _transactions.open(null);
        return KeyEventResult.handled;
      }
      if (_transactions.searchFocus.hasFocus) {
        _transactions.searchFocus.unfocus();
        _shortcutsFocus.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Letters belong to whatever text field is being typed in
    final bool typing =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>() !=
        null;
    if (typing ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }

    final String? character = event.character;
    final VoidCallback? action = switch (character) {
      "?" => _showShortcuts,
      "/" => _focusSearch,
      "1" => () => _go(DesktopPage.overview),
      "2" => () => _go(DesktopPage.transactions),
      "3" => () => _go(DesktopPage.accounts),
      "4" => () => _go(DesktopPage.automation),
      _ => switch (event.logicalKey) {
        LogicalKeyboardKey.keyN => _newTransaction,
        LogicalKeyboardKey.keyR => _scanReceipt,
        _ => null,
      },
    };
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  void _showShortcuts() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.get("shortcuts")),
        content: SizedBox(
          width: 420.0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12.0,
            children: [
              for (final (List<String> keys, String label) in [
                (["N"], S.get("shortcut.new")),
                (["R"], S.get("shortcut.scan")),
                (["/"], S.get("shortcut.search")),
                (["1", "2", "3", "4"], S.get("shortcut.navigate")),
                (["Ctrl", "Enter"], S.get("shortcut.save")),
                (["Esc"], S.get("shortcut.close")),
                (["?"], S.get("shortcut.help")),
              ])
                Row(
                  spacing: 16.0,
                  children: [
                    Expanded(child: Text(label)),
                    Wrap(
                      spacing: 4.0,
                      children: [for (final String key in keys) KeyCap(key)],
                    ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(S.get("close")),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _shortcutsFocus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListenableBuilder(
              listenable: _store,
              builder: (context, _) => _Sidebar(
                page: _page,
                pending: _store.transactions.where((tx) => tx.isPending).length,
                email: widget.client.auth.currentUser?.email,
                client: widget.client,
                onNavigate: (page) {
                  if (page == DesktopPage.transactions &&
                      _page != DesktopPage.transactions) {
                    _transactions.open(null);
                  }
                  _go(page);
                },
                onNewTransaction: _newTransaction,
                onScanReceipt: _scanReceipt,
                onShortcuts: _showShortcuts,
              ),
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: _store,
                builder: (context, _) {
                  if (_store.loading) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Header(page: _page, store: _store),
                      Expanded(child: _body()),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() => switch (_page) {
    DesktopPage.overview => DesktopOverview(
      store: _store,
      onShowPending: () {
        _transactions.showOnly(onlyPending: true);
        _go(DesktopPage.transactions);
      },
      onShowTransactions: () {
        _transactions.showOnly();
        _go(DesktopPage.transactions);
      },
      onOpenTransaction: (tx) =>
          showTransactionDialog(context, _store, existing: tx),
      onShowCategory: (uuid, month) {
        _transactions.showOnly(
          categoryUuid: uuid ?? TransactionQuery.noCategory,
          range: month,
        );
        _go(DesktopPage.transactions);
      },
    ),
    DesktopPage.transactions => DesktopTransactions(
      store: _store,
      controller: _transactions,
    ),
    DesktopPage.accounts => AccountsPage(store: _store),
    DesktopPage.automation => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900.0),
          child: AutomationPage(store: _store),
        ),
      ),
    ),
  };
}

// ---- Header ----------------------------------------------------------------

class _Header extends StatelessWidget {
  final DesktopPage page;
  final CloudStore store;

  const _Header({required this.page, required this.store});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DateTime now = DateTime.now();
    final String greeting = now.hour < 6
        ? S.get("greeting.evening")
        : now.hour < 13
        ? S.get("greeting.morning")
        : now.hour < 20
        ? S.get("greeting.afternoon")
        : S.get("greeting.evening");

    final (String title, String? subtitle) = switch (page) {
      DesktopPage.overview => (
        greeting,
        toBeginningOfSentenceCase(DateFormat.yMMMMEEEEd().format(now)),
      ),
      DesktopPage.transactions => (S.get("transactions"), null),
      DesktopPage.accounts => (S.get("accountsAndCategories"), null),
      DesktopPage.automation => (S.get("automation"), null),
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(32.0, 28.0, 32.0, 20.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2.0,
        children: [
          Text(
            title,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
          if (subtitle != null)
            Text(
              subtitle,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: mutedColor(context),
              ),
            ),
        ],
      ),
    );
  }
}

// ---- Sidebar ---------------------------------------------------------------

class _Sidebar extends StatelessWidget {
  final DesktopPage page;
  final int pending;
  final String? email;
  final SupabaseClient client;
  final ValueChanged<DesktopPage> onNavigate;
  final VoidCallback onNewTransaction;
  final VoidCallback onScanReceipt;
  final VoidCallback onShortcuts;

  const _Sidebar({
    required this.page,
    required this.pending,
    required this.email,
    required this.client,
    required this.onNavigate,
    required this.onNewTransaction,
    required this.onScanReceipt,
    required this.onShortcuts,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;

    return Container(
      width: 252.0,
      decoration: BoxDecoration(
        color: panelColor(context),
        border: Border(right: BorderSide(color: hairlineColor(context))),
      ),
      padding: const EdgeInsets.fromLTRB(16.0, 24.0, 16.0, 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: Row(
              spacing: 10.0,
              children: [
                Image.asset("assets/images/flow.png", height: 32.0),
                Text(
                  "Flow",
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28.0),
          _ActionButton(
            filled: true,
            icon: Icons.add_rounded,
            label: S.get("newTransaction"),
            shortcut: "N",
            onPressed: onNewTransaction,
          ),
          const SizedBox(height: 8.0),
          _ActionButton(
            filled: false,
            icon: Icons.document_scanner_rounded,
            label: S.get("receipt.scan"),
            shortcut: "R",
            onPressed: onScanReceipt,
          ),
          const SizedBox(height: 24.0),
          for (final (DesktopPage item, IconData icon, String label, int badge)
              in [
                (
                  DesktopPage.overview,
                  Icons.space_dashboard_rounded,
                  S.get("overview"),
                  0,
                ),
                (
                  DesktopPage.transactions,
                  Icons.receipt_long_rounded,
                  S.get("transactions"),
                  pending,
                ),
                (
                  DesktopPage.accounts,
                  Icons.account_balance_wallet_rounded,
                  S.get("accountsAndCategories"),
                  0,
                ),
                (
                  DesktopPage.automation,
                  Icons.bolt_rounded,
                  S.get("automation"),
                  0,
                ),
              ])
            _NavItem(
              icon: icon,
              label: label,
              badge: badge,
              selected: item == page,
              onTap: () => onNavigate(item),
            ),
          const Spacer(),
          Divider(height: 1.0, color: hairlineColor(context)),
          const SizedBox(height: 8.0),
          PopupMenuButton<String>(
            tooltip: S.get("accountMenu"),
            position: PopupMenuPosition.over,
            offset: const Offset(0, -8),
            onSelected: (value) => switch (value) {
              "password" => showPasswordDialog(context, client),
              "shortcuts" => onShortcuts(),
              "signOut" => Supabase.instance.client.auth.signOut(),
              _ => setWebThemeMode(
                ThemeMode.values.firstWhere((mode) => mode.name == value),
              ),
            },
            itemBuilder: (context) => [
              for (final ThemeMode mode in ThemeMode.values)
                CheckedPopupMenuItem(
                  value: mode.name,
                  checked: webThemeMode.value == mode,
                  child: Text(S.get("theme.${mode.name}")),
                ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: "password",
                child: ListTile(
                  leading: const Icon(Icons.password_rounded),
                  title: Text(
                    S.get(
                      hasPassword(client.auth.currentUser)
                          ? "password.change"
                          : "password.create",
                    ),
                  ),
                ),
              ),
              PopupMenuItem(
                value: "shortcuts",
                child: ListTile(
                  leading: const Icon(Icons.keyboard_rounded),
                  title: Text("${S.get("shortcuts")}  (?)"),
                ),
              ),
              PopupMenuItem(
                value: "signOut",
                child: ListTile(
                  leading: const Icon(Icons.logout_rounded),
                  title: Text(S.get("signOut")),
                ),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6.0),
              child: Row(
                spacing: 10.0,
                children: [
                  CircleAvatar(
                    radius: 16.0,
                    backgroundColor: colors.primary.withValues(alpha: 0.15),
                    child: Icon(
                      Icons.person_rounded,
                      size: 18.0,
                      color: colors.primary,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      email ?? S.get("myAccount"),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  Icon(
                    Icons.unfold_more_rounded,
                    size: 18.0,
                    color: mutedColor(context),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final bool filled;
  final IconData icon;
  final String label;
  final String shortcut;
  final VoidCallback onPressed;

  const _ActionButton({
    required this.filled,
    required this.icon,
    required this.label,
    required this.shortcut,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final Widget child = Row(
      spacing: 10.0,
      children: [
        Icon(icon, size: 20.0),
        Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
        Opacity(opacity: 0.7, child: Text(shortcut)),
      ],
    );
    const EdgeInsets padding = EdgeInsets.symmetric(
      horizontal: 16.0,
      vertical: 16.0,
    );
    final OutlinedBorder shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12.0),
    );
    return Tooltip(
      message: "$label ($shortcut)",
      waitDuration: const Duration(milliseconds: 600),
      child: filled
          ? FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(padding: padding, shape: shape),
              child: child,
            )
          : OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                padding: padding,
                shape: shape,
                foregroundColor: Theme.of(context).colorScheme.onSurface,
              ),
              child: child,
            ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final int badge;
  final bool selected;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.badge,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final Color foreground = selected ? colors.primary : colors.onSurface;

    return Padding(
      padding: const EdgeInsets.only(bottom: 4.0),
      child: Material(
        color: selected
            ? colors.primary.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10.0),
        child: InkWell(
          borderRadius: BorderRadius.circular(10.0),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 12.0,
              vertical: 11.0,
            ),
            child: Row(
              spacing: 12.0,
              children: [
                Icon(icon, size: 20.0, color: foreground),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: foreground,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (badge > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7.0,
                      vertical: 1.0,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade700,
                      borderRadius: BorderRadius.circular(10.0),
                    ),
                    child: Text(
                      "$badge",
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
