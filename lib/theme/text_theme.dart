import "package:flutter/material.dart";

/// Family used for interface text and most numbers.
///
/// Manrope's tabular figures keep amounts aligned in lists.
const String flowSansFamily = "Manrope";

/// Editorial serif reserved for hero figures and large headings.
const String flowSerifFamily = "Instrument Serif";

const List<FontFeature> _tabularFigures = [FontFeature.tabularFigures()];

TextStyle _sans(
  double size,
  FontWeight weight, {
  double letterSpacing = 0.0,
  double height = 1.3,
}) => TextStyle(
  fontFamily: flowSansFamily,
  fontSize: size,
  fontWeight: weight,
  letterSpacing: letterSpacing,
  height: height,
  fontFeatures: _tabularFigures,
  decoration: TextDecoration.none,
);

TextStyle _serif(double size, {double letterSpacing = -0.5}) => TextStyle(
  fontFamily: flowSerifFamily,
  fontSize: size,
  fontWeight: FontWeight.w400,
  letterSpacing: letterSpacing,
  height: 1.08,
  decoration: TextDecoration.none,
);

/// Flow's type scale.
///
/// `displayLarge` and `displayMedium` use the serif for hero numbers such as
/// the total balance and amount entry. Every other role uses the sans family
/// with tightened tracking on large sizes and slightly opened tracking on
/// small labels for legibility.
final TextTheme flowTextTheme = TextTheme(
  displayLarge: _serif(60.0, letterSpacing: -1.2),
  displayMedium: _serif(46.0, letterSpacing: -0.8),
  displaySmall: _sans(26.0, FontWeight.w700, letterSpacing: -0.9, height: 1.2),
  headlineLarge: _sans(
    30.0,
    FontWeight.w800,
    letterSpacing: -0.9,
    height: 1.15,
  ),
  headlineMedium: _sans(
    23.0,
    FontWeight.w700,
    letterSpacing: -0.5,
    height: 1.2,
  ),
  headlineSmall: _sans(
    18.0,
    FontWeight.w700,
    letterSpacing: -0.3,
    height: 1.25,
  ),
  titleLarge: _sans(22.0, FontWeight.w700, letterSpacing: -0.4, height: 1.25),
  titleMedium: _sans(18.0, FontWeight.w600, letterSpacing: -0.2),
  titleSmall: _sans(16.0, FontWeight.w600, letterSpacing: -0.1),
  bodyLarge: _sans(16.0, FontWeight.w500, height: 1.45),
  bodyMedium: _sans(14.0, FontWeight.w500, height: 1.4),
  bodySmall: _sans(11.0, FontWeight.w500, letterSpacing: 0.1, height: 1.35),
  labelLarge: _sans(14.0, FontWeight.w600, letterSpacing: 0.1),
  labelMedium: _sans(12.0, FontWeight.w600, letterSpacing: 0.2),
  labelSmall: _sans(11.0, FontWeight.w600, letterSpacing: 0.3),
);
