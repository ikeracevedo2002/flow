import "package:flow/theme/navbar_theme.dart";
import "package:flutter/material.dart";

/// A single tab in the [Navbar].
///
/// The active tab sits on a tinted capsule and shows a filled icon; inactive
/// tabs fade back to [NavbarTheme.inactiveIconOpacity].
class NavbarButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;

  final int index;
  final int activeIndex;

  final Function(int) onTap;

  bool get isActive => index == activeIndex;

  static const Duration _duration = Duration(milliseconds: 260);

  const NavbarButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.index,
    required this.activeIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final NavbarTheme navbarTheme = Theme.of(context).extension<NavbarTheme>()!;
    final Color activeColor = navbarTheme.activeIconColor;

    return Expanded(
      child: Semantics(
        selected: isActive,
        button: true,
        child: Tooltip(
          message: tooltip,
          child: Material(
            type: MaterialType.transparency,
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () => onTap(index),
              child: Center(
                child: AnimatedContainer(
                  duration: _duration,
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16.0,
                    vertical: 8.0,
                  ),
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: activeColor.withAlpha(isActive ? 0x29 : 0x00),
                  ),
                  child: AnimatedOpacity(
                    opacity: isActive ? 1 : navbarTheme.inactiveIconOpacity,
                    duration: _duration,
                    curve: Curves.easeOut,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: isActive ? 1.0 : 0.0),
                      duration: _duration,
                      builder: (context, fill, _) => Icon(
                        icon,
                        color: activeColor,
                        fill: fill,
                        weight: isActive ? 600.0 : 400.0,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
