import "dart:io";
import "dart:math" as math;

import "package:flow/data/flow_button_type.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/l10n/named_enum.dart";
import "package:flow/theme/text_theme.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/home/privacy_toggler.dart";
import "package:flutter/material.dart";
import "package:material_symbols_icons_flow/symbols.dart";

/// Page margin that centers desktop content at a comfortable width.
double ledgerInset(double availableWidth) =>
    math.max(32.0, (availableWidth - 1168.0) / 2);

String _shortcutLabel(String key) =>
    (Platform.isMacOS || Platform.isIOS) ? "⌘$key" : "Ctrl+$key";

/// Newspaper-style header of the desktop layout.
///
/// Holds the name plate, the four sections and the button for recording a new
/// transaction, above a solid ink rule.
class LedgerMasthead extends StatelessWidget {
  final int activeIndex;
  final ValueChanged<int> onTabSelected;
  final ValueChanged<FlowButtonType?> onNewTransaction;

  const LedgerMasthead({
    super.key,
    required this.activeIndex,
    required this.onTabSelected,
    required this.onNewTransaction,
  });

  /// Width below which the "new transaction" button drops its label.
  static const double _compactWidth = 1100.0;

  @override
  Widget build(BuildContext context) {
    final List<String> tabs = [
      "tabs.home".t(context),
      "tabs.stats".t(context),
      "tabs.accounts".t(context),
      "tabs.profile".t(context),
    ];

    return LayoutBuilder(
      builder: (context, constraints) => DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: context.colorScheme.onSurface,
              width: 1.5,
            ),
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: ledgerInset(constraints.maxWidth),
              vertical: 14.0,
            ),
            child: Row(
              children: [
                const Expanded(child: _NamePlate()),
                for (final (int index, String label) in tabs.indexed)
                  _SectionLink(
                    label: label,
                    shortcut: _shortcutLabel("${index + 1}"),
                    active: index == activeIndex,
                    onTap: () => onTabSelected(index),
                  ),
                Expanded(
                  child: Row(
                    mainAxisAlignment: .end,
                    spacing: 8.0,
                    children: [
                      const PrivacyToggler(),
                      Flexible(
                        child: _NewTransactionButton(
                          compact: constraints.maxWidth < _compactWidth,
                          onNewTransaction: onNewTransaction,
                        ),
                      ),
                    ],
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

/// "Flow" set in the display serif, followed by an italic "journal".
class _NamePlate extends StatelessWidget {
  const _NamePlate();

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        text: "Flow ",
        children: [
          TextSpan(
            text: "tabs.home.ledger.masthead".t(context),
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: context.colorScheme.primary,
            ),
          ),
        ],
      ),
      style: context.textTheme.displayMedium?.copyWith(
        fontSize: 36.0,
        height: 1.1,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// A section name, underlined in the accent color while [active].
class _SectionLink extends StatelessWidget {
  final String label;
  final String shortcut;
  final bool active;
  final VoidCallback onTap;

  const _SectionLink({
    required this.label,
    required this.shortcut,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color ink = context.colorScheme.onSurface;

    return Semantics(
      selected: active,
      button: true,
      child: Tooltip(
        message: shortcut,
        child: InkWell(
          onTap: onTap,
          borderRadius: .circular(6.0),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 8),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.only(bottom: 3.0),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: active ? context.colorScheme.primary : kTransparent,
                    width: 2.0,
                  ),
                ),
              ),
              child: Text(
                label,
                style: context.textTheme.labelLarge?.copyWith(
                  color: active ? ink : ink.withAlpha(0xa6),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Records a new expense on click; the arrow offers the other types.
class _NewTransactionButton extends StatelessWidget {
  final bool compact;
  final ValueChanged<FlowButtonType?> onNewTransaction;

  const _NewTransactionButton({
    required this.compact,
    required this.onNewTransaction,
  });

  static const List<FlowButtonType> _types = [
    FlowButtonType.expense,
    FlowButtonType.income,
    FlowButtonType.transfer,
  ];

  static const double _height = 40.0;
  static const Radius _radius = Radius.circular(8.0);

  ButtonStyle _style(BuildContext context, BorderRadiusGeometry radius) =>
      FilledButton.styleFrom(
        backgroundColor: context.colorScheme.onSurface,
        foregroundColor: context.colorScheme.surface,
        minimumSize: const Size(_height, _height),
        padding: const EdgeInsets.symmetric(horizontal: 12.0),
        shape: RoundedRectangleBorder(borderRadius: radius),
        elevation: 0.0,
      );

  @override
  Widget build(BuildContext context) {
    final String label = "transaction.new".t(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 1.0,
      children: [
        Flexible(
          child: Tooltip(
            message: "$label (${_shortcutLabel("N")})",
            child: FilledButton(
              onPressed: () => onNewTransaction(null),
              style: _style(
                context,
                const BorderRadiusDirectional.horizontal(start: _radius),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6.0,
                children: [
                  const Icon(Symbols.add_rounded, size: 20.0),
                  if (!compact)
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        MenuAnchor(
          alignmentOffset: const Offset(0.0, 4.0),
          menuChildren: [
            for (final FlowButtonType type in _types)
              MenuItemButton(
                onPressed: () => onNewTransaction(type),
                leadingIcon: Icon(type.icon, size: 20.0),
                child: Text(type.localizedNameContext(context)),
              ),
          ],
          builder: (context, controller, _) => FilledButton(
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
            style: _style(
              context,
              const BorderRadiusDirectional.horizontal(end: _radius),
            ).copyWith(padding: const WidgetStatePropertyAll(EdgeInsets.zero)),
            child: Icon(
              Symbols.keyboard_arrow_down_rounded,
              size: 20.0,
              semanticLabel: "transactions.query.filter.transactionType".t(
                context,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Italic serif used for running text in the ledger.
TextStyle ledgerItalic(BuildContext context, {required double fontSize}) =>
    context.textTheme.bodyLarge!.copyWith(
      fontFamily: flowSerifFamily,
      fontStyle: FontStyle.italic,
      fontWeight: FontWeight.w400,
      fontSize: fontSize,
      height: 1.25,
      color: context.colorScheme.onSurface.withAlpha(0xc4),
    );

/// Small, letter-spaced caption above a figure or section.
class LedgerCaption extends StatelessWidget {
  final String text;

  const LedgerCaption(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: context.textTheme.labelMedium
        ?.semi(context)
        .copyWith(letterSpacing: 1.4, fontWeight: FontWeight.w700),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}
