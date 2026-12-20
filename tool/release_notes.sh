#!/usr/bin/env bash
# Writes the changelog of a release in Markdown: the commits since the
# previous release tag (flow-v*), grouped by platform from the commit subject.
#
#   tool/release_notes.sh <new-tag> [<commit>]   > notes.md
#
# Without an earlier flow-v* tag, it lists everything since this fork's first
# own commit (FORK_START: "Add Flow Cloud"), leaving out upstream's history.
set -euo pipefail

new_tag="${1:?usage: release_notes.sh <new-tag> [<commit>]}"
head="${2:-HEAD}"

previous="$(git tag --list 'flow-v*' --sort=-v:refname --merged "$head" | grep -vx "$new_tag" | head -n1 || true)"
FORK_START="c357349"
if [ -n "$previous" ]; then
  range="$previous..$head"
else
  range="$FORK_START^..$head"
fi

desktop=() web=() mobile=() cloud=() other=()
while IFS=$'\t' read -r hash subject; do
  [ -z "$hash" ] && continue
  line="- ${subject} (\`${hash}\`)"
  lower="$(printf '%s' "$subject" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    "desktop web"*|web*) web+=("$line") ;;
    desktop*|escritorio*) desktop+=("$line") ;;
    ios*|android*|app*|mobile*) mobile+=("$line") ;;
    mcp*|email*|e-mail*|ingest*|cloud*|supabase*|rate*|track*|gmail*|apple\ pay*) cloud+=("$line") ;;
    *) other+=("$line") ;;
  esac
done < <(git log --no-merges --pretty=format:'%h%x09%s' "$range"; echo)

section() {
  local title="$1"; shift
  [ "$#" -eq 0 ] && return 0
  printf '### %s\n\n' "$title"
  printf '%s\n' "$@"
  printf '\n'
}

printf '## Novedades\n\n'
if [ -n "$previous" ]; then
  printf 'Cambios desde `%s`.\n\n' "$previous"
else
  printf 'Primera versión de esta edición de Flow (web, sincronización con la nube y escritorio).\n\n'
fi
total=$(( ${#desktop[@]} + ${#web[@]} + ${#mobile[@]} + ${#cloud[@]} + ${#other[@]} ))
if [ "$total" -eq 0 ]; then
  printf 'Sin cambios de código desde la versión anterior.\n\n'
fi
section "Escritorio (Windows)" ${desktop[@]+"${desktop[@]}"}
section "Web" ${web[@]+"${web[@]}"}
section "App móvil (iPhone y Android)" ${mobile[@]+"${mobile[@]}"}
section "Flow Cloud (sincronización, correo, IA y Claude)" ${cloud[@]+"${cloud[@]}"}
section "Otros" ${other[@]+"${other[@]}"}

cat <<'EOF'
## Descargas

| Archivo | Para |
| --- | --- |
| `Flow-*-windows.exe` | Windows 10/11 (64 bits). Sin firmar: si SmartScreen avisa, «Más información › Ejecutar de todas formas». |
| `Flow-*-android.apk` | Android. Activa «Instalar apps desconocidas» para el navegador o el gestor de archivos. |
| `Flow-*-ios-unsigned.ipa` | iPhone. Sin firmar: fírmala con tu Apple ID con Sideloadly, AltStore o xtool (con una cuenta gratuita caduca a los 7 días). |
EOF
