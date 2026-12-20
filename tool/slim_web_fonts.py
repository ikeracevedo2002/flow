#!/usr/bin/env python3
"""Keeps the web build's first load small.

Flutter web downloads every font in FontManifest.json before it draws the
first frame. With --no-tree-shake-icons (needed because icons are stored as
code points) that is ~17 MB of icon fonts, so the page stays white for a long
time after each deploy. This script, run after `flutter build web`:

- keeps only the fonts the first screen needs (Poppins, Material Icons);
- turns the Material Symbols variable fonts (fill, weight, grade and
  optical size axes) into static fonts at their default values, which is
  all the web draws: every icon stays, ~15 MB becomes ~1.8 MB per style;
- leaves those out of the manifest: the app loads them in the background
  (lib/web/lazy_fonts.dart);
- deletes fonts the web app never draws (brand icons, toast icons).

Usage: pip install fonttools && python3 tool/slim_web_fonts.py [build/web]
"""
import json
import os
import sys

from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

EAGER = {"Poppins", "MaterialIcons"}
LAZY = {
    "packages/material_symbols_icons_flow/MaterialSymbolsRounded",
    "packages/material_symbols_icons_flow/MaterialSymbolsOutlined",
    "packages/material_symbols_icons_flow/MaterialSymbolsSharp",
}


def make_static(path: str) -> int:
    """Pins every variation axis to its default; returns the new size."""
    font = TTFont(path)
    if "fvar" in font:
        defaults = {a.axisTag: a.defaultValue for a in font["fvar"].axes}
        instantiateVariableFont(font, defaults, inplace=True)
        font.save(path)
    return os.path.getsize(path)


def main(build_dir: str) -> None:
    assets = os.path.join(build_dir, "assets")
    manifest_path = os.path.join(assets, "FontManifest.json")
    with open(manifest_path, encoding="utf-8") as f:
        families = json.load(f)

    kept, removed_bytes = [], 0
    for family in families:
        name = family["family"]
        if name in EAGER:
            kept.append(family)
            continue
        for font in family["fonts"]:
            path = os.path.join(assets, font["asset"])
            if not os.path.exists(path):
                continue
            size = os.path.getsize(path)
            removed_bytes += size
            if name in LAZY:
                after = make_static(path)
                removed_bytes -= after
                print(f"lazy    {size / 1e6:5.1f} → {after / 1e6:.1f} MB  {name}")
            else:
                os.remove(path)
                print(f"deleted {size / 1e6:5.1f} MB  {name}")

    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(kept, f, separators=(",", ":"))
    print(f"Startup downloads {removed_bytes / 1e6:.1f} MB less")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "build/web")
