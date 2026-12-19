import "package:flow/theme/flow_color_scheme.dart";
import "package:flow/theme/text_theme.dart";
import "package:flutter/material.dart";
import "package:shared_preferences/shared_preferences.dart";

/// Flow's default light/dark palettes, rebuilt here because the app's theme
/// registry transitively depends on native-only code (ObjectBox).
final FlowColorScheme _light = FlowColorScheme(
  name: "webLight",
  isDark: false,
  surface: const Color(0xfff5f6fa),
  onSurface: const Color(0xff111111),
  primary: const Color(0xff8600a5),
  onPrimary: const Color(0xfff5f6fa),
  secondary: const Color(0xfff5ccff),
  onSecondary: const Color(0xff33004f),
  customColors: const FlowCustomColors(
    income: Color(0xFF15803D),
    expense: Color(0xFFC42525),
    semi: Color(0xFF6A666D),
  ),
);

final FlowColorScheme _dark = FlowColorScheme(
  name: "webDark",
  isDark: true,
  surface: const Color(0xff141414),
  onSurface: const Color(0xfff5f6fa),
  primary: const Color(0xfff2c0ff),
  onPrimary: const Color(0xff141414),
  secondary: const Color(0xff050505),
  onSecondary: const Color(0xfff5f6fa),
  customColors: const FlowCustomColors(
    income: Color(0xFF32CC70),
    expense: Color(0xFFFF4040),
    semi: Color(0xFF97919B),
  ),
);

ThemeData buildWebTheme({required bool dark}) {
  final FlowColorScheme flow = dark ? _dark : _light;
  final ColorScheme colorScheme = flow.colorScheme;

  return ThemeData(
    useMaterial3: true,
    fontFamily: "Poppins",
    brightness: colorScheme.brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: colorScheme.surface,
    textTheme: flowTextTheme.apply(
      fontFamily: "Poppins",
      bodyColor: colorScheme.onSurface,
      displayColor: colorScheme.onSurface,
    ),
    appBarTheme: AppBarTheme(
      elevation: 0.0,
      scrolledUnderElevation: 0.0,
      backgroundColor: colorScheme.surface,
    ),
    cardTheme: CardThemeData(
      color: colorScheme.secondary,
      elevation: 0.0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
    ),
    listTileTheme: ListTileThemeData(iconColor: colorScheme.primary),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
    ),
    extensions: [flow.customColors],
  );
}

extension WebFlowColors on BuildContext {
  FlowCustomColors get flowColors =>
      Theme.of(this).extension<FlowCustomColors>()!;
}

/// The theme the user picked on the web (system, light or dark), kept in the
/// browser's storage.
final ValueNotifier<ThemeMode> webThemeMode = ValueNotifier(ThemeMode.system);

const String _themeModeKey = "flow.web.themeMode";

Future<void> loadWebThemeMode() async {
  final String? saved = (await SharedPreferences.getInstance()).getString(
    _themeModeKey,
  );
  webThemeMode.value = ThemeMode.values.asNameMap()[saved] ?? ThemeMode.system;
}

Future<void> setWebThemeMode(ThemeMode mode) async {
  webThemeMode.value = mode;
  await (await SharedPreferences.getInstance()).setString(
    _themeModeKey,
    mode.name,
  );
}
