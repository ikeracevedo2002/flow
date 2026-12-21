import "dart:math" as math;

import "package:flow/theme/flow_surfaces.dart";
import "package:flow/widgets/general/adaptive_layout.dart";
import "package:flutter/material.dart";

/// Widest a column of content may grow before it is centered.
///
/// Used for single-column content on tablets and narrow desktop windows so
/// cards and rows keep a readable width instead of stretching edge to edge.
const double kMaxContentWidth = 640.0;

/// Centers [child] and caps its width at [maxWidth].
///
/// Use it for non-scrolling content, or inside a scroll view so the scrollbar
/// stays at the window edge and the mouse wheel works over the margins too.
/// For slivers use [SliverContentWidth]; for a scroll view's own padding use
/// [ContentWidth.paddingFor].
class ContentWidth extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const ContentWidth({
    super.key,
    required this.child,
    this.maxWidth = kMaxContentWidth,
  });

  /// Returns [base] padding widened so content of [maxWidth] is centered
  /// within [availableWidth].
  ///
  /// ```dart
  /// LayoutBuilder(
  ///   builder: (context, constraints) => ListView(
  ///     padding: ContentWidth.paddingFor(
  ///       constraints.maxWidth,
  ///       base: const EdgeInsets.all(16.0),
  ///     ),
  ///     children: rows,
  ///   ),
  /// )
  /// ```
  static EdgeInsets paddingFor(
    double availableWidth, {
    EdgeInsets base = EdgeInsets.zero,
    double maxWidth = kMaxContentWidth,
  }) {
    final double inset = _inset(availableWidth, maxWidth);

    return base.copyWith(left: base.left + inset, right: base.right + inset);
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// Sliver version of [ContentWidth]: centers [sliver] at [maxWidth].
class SliverContentWidth extends StatelessWidget {
  final Widget sliver;
  final double maxWidth;

  const SliverContentWidth({
    super.key,
    required this.sliver,
    this.maxWidth = kMaxContentWidth,
  });

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final double inset = _inset(constraints.crossAxisExtent, maxWidth);

        return SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          sliver: sliver,
        );
      },
    );
  }
}

/// Wraps the platform's page transition so every pushed page is centered at
/// [kMaxContentWidth] on wide windows.
///
/// The first route (the home page) is left alone because its tabs center
/// their own content while keeping full-width scrolling.
class ContentWidthPageTransitionsBuilder extends PageTransitionsBuilder {
  final PageTransitionsBuilder base;

  const ContentWidthPageTransitionsBuilder(this.base);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final Widget page = route.isFirst ? child : _CenteredPage(child: child);

    return base.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      page,
    );
  }
}

/// Paints a background across the whole window, so the route underneath
/// doesn't show in the margins, with the page centered on top.
///
/// In the desktop layout the page is drawn as a floating rounded panel over
/// a recessed backdrop, like a document window.
class _CenteredPage extends StatelessWidget {
  final Widget child;

  const _CenteredPage({required this.child});

  static const double _panelMaxWidth = 760.0;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FlowSurfaces? surfaces = theme.extension<FlowSurfaces>();

    if (!context.isDesktopLayout || surfaces == null) {
      return ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
            child: child,
          ),
        ),
      );
    }

    final BorderRadius radius = BorderRadius.circular(FlowRadii.extraLarge);

    return ColoredBox(
      color: surfaces.isDark
          ? theme.colorScheme.surfaceContainerLowest
          : theme.colorScheme.surfaceContainerHigh,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 20.0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _panelMaxWidth),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: surfaces.floatingShadows,
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(color: surfaces.border),
                    ),
                    child: child,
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

double _inset(double available, double maxWidth) =>
    math.max(0.0, (available - maxWidth) / 2);
