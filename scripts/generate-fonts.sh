#!/usr/bin/env bash
set -euo pipefail

DS="${1:?usage: generate-fonts.sh <documentserver-dir>}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$DS/server/FileConverter/bin"
CORE="$DS/core-fonts"
SDKJS="$DS/sdkjs"
GEN=""
LIB=""
ICU=""

if [ -x "$ROOT/vendor/core/build/bin/linux_64/allfontsgen" ]; then
  GEN="$ROOT/vendor/core/build/bin/linux_64/allfontsgen"
  LIB="$ROOT/vendor/core/build/lib/linux_64"
  ICU="$(find "$ROOT/vendor/core/Common/3dParty/icu" -name 'libicuuc.so.*' -print 2>/dev/null | sort -V | tail -1 | xargs -r dirname)"
  for f in cmap.bin icudtl.dat icudtl_extra.dat; do
    if [ ! -e "$ROOT/vendor/core/build/bin/linux_64/$f" ] && [ -e "$BIN/$f" ]; then
      cp -n "$BIN/$f" "$ROOT/vendor/core/build/bin/linux_64/"
    fi
  done
else
  GEN="$DS/server/tools/allfontsgen"
fi

[ -x "$GEN" ] || { echo "allfontsgen not found: $GEN" >&2; exit 1; }
[ -d "$CORE" ] || { echo "missing $CORE" >&2; exit 1; }
[ -d "$SDKJS" ] || { echo "missing $SDKJS" >&2; exit 1; }

mkdir -p "$DS/fonts" "$SDKJS/common/Images"
chmod u+w "$BIN" "$SDKJS/common/Images" "$SDKJS/common" "$DS/fonts" 2>/dev/null || true
chmod u+w "$BIN/AllFonts.js" "$BIN/font_selection.bin" "$SDKJS/common/AllFonts.js" 2>/dev/null || true

if [ -z "$LIB" ]; then
  cp -f "$GEN" "$BIN/allfontsgen"
  chmod u+w "$BIN/allfontsgen"
  GEN="$BIN/allfontsgen"
fi

LD_PATH="$BIN"
if [ -n "$LIB" ]; then
  LD_PATH="$LIB:$BIN"
  if [ -n "$ICU" ]; then
    LD_PATH="$LIB:$ICU:$BIN"
  fi
fi

HOME=/tmp LD_LIBRARY_PATH="$LD_PATH" "$GEN" \
  --input="$CORE" \
  --allfonts-web="$SDKJS/common/AllFonts.js" \
  --allfonts="$BIN/AllFonts.js" \
  --images="$SDKJS/common/Images" \
  --selection="$BIN/font_selection.bin" \
  --output-web="$DS/fonts" \
  --use-system=true \
  --use-system-user-fonts=false
