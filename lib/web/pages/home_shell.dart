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

  const HomeShell({super.key, required this.client});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final CloudStore _store = CloudStore(widget.client);
  int _index = 0;
  bool _onlyPending = false;

  @override
  void initState() {
    super.initState();
    unawaited(_store.start());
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
      (Icons.bolt_rounded, S.get("automation")),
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
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 12.0,
            children: [
              FloatingActionButton.small(
                heroTag: "scanReceipt",
                tooltip: S.get("receipt.scan"),
                onPressed: () => scanReceipt(
                  context,
                  scanner: ReceiptScanner(widget.client),
                  strings: (key) => S.get("receipt.$key"),
                ),
                child: const Icon(Icons.document_scanner_rounded),
              ),
              FloatingActionButton.extended(
                heroTag: "newTransaction",
                onPressed: () => showTransactionDialog(context, _store),
                icon: const Icon(Icons.add_rounded),
                label: Text(S.get("newTransaction")),
              ),
            ],
          );

    final List<Widget> actions = [
      IconButton(
        tooltip: S.get(
          hasPassword(widget.client.auth.currentUser)
              ? "password.change"
              : "password.create",
        ),
        icon: const Icon(Icons.password_rounded),
        onPressed: () => showPasswordDialog(context, widget.client),
      ),
      IconButton(
        tooltip: S.get("signOut"),
        icon: const Icon(Icons.logout_rounded),
        onPressed: () => Supabase.instance.client.auth.signOut(),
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
