import "package:flow/theme/theme.dart";
import "package:flutter/material.dart";

/// A card-like container that is the base for most tiles in Flow.
///
/// By default it paints the theme's card fill with a hairline outline and the
/// layered [FlowSurfaces.shadows], so it looks lifted off the page. When a
/// custom [color] is given (for example, icon plates) the surface is drawn
/// flat unless [lifted] says otherwise.
class Surface extends StatelessWidget {
  final Color? color;
  final Color? shadowColor;
  final Color? surfaceTintColor;
  final double? elevation;
  final ShapeBorder? shape;
  final bool borderOnForeground;
  final Clip? clipBehavior;
  final EdgeInsetsGeometry? margin;
  final bool semanticContainer;
  final WidgetBuilder builder;

  /// Whether to draw the hairline outline and layered shadow.
  ///
  /// Defaults to `true` when [color] is `null`, otherwise `false`.
  final bool? lifted;

  final Color? iconColor;

  const Surface({
    super.key,
    this.color,
    this.shadowColor,
    this.surfaceTintColor,
    this.iconColor,
    this.clipBehavior,
    this.lifted,
    this.shape = const RoundedRectangleBorder(
      borderRadius: .all(Radius.circular(FlowRadii.large)),
    ),
    this.elevation = 0.0,
    this.margin = EdgeInsets.zero,
    this.borderOnForeground = true,
    this.semanticContainer = true,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData parentTheme = Theme.of(context);
    final FlowSurfaces? surfaces = parentTheme.extension<FlowSurfaces>();
    final bool isLifted = (lifted ?? color == null) && surfaces != null;

    final Color foreground = color == null
        ? parentTheme.colorScheme.onSurface
        : parentTheme.colorScheme.onSecondary;

    final ShapeBorder effectiveShape = _resolveShape(
      isLifted ? surfaces : null,
    );

    final Widget card = Theme(
      data: parentTheme.copyWith(
        textTheme: parentTheme.textTheme.apply(
          bodyColor: foreground,
          displayColor: foreground,
          decorationColor: foreground,
        ),
        iconTheme: parentTheme.iconTheme.copyWith(
          color: iconColor ?? foreground,
        ),
      ),
      child: Card(
        color: color ?? surfaces?.card,
        shadowColor: shadowColor,
        surfaceTintColor: surfaceTintColor ?? kTransparent,
        elevation: elevation,
        shape: effectiveShape,
        borderOnForeground: borderOnForeground,
        clipBehavior: clipBehavior,
        margin: EdgeInsets.zero,
        semanticContainer: semanticContainer,
        child: Builder(builder: builder),
      ),
    );

    final Widget decorated = isLifted
        ? DecoratedBox(
            decoration: ShapeDecoration(
              shape: effectiveShape,
              shadows: surfaces.shadows,
            ),
            child: card,
          )
        : card;

    if (margin == null || margin == EdgeInsets.zero) return decorated;

    return Padding(padding: margin!, child: decorated);
  }

  /// Applies the hairline and card radius from [surfaces] to rounded shapes
  /// that don't define their own outline.
  ShapeBorder _resolveShape(FlowSurfaces? surfaces) {
    final ShapeBorder base =
        shape ??
        const RoundedRectangleBorder(
          borderRadius: .all(Radius.circular(FlowRadii.large)),
        );

    if (surfaces == null) return base;

    final Color border = surfaces.border;

    return switch (base) {
      RoundedRectangleBorder(side: BorderSide(style: BorderStyle.none)) =>
        base.copyWith(
          side: BorderSide(color: border),
          borderRadius: switch (surfaces.cardRadius) {
            double radius => .circular(radius),
            null => null,
          },
        ),
      StadiumBorder(side: BorderSide(style: BorderStyle.none)) => base.copyWith(
        side: BorderSide(color: border),
      ),
      _ => base,
    };
  }
}
