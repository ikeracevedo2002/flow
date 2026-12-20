#!/usr/bin/env python3
"""Genera desktop/src/i18n/strings.rs a partir de lib/web/web_strings.dart.

Uso: python3 desktop/tools/gen_strings.py (desde la raíz del repositorio).
Mantiene los textos de la web como única fuente de verdad; los textos
propios del escritorio van aparte, en desktop/src/i18n/extra.rs.
"""
import re
import sys

src = open("lib/web/web_strings.dart", encoding="utf-8").read()
body = src[src.index("_strings = {") + len("_strings = {"):]

pos = 0
entries = {}

STR = re.compile(r'"((?:[^"\\]|\\.)*)"')


def unescape(s):
    out = []
    i = 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            out.append({"n": "\n", '"': '"', "\\": "\\", "$": "$", "'": "'"}.get(n, n))
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def skip_ws(i):
    while True:
        while i < len(body) and body[i] in " \t\r\n":
            i += 1
        if body.startswith("//", i):
            i = body.index("\n", i)
        else:
            return i


def read_strings(i):
    parts = []
    while True:
        i = skip_ws(i)
        m = STR.match(body, i)
        if not m:
            return "".join(parts), i
        parts.append(unescape(m.group(1)))
        i = m.end()


i = 0
while True:
    i = skip_ws(i)
    if body.startswith("};", i):
        break
    m = STR.match(body, i)
    if not m:
        sys.exit(f"inesperado en {body[i:i+60]!r}")
    key = m.group(1)
    i = skip_ws(m.end())
    assert body[i] == ":", body[i : i + 20]
    i = skip_ws(i + 1)
    assert body[i] == "(", body[i : i + 20]
    es, i = read_strings(i + 1)
    i = skip_ws(i)
    assert body[i] == ",", body[i : i + 20]
    en, i = read_strings(i + 1)
    i = skip_ws(i)
    if body[i] == ",":
        i = skip_ws(i + 1)
    assert body[i] == ")", body[i : i + 20]
    i = skip_ws(i + 1)
    assert body[i] == ",", body[i : i + 20]
    i += 1
    entries[key] = (es, en)


def rs(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


with open("desktop/src/i18n/strings.rs", "w", encoding="utf-8") as out:
    out.write("// Generado por desktop/tools/gen_strings.py desde lib/web/web_strings.dart.\n")
    out.write("// No editar a mano: vuelve a ejecutar el script.\n\n")
    out.write("/// (clave, español, inglés), ordenado por clave.\n")
    out.write("pub(super) static STRINGS: &[(&str, &str, &str)] = &[\n")
    for key in sorted(entries):
        es, en = entries[key]
        out.write(f"    ({rs(key)}, {rs(es)}, {rs(en)}),\n")
    out.write("];\n")
print(len(entries), "textos")
