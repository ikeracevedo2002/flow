import "package:flow/data/flow_icon.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/adaptive_layout.dart";
import "package:flow/widgets/general/empty_state.dart";
import "package:flutter/material.dart";
import "package:material_symbols_icons_flow/symbols.dart";

class NoTransactions extends StatelessWidget {
  final bool isFilterModified;

  const NoTransactions({super.key, required this.isFilterModified});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      leading: Text(
        "tabs.home.noTransactions".t(context),
        textAlign: TextAlign.center,
        style: context.textTheme.headlineSmall,
      ),
      icon: FlowIconData.icon(Symbols.family_star_rounded),
      // The hint points at the mobile bar's (+) button. On desktop the button
      // is always visible in the masthead.
      subtitle: !isFilterModified && context.isDesktopLayout
          ? null
          : Text(
              isFilterModified
                  ? "tabs.home.noTransactions.tryChangingFilters".t(context)
                  : "tabs.home.noTransactions.addSome".t(context),
            ),
    );
  }
}
