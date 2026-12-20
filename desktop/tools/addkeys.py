#!/usr/bin/env python3
"""Añade líneas `clave|español|inglés` (de stdin) a src/i18n/extra.rs."""
import sys, pathlib
path = pathlib.Path(__file__).resolve().parent.parent / "src/i18n/extra.rs"
text = path.read_text()
head, tail = text.rsplit("];", 1)
lines = []
for raw in sys.stdin:
    raw = raw.rstrip("\n")
    if not raw.strip():
        continue
    key, es, en = raw.split("|")
    if f'("{key}"' in text:
        continue
    esc = lambda s: s.replace("\\", "\\\\").replace('"', '\\"')
    lines.append(f'    ("{key}", "{esc(es)}", "{esc(en)}"),\n')
path.write_text(head + "".join(lines) + "];" + tail)
