import "dart:math";

import "package:flow/data/flow_button_type.dart";
import "package:flow/entity/user_preferences.dart";
import "package:flow/l10n/named_enum.dart";
import "package:flow/services/integrations/eny.dart";
import "package:flow/services/user_preferences.dart";
import "package:flow/theme/navbar_theme.dart";
import "package:flow/theme/theme.dart";
import "package:flow/utils/extensions/directionality.dart";
import "package:flutter/material.dart" hide Flow;
import "package:material_symbols_icons_flow/symbols.dart";
import "package:pie_menu/pie_menu.dart";

class NewTransactionButton extends StatefulWidget {
  final Function(FlowButtonType type) onActionTap;

  const NewTransactionButton({super.key, required this.onActionTap});

  @override
  State<NewTransactionButton> createState() => _NewTransactionButtonState();
}

class _NewTransactionButtonState extends State<NewTransactionButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final _bounceAnimation = Tween(begin: 0.0, end: (45.0 / 180) * pi)
      .animate(
        CurvedAnimation(
          parent: _animationController,
          curve: Curves.easeOut,
          reverseCurve: Curves.easeIn,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final NavbarTheme navbarTheme = Theme.of(context).extension<NavbarTheme>()!;

    return AnimatedBuilder(
      animation: Listenable.merge([
        UserPreferencesService().valueNotifier,
        EnyService().apiKey,
      ]),
      builder: (context, _) {
        final UserPreferences userPreferences = UserPreferencesService().value;
        final bool enyConnected = EnyService().apiKey.value?.isNotEmpty == true;

        final List<FlowButtonType> buttonOrder = switch ((
          context.isLtr,
          enyConnected,
        )) {
          (true, true) => userPreferences.transactionButtonOrder,
          (true, false) =>
            userPreferences.transactionButtonOrder
                .where((type) => type != FlowButtonType.eny)
                .toList(),
          (false, true) =>
            userPreferences.transactionButtonOrder.reversed.toList(),
          (false, false) =>
            userPreferences.transactionButtonOrder.reversed
                .where((type) => type != FlowButtonType.eny)
                .toList(),
        };

        return PieMenu(
          theme: context.pieTheme.copyWith(
            customAngle: 90.0,
            customAngleDiff: 48.0,
            radius: 108.0,
            customAngleAnchor: PieAnchor.center,
            leftClickShowsMenu: true,
            rightClickShowsMenu: true,
            regularPressShowsMenu: true,
            childBounceEnabled: false,
            pieBounceDuration: .zero,
            longPressDuration: .zero,
            longPressShowsMenu: true,
          ),
          onToggle: onToggle,
          actions: buttonOrder
              .map(
                (transactionType) => PieAction(
                  tooltip: Text(transactionType.localizedNameContext(context)),
                  onSelect: () => widget.onActionTap(transactionType),
                  child: Icon(transactionType.icon, weight: 800.0),
                  buttonTheme: PieButtonTheme(
                    backgroundColor: transactionType.actionBackgroundColor(
                      context,
                    ),
                    iconColor: transactionType.actionColor(context),
                  ),
                ),
              )
              .toList(),
          child: _AddButtonFace(
            background: navbarTheme.transactionButtonBackgroundColor,
            child: AnimatedBuilder(
              animation: _bounceAnimation,
              builder: (context, child) {
                return Transform.rotate(
                  angle: _bounceAnimation.value,
                  child: child,
                );
              },
              child: Icon(
                Symbols.add_rounded,
                fill: 0.0,
                size: 28.0,
                color: navbarTheme.transactionButtonForegroundColor,
                weight: 700.0,
              ),
            ),
          ),
        );
      },
    );
  }

  void onToggle(bool toggled) {
    if (toggled) {
      _animationController.forward();
    } else {
      _animationController.reverse();
    }
  }
}

/// The glowing squircle drawn behind the "add" icon.
class _AddButtonFace extends StatelessWidget {
  final Color background;
  final Widget child;

  const _AddButtonFace({required this.background, required this.child});

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;
    final Color highlight = Color.lerp(
      background,
      const Color(0xFFFFFFFF),
      0.22,
    )!;

    return Container(
      width: 60.0,
      height: 60.0,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        shape: const RoundedSuperellipseBorder(
          borderRadius: .all(Radius.circular(22.0)),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [highlight, background],
        ),
        shadows: surfaces.glow(background),
      ),
      child: child,
    );
  }
}
