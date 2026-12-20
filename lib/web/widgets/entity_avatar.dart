import "dart:async";

import "package:flow/web/cloud_store.dart";
import "package:flow/web/lazy_fonts.dart";
import "package:flutter/material.dart";

/// Colors for accounts and categories on the web, picked per entity so each
/// keeps the same color everywhere (charts, chips, avatars).
const List<Color> entityPalette = [
  Color(0xFF8E44AD),
  Color(0xFF2E86DE),
  Color(0xFF16A085),
  Color(0xFFE67E22),
  Color(0xFFD35400),
  Color(0xFFC0392B),
  Color(0xFF27AE60),
  Color(0xFF2C3E50),
  Color(0xFFF39C12),
  Color(0xFF8E7CC3),
  Color(0xFF1ABC9C),
  Color(0xFFE84393),
];

/// A stable color for [uuid]; grey for none ("no category").
Color entityColor(String? uuid) {
  if (uuid == null) return const Color(0xFF8A8A8A);
  int hash = 0;
  for (final int unit in uuid.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return entityPalette[hash % entityPalette.length];
}

/// Colors for [uuids] shown side by side (e.g. chart slices): each keeps
/// its own [entityColor] unless an earlier one already took it.
List<Color> distinctEntityColors(List<String?> uuids) {
  final Set<Color> used = {};
  return [
    for (final String? uuid in uuids)
      () {
        Color color = entityColor(uuid);
        if (uuid != null) {
          int index = entityPalette.indexOf(color);
          for (
            int i = 0;
            i < entityPalette.length && used.contains(color);
            i++
          ) {
            index = (index + 1) % entityPalette.length;
            color = entityPalette[index];
          }
        }
        used.add(color);
        return color;
      }(),
  ];
}

/// What the app stored as `iconCode`: an icon font glyph or an emoji. Other
/// kinds (images, brand icons) fall back to the name's first letter.
sealed class ParsedIcon {
  const ParsedIcon();

  static const Map<String, String> _fontPackageMigration = {
    "material_symbols_icons": "material_symbols_icons_flow",
  };

  static ParsedIcon? parse(String? serialized) {
    if (serialized == null) return null;
    final int colon = serialized.indexOf(":");
    if (colon < 0) return null;
    final String payload = serialized.substring(colon + 1);
    switch (serialized.substring(0, colon)) {
      case "CharacterFlowIcon":
        return payload.characters.isEmpty
            ? null
            : EmojiIcon(payload.characters.first);
      case "IconFlowIcon":
        final List<String> parts = payload.split(",");
        if (parts.length != 3 || parts[0] == "SimpleIcons") return null;
        final int? codePoint = int.tryParse(parts[2], radix: 16);
        if (codePoint == null) return null;
        final String? package = parts[1] == "null" ? null : parts[1];
        return GlyphIcon(
          IconData(
            // ignore: non_const_argument_for_const_parameter
            codePoint,
            // ignore: non_const_argument_for_const_parameter
            fontFamily: parts[0],
            // ignore: non_const_argument_for_const_parameter
            fontPackage: _fontPackageMigration[package] ?? package,
          ),
        );
      default:
        return null;
    }
  }
}

class GlyphIcon extends ParsedIcon {
  final IconData icon;
  const GlyphIcon(this.icon);
}

class EmojiIcon extends ParsedIcon {
  final String emoji;
  const EmojiIcon(this.emoji);
}

/// Rounded square with an account's or category's icon on its color.
class EntityAvatar extends StatelessWidget {
  final CloudRow? row;
  final double size;

  /// Shown when [row] is null, e.g. for "no category".
  final IconData fallbackIcon;

  const EntityAvatar({
    super.key,
    required this.row,
    this.size = 32.0,
    this.fallbackIcon = Icons.category_outlined,
  });

  @override
  Widget build(BuildContext context) {
    final Color color = entityColor(row?.uuid);
    final ParsedIcon? icon = ParsedIcon.parse(row?.str("iconCode"));
    final String name = row?.str("name") ?? "";
    final double glyph = size * 0.56;

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: switch (icon) {
        GlyphIcon(:final icon) => _LazyIcon(icon, size: glyph, color: color),
        EmojiIcon(:final emoji) => Text(
          emoji,
          style: TextStyle(fontSize: glyph * 0.9),
        ),
        null when row == null => Icon(fallbackIcon, size: glyph, color: color),
        null => Text(
          name.characters.isEmpty ? "?" : name.characters.first.toUpperCase(),
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w700,
            fontSize: glyph * 0.8,
          ),
        ),
      },
    );
  }
}

/// An icon whose font may still be downloading (see lazy_fonts.dart).
class _LazyIcon extends StatelessWidget {
  final IconData icon;
  final double size;
  final Color color;

  const _LazyIcon(this.icon, {required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    unawaited(ensureIconFont(icon.fontFamily, icon.fontPackage));
    return Icon(icon, size: size, color: color);
  }
}
