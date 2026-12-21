import "dart:io";

import "package:flow/data/flow_button_type.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/l10n/named_enum.dart";
import "package:flow/theme/theme.dart";
import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:material_symbols_icons_flow/symbols.dart";

/// Persistent left navigation used by the home page in the desktop layout.
///
/// Replaces the floating bottom bar: it lists the four tabs with their
/// keyboard shortcuts and offers buttons to create each transaction type.
class DesktopSidebar extends StatelessWidget {
  final int activeIndex;
  final ValueChanged<int> onTabSelected;
  final ValueChanged<FlowButtonType?> onNewTransaction;

  static const double width = 248.0;

  const DesktopSidebar({
    super.key,
    required this.activeIndex,
    required this.onTabSelected,
    required this.onNewTransaction,
  });

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;

    final List<(IconData, String)> tabs = [
      (Symbols.home_rounded, "tabs.home".t(context)),
      (Symbols.bar_chart_rounded, "tabs.stats".t(context)),
      (Symbols.wallet_rounded, "tabs.accounts".t(context)),
      (Symbols.person_rounded, "tabs.profile".t(context)),
    ];

    return Container(
      width: width,
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerLow,
        border: BorderDirectional(end: BorderSide(color: surfaces.border)),
      ),
      child: SafeArea(
        right: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16.0, 20.0, 16.0, 16.0),
          child: Column(
            crossAxisAlignment: .stretch,
            children: [
              const _Brand(),
              const SizedBox(height: 24.0),
              _NewTransactionButtons(onNewTransaction: onNewTransaction),
              const SizedBox(height: 24.0),
              for (final (int index, (IconData icon, String label))
                  in tabs.indexed)
                _SidebarItem(
                  icon: icon,
                  label: label,
                  shortcut: _shortcutLabel("${index + 1}"),
                  active: index == activeIndex,
                  onTap: () => onTabSelected(index),
                ),
              const Spacer(),
              Divider(color: surfaces.border),
              const SizedBox(height: 8.0),
              _SidebarItem(
                icon: Symbols.settings_rounded,
                label: "tabs.profile.preferences".t(context),
                active: false,
                onTap: () => context.push("/preferences"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _shortcutLabel(String key) =>
    (Platform.isMacOS || Platform.isIOS) ? "⌘$key" : "Ctrl+$key";

/// App mark and name at the top of the sidebar.
class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 10.0,
      children: [
        ClipRRect(
          borderRadius: .circular(10.0),
          child: Image.asset("assets/images/flow.png", width: 32.0),
        ),
        Text(
          "Flow",
          style: context.textTheme.displayMedium?.copyWith(fontSize: 32.0),
        ),
      ],
    );
  }
}

/// Primary "new transaction" button plus quick buttons for each type.
class _NewTransactionButtons extends StatelessWidget {
  final ValueChanged<FlowButtonType?> onNewTransaction;

  const _NewTransactionButtons({required this.onNewTransaction});

  static const List<FlowButtonType> _quickTypes = [
    FlowButtonType.expense,
    FlowButtonType.income,
    FlowButtonType.transfer,
  ];

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;

    return Column(
      crossAxisAlignment: .stretch,
      spacing: 8.0,
      children: [
        Tooltip(
          message: _shortcutLabel("N"),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: .circular(FlowRadii.medium),
              boxShadow: surfaces.glow(context.colorScheme.primary),
            ),
            child: FilledButton.icon(
              onPressed: () => onNewTransaction(null),
              icon: const Icon(Symbols.add_rounded, weight: 700.0),
              label: Text("transaction.new".t(context)),
            ),
          ),
        ),
        Row(
          spacing: 8.0,
          children: [
            for (final FlowButtonType type in _quickTypes)
              Expanded(
                child: Tooltip(
                  message: type.localizedNameContext(context),
                  child: OutlinedButton(
                    onPressed: () => onNewTransaction(type),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 40.0),
                      padding: EdgeInsets.zero,
                      side: BorderSide(color: surfaces.border),
                    ),
                    child: Icon(
                      type.icon,
                      size: 20.0,
                      color: switch (type) {
                        FlowButtonType.income => context.flowColors.income,
                        FlowButtonType.expense => context.flowColors.expense,
                        _ => context.colorScheme.onSurface,
                      },
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// A navigation row with an icon, label and optional shortcut hint.
class _SidebarItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? shortcut;
  final bool active;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.shortcut,
  });

  @override
  Widget build(BuildContext context) {
    final Color primary = context.colorScheme.primary;
    final Color foreground = active
        ? primary
        : context.colorScheme.onSurface.withAlpha(0xcc);

    return Semantics(
      selected: active,
      button: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4.0),
        child: Material(
          color: active ? primary.withAlpha(0x1f) : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: .circular(FlowRadii.small),
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: .circular(FlowRadii.small),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 12.0,
                vertical: 10.0,
              ),
              child: Row(
                spacing: 12.0,
                children: [
                  Icon(
                    icon,
                    size: 22.0,
                    color: foreground,
                    fill: active ? 1.0 : 0.0,
                  ),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.labelLarge?.copyWith(
                        color: foreground,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                  ),
                  if (shortcut case String shortcut)
                    Text(
                      shortcut,
                      style: context.textTheme.labelSmall?.semi(context),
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
