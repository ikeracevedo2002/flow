import "package:flow/theme/color_themes/registry.dart";
import "package:flow/theme/flow_color_scheme.dart";
import "package:flow/theme/flow_surfaces.dart";
import "package:flow/theme/navbar_theme.dart";
import "package:flow/theme/pie_theme_extension.dart";
import "package:flow/theme/text_theme.dart";
import "package:flow/widgets/general/content_width.dart";
import "package:flutter/material.dart";
import "package:pie_menu/pie_menu.dart";

export "flow_surfaces.dart";
export "helpers.dart";

const Color kTransparent = Color(0x00000000);

class ThemeFactory {
  /// Default interface font family.
  static const fontFamily = flowSansFamily;

  static const fontFamilyFallback = [
    "SF Pro Display",
    "SF UI Text",
    "Helvetica",
    "Product Sans",
    "Roboto",
    "sans-serif",
    "serif",
  ];

  final FlowColorScheme flowColorScheme;

  bool get isDark => flowColorScheme.isDark;
  ColorScheme get colorScheme => flowColorScheme.colorScheme;

  late final PieTheme pieTheme;
  late final ThemeData materialTheme;

  /// Whether this is the paper-and-ink variant used by the desktop layout.
  final bool ledger;

  ThemeFactory(this.flowColorScheme, {this.ledger = false}) {
    pieTheme = PieTheme(
      buttonTheme: PieButtonTheme(
        backgroundColor: colorScheme.secondary,
        iconColor: colorScheme.onSurface,
      ),
      buttonThemeHovered: PieButtonTheme(
        backgroundColor: colorScheme.secondary,
        iconColor: colorScheme.primary,
      ),
      overlayColor: colorScheme.surface.withAlpha(0xe0),
      pointerColor: kTransparent,
      angleOffset: 0.0,
      pointerSize: 2.0,
      tooltipTextStyle: flowTextTheme.displaySmall!.copyWith(
        color: colorScheme.onSurface,
      ),
      rightClickShowsMenu: true,
      menuAlignment: Alignment.center,
    );

    final Color bottomNavigationBarItemColor = isDark
        ? colorScheme.onSurface
        : colorScheme.primary;

    final TextTheme textTheme = flowTextTheme.apply(
      fontFamilyFallback: fontFamilyFallback,
      bodyColor: colorScheme.onSurface,
      displayColor: colorScheme.onSurface,
      decorationColor: colorScheme.onSurface,
    );

    final FlowSurfaces surfaces = ledger
        ? FlowSurfaces.ledger(colorScheme)
        : FlowSurfaces.fromColorScheme(colorScheme);

    materialTheme = _buildMaterialTheme(
      textTheme: textTheme,
      surfaces: surfaces,
      bottomNavigationBarItemColor: bottomNavigationBarItemColor,
    );
  }

  ThemeData _buildMaterialTheme({
    required TextTheme textTheme,
    required FlowSurfaces surfaces,
    required Color bottomNavigationBarItemColor,
  }) {
    final RoundedRectangleBorder mediumShape = RoundedRectangleBorder(
      borderRadius: .circular(FlowRadii.medium),
    );
    final Color menuColor = ledger && !isDark
        ? surfaces.card
        : colorScheme.surfaceContainerHigh;
    final Color subtleFill = colorScheme.onSurface.withAlpha(
      isDark ? 0x12 : 0x0a,
    );

    return ThemeData(
      useMaterial3: true,
      fontFamilyFallback: fontFamilyFallback,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      brightness: colorScheme.brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colorScheme.surface,
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          for (final MapEntry(:key, :value)
              in const PageTransitionsTheme().builders.entries)
            key: ContentWidthPageTransitionsBuilder(value),
        },
      ),
      canvasColor: colorScheme.surface,
      appBarTheme: AppBarThemeData(
        elevation: 0.0,
        scrolledUnderElevation: 0.0,
        centerTitle: false,
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        titleTextStyle: textTheme.headlineSmall,
      ),
      cardTheme: CardThemeData(
        color: surfaces.card,
        surfaceTintColor: kTransparent,
        elevation: 0.0,
        shape: RoundedRectangleBorder(
          borderRadius: .circular(FlowRadii.large),
          side: BorderSide(color: surfaces.border),
        ),
      ),
      chipTheme: ChipThemeData(
        labelStyle: textTheme.labelLarge!.copyWith(
          color: colorScheme.onSurface,
        ),
        secondaryLabelStyle: textTheme.labelLarge!.copyWith(
          color: colorScheme.onPrimaryContainer,
        ),
        backgroundColor: surfaces.card,
        selectedColor: colorScheme.primaryContainer,
        checkmarkColor: colorScheme.onPrimaryContainer,
        side: WidgetStateBorderSide.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.selected)
                ? colorScheme.primary.withAlpha(0x66)
                : surfaces.border,
          ),
        ),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 6.0),
        iconTheme: IconThemeData(color: colorScheme.primary, size: 18.0),
      ),
      extensions: [
        flowColorScheme.customColors,
        surfaces,
        PieThemeExtension(pieTheme: pieTheme),
        NavbarTheme(
          backgroundColor: surfaces.card.withAlpha(isDark ? 0xd9 : 0xe6),
          activeIconColor: colorScheme.primary,
          inactiveIconOpacity: 0.55,
          transactionButtonBackgroundColor: colorScheme.primary,
          transactionButtonForegroundColor: colorScheme.onPrimary,
        ),
      ],
      iconTheme: IconThemeData(
        color: colorScheme.onSurface,
        size: 24.0,
        fill: 1.0,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          iconColor: WidgetStateColor.fromMap({
            WidgetState.selected: colorScheme.primary,
            ~WidgetState.selected: colorScheme.onSurface,
          }),
          backgroundColor: WidgetStateColor.fromMap({
            WidgetState.selected: colorScheme.primary,
            WidgetState.pressed: colorScheme.onSurface.withAlpha(0x42),
            WidgetState.hovered: colorScheme.onSurface.withAlpha(0x28),
            WidgetState.focused: colorScheme.onSurface.withAlpha(0x28),
            WidgetState.any: kTransparent,
          }),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: mediumShape,
          minimumSize: const Size(64.0, 48.0),
          padding: const EdgeInsets.symmetric(horizontal: 22.0),
          textStyle: textTheme.labelLarge,
          elevation: 0.0,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          shape: mediumShape,
          minimumSize: const Size(64.0, 48.0),
          padding: const EdgeInsets.symmetric(horizontal: 22.0),
          textStyle: textTheme.labelLarge,
          backgroundColor: surfaces.card,
          foregroundColor: colorScheme.primary,
          shadowColor: colorScheme.primary.withAlpha(0x40),
          elevation: 2.0,
          side: BorderSide(color: surfaces.border),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: mediumShape,
          minimumSize: const Size(64.0, 48.0),
          padding: const EdgeInsets.symmetric(horizontal: 22.0),
          textStyle: textTheme.labelLarge,
          foregroundColor: colorScheme.onSurface,
          side: BorderSide(color: colorScheme.outline),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: mediumShape,
          textStyle: textTheme.labelLarge,
          foregroundColor: colorScheme.primary,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          textStyle: textTheme.labelLarge,
          selectedBackgroundColor: colorScheme.primaryContainer,
          selectedForegroundColor: colorScheme.onPrimaryContainer,
          side: BorderSide(color: surfaces.border),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        elevation: 0.0,
        focusElevation: 0.0,
        hoverElevation: 0.0,
        highlightElevation: 0.0,
        shape: RoundedRectangleBorder(borderRadius: .circular(FlowRadii.large)),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        selectedItemColor: bottomNavigationBarItemColor,
        unselectedItemColor: bottomNavigationBarItemColor.withAlpha(0x80),
        backgroundColor: surfaces.card,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colorScheme.surfaceContainerLow,
        modalBackgroundColor: colorScheme.surfaceContainerLow,
        surfaceTintColor: kTransparent,
        constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
        dragHandleColor: colorScheme.onSurface.withAlpha(0x40),
        dragHandleSize: const Size(36.0, 4.0),
        shape: const RoundedRectangleBorder(
          borderRadius: .vertical(top: Radius.circular(FlowRadii.extraLarge)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colorScheme.surfaceContainerLow,
        surfaceTintColor: kTransparent,
        shape: RoundedRectangleBorder(
          borderRadius: .circular(FlowRadii.extraLarge),
          side: BorderSide(color: surfaces.border),
        ),
        titleTextStyle: textTheme.headlineSmall,
        contentTextStyle: textTheme.bodyMedium,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: menuColor,
        surfaceTintColor: kTransparent,
        elevation: 8.0,
        shadowColor: const Color(0x40000000),
        textStyle: textTheme.bodyLarge,
        shape: RoundedRectangleBorder(
          borderRadius: .circular(FlowRadii.medium),
          side: BorderSide(color: surfaces.border),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(menuColor),
          surfaceTintColor: const WidgetStatePropertyAll(kTransparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: .circular(FlowRadii.medium),
              side: BorderSide(color: surfaces.border),
            ),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: colorScheme.inverseSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onInverseSurface,
        ),
        actionTextColor: colorScheme.inversePrimary,
        shape: RoundedRectangleBorder(
          borderRadius: .circular(FlowRadii.medium),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colorScheme.inverseSurface,
          borderRadius: .circular(8.0),
        ),
        textStyle: textTheme.labelMedium?.copyWith(
          color: colorScheme.onInverseSurface,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: surfaces.border,
        thickness: 1.0,
        space: 1.0,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: subtleFill,
        circularTrackColor: kTransparent,
        borderRadius: .circular(999.0),
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: const WidgetStatePropertyAll(kTransparent),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colorScheme.primary
              : colorScheme.onSurface.withAlpha(isDark ? 0x2e : 0x1f),
        ),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colorScheme.onPrimary
              : colorScheme.onSurface.withAlpha(0xb3),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: colorScheme.primary,
        inactiveTrackColor: subtleFill,
        thumbColor: colorScheme.primary,
        overlayColor: colorScheme.primary.withAlpha(0x1f),
      ),
      textTheme: textTheme,
      highlightColor: colorScheme.onSurface.withAlpha(0x12),
      splashColor: colorScheme.primary.withAlpha(0x14),
      hoverColor: colorScheme.onSurface.withAlpha(0x0a),
      listTileTheme: ListTileThemeData(
        iconColor: colorScheme.primary,
        selectedTileColor: colorScheme.primaryContainer,
        selectedColor: isDark ? colorScheme.primary : null,
        titleTextStyle: textTheme.bodyLarge,
        subtitleTextStyle: textTheme.bodyMedium!.copyWith(
          color: flowColorScheme.customColors.semi,
        ),
        shape: mediumShape,
        minLeadingWidth: 28.0,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16.0),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withAlpha(0x61);
          }
          if (states.contains(WidgetState.selected)) {
            return colorScheme.primary;
          }
          if (states.contains(WidgetState.pressed)) {
            return colorScheme.onSurface;
          }
          if (states.contains(WidgetState.hovered)) {
            return colorScheme.onSurface;
          }
          if (states.contains(WidgetState.focused)) {
            return colorScheme.onSurface;
          }
          return colorScheme.onSurfaceVariant;
        }),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: .circular(6.0)),
        fillColor: WidgetStateProperty.resolveWith((Set<WidgetState> states) {
          if (states.contains(WidgetState.disabled)) {
            if (states.contains(WidgetState.selected)) {
              return colorScheme.onSurface.withAlpha(0x61);
            }
            return kTransparent;
          }
          if (states.contains(WidgetState.selected)) {
            if (states.contains(WidgetState.error)) {
              return colorScheme.error;
            }
            return colorScheme.primary;
          }
          return kTransparent;
        }),
      ),
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: colorScheme.primary.withAlpha(isDark ? 0x60 : 0x40),
        cursorColor: colorScheme.primary,
        selectionHandleColor: colorScheme.primary,
      ),
      // Only `border` is set (no fill, no per-state borders) so fields that
      // opt out with `InputBorder.none`, like the transaction title, stay
      // borderless. Outline borders pick up `outline` / `primary` by state.
      inputDecorationTheme: InputDecorationThemeData(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16.0,
          vertical: 14.0,
        ),
        border: OutlineInputBorder(borderRadius: .circular(FlowRadii.medium)),
        hintStyle: textTheme.labelLarge?.copyWith(
          color: textTheme.labelLarge?.color?.withAlpha(0x80),
          fontWeight: FontWeight.w500,
        ),
      ),
      tabBarTheme: TabBarThemeData(
        dividerColor: surfaces.border,
        indicatorColor: colorScheme.primary,
        labelColor: colorScheme.onSurface,
        unselectedLabelColor: flowColorScheme.customColors.semi,
        labelStyle: textTheme.labelLarge,
        unselectedLabelStyle: textTheme.labelLarge,
      ),
    );
  }

  /// Returns a [ThemeFactory] instance based on the provided [themeName].
  ///
  /// Warm paper tone that light themes are pulled towards on desktop.
  ///
  /// Yellower than the final result, because [FlowColorScheme] tints light
  /// surfaces with the primary color afterwards.
  static const Color _paper = Color(0xFFF6F6E6);

  /// The desktop variant of this theme: warm paper in light themes, flat
  /// hairline cards in both, with the user's accent colors kept.
  ThemeFactory toLedger() => ThemeFactory(
    isDark
        ? flowColorScheme
        : flowColorScheme.copyWith(
            surface: Color.lerp(flowColorScheme.surface, _paper, 0.9),
          ),
    ledger: true,
  );

  /// If [themeName] is `null`, the default theme is returned.
  ///
  /// Pass [preferDark] to influence the choice of default theme.
  factory ThemeFactory.fromThemeName(
    String? themeName, {
    bool preferDark = false,
    bool preferOled = false,
  }) {
    final resolved = getTheme(themeName, preferDark: preferDark);

    return ThemeFactory(resolved);
  }
}
