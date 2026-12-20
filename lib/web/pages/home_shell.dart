import "dart:async";

import "package:flow/services/cloud/receipt_scanner.dart";
import "package:flow/web/cloud_store.dart";
import "package:flow/web/desktop/desktop_shell.dart";
import "package:flow/web/pages/accounts_page.dart";
import "package:flow/web/pages/automation_page.dart";
import "package:flow/web/pages/password_dialog.dart";
import "package:flow/web/pages/overview_page.dart";
import "package:flow/web/pages/transaction_dialog.dart";
import "package:flow/web/pages/transactions_page.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/widgets/cloud/scan_receipt_dialog.dart";
import "package:flutter/material.dart";
import "package:supabase_flutter/supabase_flutter.dart";

class HomeShell extends StatefulWidget {
  final SupabaseClient client;

  /// Already-loaded data (previews, tests); by default it syncs [client].
  final CloudStore? store;

  const HomeShell({super.key, required this.client, this.store});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final CloudStore _store = widget.store ?? CloudStore(widget.client);
  int _index = 0;
  bool _onlyPending = false;

  @override
  void initState() {
    super.initState();
    if (widget.store == null) unawaited(_store.start());
  }

  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }

  void _showPending() => setState(() {
    _index = 1;
    _onlyPending = true;
  });

  /// One button for everything that adds: a transaction or a receipt.
  Future<void> _showAddMenu(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.edit_note_rounded),
            title: Text(S.get("newTransaction")),
            onTap: () {
              Navigator.pop(sheet);
              showTransactionDialog(context, _store);
            },
          ),
          ListTile(
            leading: const Icon(Icons.document_scanner_rounded),
            title: Text(S.get("receipt.scan")),
            onTap: () {
              Navigator.pop(sheet);
              scanReceipt(
                context,
                scanner: ReceiptScanner(widget.client),
                strings: (key) => S.get("receipt.$key"),
              );
            },
          ),
          const SizedBox(height: 8.0),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final double width = MediaQuery.sizeOf(context).width;
    if (width >= 1000.0) {
      return DesktopShell(client: widget.client, store: _store);
    }
    final bool wide = width >= 720;

    final List<(IconData, String)> destinations = [
      (Icons.dashboard_rounded, S.get("overview")),
      (Icons.receipt_long_rounded, S.get("transactions")),
      (Icons.account_balance_wallet_rounded, S.get("accounts")),
      (Icons.bolt_rounded, S.get(wide ? "automation" : "automationShort")),
    ];

    final Widget body = ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        if (_store.loading) {
          return const Center(child: CircularProgressIndicator());
        }
        return switch (_index) {
          0 => OverviewPage(store: _store, onShowPending: _showPending),
          1 => TransactionsPage(
            key: ValueKey(_onlyPending),
            store: _store,
            initiallyOnlyPending: _onlyPending,
          ),
          2 => AccountsPage(store: _store),
          _ => AutomationPage(store: _store),
        };
      },
    );

    final Widget? fab = _index >= 2
        ? null
        : FloatingActionButton(
            heroTag: "add",
            tooltip: S.get("newTransaction"),
            onPressed: () => _showAddMenu(context),
            child: const Icon(Icons.add_rounded),
          );

    final List<Widget> actions = [
      PopupMenuButton<String>(
        tooltip: S.get("accountMenu"),
        icon: const Icon(Icons.account_circle_outlined),
        onSelected: (value) => value == "password"
            ? showPasswordDialog(context, widget.client)
            : Supabase.instance.client.auth.signOut(),
        itemBuilder: (context) => [
          PopupMenuItem(
            value: "password",
            child: ListTile(
              leading: const Icon(Icons.password_rounded),
              title: Text(
                S.get(
                  hasPassword(widget.client.auth.currentUser)
                      ? "password.change"
                      : "password.create",
                ),
              ),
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
      ),
    ];

    if (wide) {
      return Scaffold(
        floatingActionButton: fab,
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              labelType: NavigationRailLabelType.all,
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16.0),
                child: Image.asset("assets/images/flow.png", height: 40.0),
              ),
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 16.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: actions,
                    ),
                  ),
                ),
              ),
              onDestinationSelected: (index) => setState(() {
                _index = index;
                _onlyPending = false;
              }),
              destinations: [
                for (final (icon, label) in destinations)
                  NavigationRailDestination(
                    icon: Icon(icon),
                    label: Text(label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1.0),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1100.0),
                  child: body,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(destinations[_index].$2), actions: actions),
      floatingActionButton: fab,
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) => setState(() {
          _index = index;
          _onlyPending = false;
        }),
        destinations: [
          for (final (icon, label) in destinations)
            NavigationDestination(icon: Icon(icon), label: label),
        ],
      ),
    );
  }
}
