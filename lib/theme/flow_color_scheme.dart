import "package:flow/theme/flow_custom_colors.dart";
import "package:flutter/material.dart";

export "package:flow/theme/flow_custom_colors.dart";

const _defaultLightBase = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF8500a6),
  onPrimary: Color(0xFFf5f6fa),
  secondary: Color(0xFFF5CCFF),
  onSecondary: Color(0xFF33004F),
  error: Color(0xFFff4040),
  onError: Color(0xFFf5f6fa),
  surface: Color(0xFFF5F6FA),
  onSurface: Color(0xFF0A000D),
);

const _defaultDarkBase = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFFF2C0FF),
  onPrimary: Color(0xFF222222),
  secondary: Color(0xFF111111),
  onSecondary: Color(0xFFf5f6fa),
  error: Color(0xFFff4040),
  onError: Color(0xFFf5f6fa),
  surface: Color(0xFF222222),
  onSurface: Color(0xFFF5F6FA),
);

class FlowColorScheme {
  final String name;

  final String? iconName;

  final bool isDark;

  final Color surface;
  final Color onSurface;

  final Color primary;
  final Color? onPrimary;
  final Color secondary;
  final Color? onSecondary;

  final Color? error;
  final Color? onError;

  final FlowCustomColors customColors;

  late final ColorScheme colorScheme;

  ThemeMode get mode => isDark ? ThemeMode.dark : ThemeMode.light;

  FlowColorScheme({
    required this.isDark,
    required this.surface,
    required this.onSurface,
    required this.primary,
    required this.secondary,
    required this.onSecondary,
    required this.customColors,
    required this.name,
    this.error,
    this.onError,
    this.onPrimary,
    this.iconName,
  }) {
    final defaultBase = (isDark ? _defaultDarkBase : _defaultLightBase);

    colorScheme = defaultBase.copyWith(
      // Light pages get a whisper of the brand color so white cards stand out.
      surface: isDark ? surface : _mix(surface, primary, 0.03),
      onSurface: onSurface,
      onSurfaceVariant: customColors.semi,
      primary: primary,
      onPrimary: onPrimary,
      secondary: secondary,
      onSecondary: onSecondary,
      error: error ?? defaultBase.error,
      onError: onError ?? defaultBase.onError,
      outline: onSurface.withAlpha(0x33),
      outlineVariant: customColors.semi,
      surfaceTint: primary,
      shadow: const Color(0xFF000000),
      scrim: const Color(0xFF000000),
      inverseSurface: onSurface,
      onInverseSurface: surface,
      inversePrimary: primary,
      primaryContainer: _primaryContainer,
      onPrimaryContainer: isDark ? primary : _mix(primary, _black, 0.35),
      surfaceContainerLowest: _container(-1),
      surfaceContainerLow: _container(0),
      surfaceContainer: _container(1),
      surfaceContainerHigh: _container(2),
      surfaceContainerHighest: _container(3),
    );
  }

  static const Color _black = Color(0xFF000000);
  static const Color _white = Color(0xFFFFFFFF);

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

  Color get _primaryContainer =>
      isDark ? _mix(surface, primary, 0.2) : _mix(_white, primary, 0.12);

  /// Builds a tonal surface ladder from [surface], gently tinted by [primary].
  ///
  /// Level `-1` is the most recessed tone. In dark themes higher levels get
  /// lighter, so stacked cards read as lifted; in light themes the lowest level
  /// is near-white paper that sits on top of the tinted page.
  Color _container(int level) {
    if (isDark) {
      if (level < 0) return _mix(surface, _black, 0.4);
      final double lift = 0.035 + level * 0.03;
      return _mix(_mix(surface, onSurface, lift), primary, 0.02 + level * 0.01);
    }

    if (level < 0) return _mix(_white, primary, 0.01);
    final double depth = 0.02 + level * 0.025;
    return _mix(_mix(surface, onSurface, depth), primary, 0.02 + level * 0.01);
  }

  FlowColorScheme copyWith({
    Color? surface,
    Color? onSurface,
    Color? primary,
    Color? onPrimary,
    Color? secondary,
    Color? onSecondary,
    Color? error,
    Color? onError,
    FlowCustomColors? customColors,
    String? name,
    String? iconName,
  }) {
    return FlowColorScheme(
      isDark: isDark,
      surface: surface ?? this.surface,
      onSurface: onSurface ?? this.onSurface,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      secondary: secondary ?? this.secondary,
      onSecondary: onSecondary ?? this.onSecondary,
      error: error ?? this.error,
      onError: onError ?? this.onError,
      customColors: customColors ?? this.customColors,
      name: name ?? this.name,
      iconName: iconName ?? this.iconName,
    );
  }
}

enum FlowThemeMode { light, dark, oled }
