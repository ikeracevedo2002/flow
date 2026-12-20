#!/usr/bin/env bash
# Regenera assets/MaterialSymbolsRounded-subset.ttf: solo los glifos de
# Material Symbols (Rounded) que ofrece Flow al crear cuentas y categorías.
# Requiere fonttools (pip install fonttools) y el paquete material_symbols_icons_flow
# descomprimido en $1 (https://pub.dev/packages/material_symbols_icons_flow).
set -euo pipefail
pkg="${1:?ruta del paquete descomprimido}"
fonttools varLib.instancer "$pkg/lib/fonts/MaterialSymbolsRounded.ttf" FILL=0 GRAD=0 opsz=24 wght=400 -o /tmp/symbols-static.ttf
pyftsubset /tmp/symbols-static.ttf --unicodes="$(cat "$(dirname "$0")/symbols_codepoints.txt")" \
  --no-layout-closure --layout-features= --glyph-names \
  --output-file="$(dirname "$0")/../assets/MaterialSymbolsRounded-subset.ttf"
