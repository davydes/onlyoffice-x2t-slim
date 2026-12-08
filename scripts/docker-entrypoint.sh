#!/usr/bin/env bash
set -euo pipefail

DS="${DS_ROOT:-/var/www/onlyoffice/documentserver}"
BIN="$DS/server/FileConverter/bin"
CUSTOM="${CUSTOM_FONTS_DIR:-/data/custom-fonts}"

has_fonts() {
  [ -d "$CUSTOM" ] || return 1
  find -L "$CUSTOM" -type f \
    \( -iname '*.ttf' -o -iname '*.otf' -o -iname '*.ttc' \) -print -quit 2>/dev/null | grep -q .
}

rm -rf "$DS/core-fonts/custom"
mkdir -p "$DS/core-fonts/custom"
if has_fonts; then
  cp -aL "$CUSTOM"/. "$DS/core-fonts/custom"/
fi

mkdir -p /tmp/font-images /tmp/fonts
HOME=/tmp LD_LIBRARY_PATH="$BIN" "$BIN/allfontsgen" \
  --input="$DS/core-fonts" \
  --allfonts-web=/tmp/AllFonts-web.js \
  --allfonts="$BIN/AllFonts.js" \
  --images=/tmp/font-images \
  --selection="$BIN/font_selection.bin" \
  --output-web=/tmp/fonts \
  --use-system=true \
  --use-system-user-fonts=false

exec "${CONVERT_SERVER:-/usr/local/bin/convert-server}" "$@"
