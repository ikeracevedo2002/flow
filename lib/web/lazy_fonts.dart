import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

/// Icon fonts the web build leaves out of FontManifest.json (see
/// tool/slim_web_fonts.py): Flutter web downloads every manifest font before
/// drawing the first frame, and these are ~15 MB. They're loaded here
/// instead, after the app is on screen; icons appear as soon as they arrive.
const String _symbolsPackage = "material_symbols_icons_flow";

const Map<String, String> lazyIconFonts = {
  "MaterialSymbolsRounded":
      "packages/$_symbolsPackage/lib/fonts/MaterialSymbolsRounded.ttf",
  "MaterialSymbolsOutlined":
      "packages/$_symbolsPackage/lib/fonts/MaterialSymbolsOutlined.ttf",
  "MaterialSymbolsSharp":
      "packages/$_symbolsPackage/lib/fonts/MaterialSymbolsSharp.ttf",
};

final Map<String, Future<void>> _loading = {};

/// Starts loading [family] (as in [IconData.fontFamily]) if it's one of the
/// [lazyIconFonts]; safe to call on every build.
Future<void> ensureIconFont(String? family, [String? package]) {
  final String? asset = lazyIconFonts[family];
  if (asset == null || (package != null && package != _symbolsPackage)) {
    return Future.value();
  }
  return _loading[family!] ??= _load(family, asset);
}

Future<void> _load(String family, String asset) async {
  try {
    await (FontLoader(
      "packages/$_symbolsPackage/$family",
    )..addFont(rootBundle.load(asset))).load();
  } catch (e) {
    // Not fatal: icons stay blank, the rest of the app works
    debugPrint("Couldn't load $family: $e");
  }
}

/// The family used by Flow's icon presets, fetched right after startup.
void preloadIconFonts() =>
    unawaited(ensureIconFont("MaterialSymbolsRounded", _symbolsPackage));
