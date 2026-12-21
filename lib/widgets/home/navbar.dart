import "dart:ui";

import "package:flow/l10n/extensions.dart";
import "package:flow/theme/navbar_theme.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/home/navbar/navbar_button.dart";
import "package:flutter/material.dart";
import "package:material_symbols_icons_flow/symbols.dart";

/// Floating, frosted-glass tab bar shown at the bottom of the home page.
///
/// The center gap is reserved for the new transaction button, which the home
/// page stacks on top of this bar.
class Navbar extends StatelessWidget {
  final Function(int i) onTap;

  final int activeIndex;

  const Navbar({super.key, required this.onTap, this.activeIndex = 0});

  static const double height = 64.0;

  @override
  Widget build(BuildContext context) {
    final NavbarTheme navbarTheme = Theme.of(context).extension<NavbarTheme>()!;
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;
    const BorderRadius radius = BorderRadius.all(Radius.circular(999.0));

    return Container(
      constraints: const BoxConstraints(maxWidth: 480.0),
      height: height,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: surfaces.floatingShadows,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24.0, sigmaY: 24.0),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              color: navbarTheme.backgroundColor,
              border: Border.all(color: surfaces.border),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6.0),
              child: Row(
                mainAxisSize: MainAxisSize.max,
                mainAxisAlignment: .spaceEvenly,
                children: [
                  NavbarButton(
                    index: 0,
                    tooltip: "tabs.home".t(context),
                    icon: Symbols.home_rounded,
                    onTap: onTap,
                    activeIndex: activeIndex,
                  ),
                  NavbarButton(
                    index: 1,
                    tooltip: "tabs.stats".t(context),
                    icon: Symbols.bar_chart_rounded,
                    onTap: onTap,
                    activeIndex: activeIndex,
                  ),
                  const SizedBox(width: 72.0),
                  NavbarButton(
                    index: 2,
                    tooltip: "tabs.accounts".t(context),
                    icon: Symbols.wallet_rounded,
                    onTap: onTap,
                    activeIndex: activeIndex,
                  ),
                  NavbarButton(
                    index: 3,
                    tooltip: "tabs.profile".t(context),
                    icon: Symbols.person_rounded,
                    onTap: onTap,
                    activeIndex: activeIndex,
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
