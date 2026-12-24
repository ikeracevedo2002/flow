import "package:flutter/material.dart";

/// Corner radii shared by cards, sheets, inputs and buttons.
///
/// Keeping these in one place keeps the rounded, pebble-like silhouette
/// consistent across the app.
abstract final class FlowRadii {
  /// Small controls such as chips and icon plates.
  static const double small = 12.0;

  /// Inputs, buttons and list rows.
  static const double medium = 16.0;

  /// Cards and tiles.
  static const double large = 24.0;

  /// Sheets and dialogs.
  static const double extraLarge = 32.0;
}

/// Design tokens that describe how raised surfaces are drawn.
///
/// Cards are painted with [card] fill, a hairline [border], and a stack of
/// soft [shadows] so they appear lifted off the page. Interactive accents use
/// [glow] to cast a colored halo instead of a neutral drop shadow.
@immutable
class FlowSurfaces extends ThemeExtension<FlowSurfaces> {
  /// Fill color for cards and tiles.
  final Color card;

  /// Fill color for surfaces nested inside a [card].
  final Color cardInset;

  /// Hairline color that outlines cards and separates rows.
  final Color border;

  /// Layered drop shadow that makes cards look lifted.
  final List<BoxShadow> shadows;

  /// Shadow for floating chrome such as the navigation bar.
  final List<BoxShadow> floatingShadows;

  /// Whether the surfaces are designed for a dark background.
  final bool isDark;

  /// Corner radius that replaces the default one on raised cards.
  ///
  /// `null` keeps each card's own shape.
  final double? cardRadius;

  const FlowSurfaces({
    required this.card,
    required this.cardInset,
    required this.border,
    required this.shadows,
    required this.floatingShadows,
    required this.isDark,
    this.cardRadius,
  });

  /// Derives surface tokens from a resolved [ColorScheme].
  factory FlowSurfaces.fromColorScheme(ColorScheme scheme) {
    final bool isDark = scheme.brightness == Brightness.dark;

    if (isDark) {
      return FlowSurfaces(
        isDark: true,
        card: scheme.surfaceContainer,
        cardInset: scheme.surfaceContainerHighest,
        border: scheme.onSurface.withAlpha(0x14),
        shadows: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 2.0,
            offset: .new(0, 1),
          ),
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 16.0,
            offset: .new(0, 8),
          ),
          BoxShadow(
            color: Color(0x29000000),
            blurRadius: 40.0,
            spreadRadius: -8.0,
            offset: .new(0, 20),
          ),
        ],
        floatingShadows: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 24.0,
            offset: .new(0, 12),
          ),
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 4.0,
            offset: .new(0, 2),
          ),
        ],
      );
    }

    final Color tint = Color.lerp(
      const Color(0xFF000000),
      scheme.primary,
      0.4,
    )!;

    return FlowSurfaces(
      isDark: false,
      card: scheme.surfaceContainerLowest,
      cardInset: scheme.surfaceContainerLow,
      border: scheme.onSurface.withAlpha(0x0f),
      shadows: [
        BoxShadow(
          color: tint.withAlpha(0x0d),
          blurRadius: 2.0,
          offset: const .new(0, 1),
        ),
        BoxShadow(
          color: tint.withAlpha(0x0f),
          blurRadius: 12.0,
          offset: const .new(0, 4),
        ),
        BoxShadow(
          color: tint.withAlpha(0x14),
          blurRadius: 36.0,
          spreadRadius: -10.0,
          offset: const .new(0, 18),
        ),
      ],
      floatingShadows: [
        BoxShadow(
          color: tint.withAlpha(0x26),
          blurRadius: 28.0,
          offset: const .new(0, 12),
        ),
        BoxShadow(
          color: tint.withAlpha(0x12),
          blurRadius: 4.0,
          offset: const .new(0, 1),
        ),
      ],
    );
  }

  /// Surface tokens for the desktop "ledger" look.
  ///
  /// Cards are printed boxes rather than lifted panels: an ink hairline, tight
  /// corners and no shadow.
  factory FlowSurfaces.ledger(ColorScheme scheme) {
    final FlowSurfaces base = FlowSurfaces.fromColorScheme(scheme);

    return base.copyWith(
      card: Color.lerp(
        scheme.surface,
        base.isDark ? scheme.onSurface : const Color(0xFFFFFFFF),
        base.isDark ? 0.03 : 0.45,
      ),
      border: scheme.onSurface.withAlpha(base.isDark ? 0x26 : 0x24),
      shadows: const [],
      cardRadius: 6.0,
    );
  }

  /// A colored halo for interactive accents such as primary buttons.
  ///
  /// [strength] scales the halo's opacity, from `0.0` (none) to `1.0`.
  List<BoxShadow> glow(Color color, {double strength = 1.0}) {
    final double base = isDark ? 0.45 : 0.35;

    return [
      BoxShadow(
        color: color.withValues(alpha: base * strength),
        blurRadius: 24.0,
        spreadRadius: -4.0,
        offset: const Offset(0, 8),
      ),
      BoxShadow(
        color: color.withValues(alpha: base * 0.6 * strength),
        blurRadius: 6.0,
        offset: const Offset(0, 2),
      ),
    ];
  }

  @override
  FlowSurfaces copyWith({
    Color? card,
    Color? cardInset,
    Color? border,
    List<BoxShadow>? shadows,
    List<BoxShadow>? floatingShadows,
    bool? isDark,
    double? cardRadius,
  }) {
    return FlowSurfaces(
      card: card ?? this.card,
      cardInset: cardInset ?? this.cardInset,
      border: border ?? this.border,
      shadows: shadows ?? this.shadows,
      floatingShadows: floatingShadows ?? this.floatingShadows,
      isDark: isDark ?? this.isDark,
      cardRadius: cardRadius ?? this.cardRadius,
    );
  }

  @override
  FlowSurfaces lerp(FlowSurfaces? other, double t) {
    if (other is! FlowSurfaces) return this;

    return FlowSurfaces(
      card: Color.lerp(card, other.card, t)!,
      cardInset: Color.lerp(cardInset, other.cardInset, t)!,
      border: Color.lerp(border, other.border, t)!,
      shadows: BoxShadow.lerpList(shadows, other.shadows, t)!,
      floatingShadows: BoxShadow.lerpList(
        floatingShadows,
        other.floatingShadows,
        t,
      )!,
      isDark: t < 0.5 ? isDark : other.isDark,
      cardRadius: t < 0.5 ? cardRadius : other.cardRadius,
    );
  }
}
