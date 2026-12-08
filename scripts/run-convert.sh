#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DS="$ROOT/vendor/ds-image/root/var/www/onlyoffice/documentserver"
BIN="$ROOT/vendor/core/build/bin/linux_64"
LIB="$ROOT/vendor/core/build/lib/linux_64"
ICU="$(find "$ROOT/vendor/core/Common/3dParty/icu" -name 'libicuuc.so.74' | head -1 | xargs -r dirname)"

IN="$(realpath "$1")"
OUT="$(realpath -m "$2")"
TASK="$(mktemp --suffix=.xml)"

cat > "$TASK" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<TaskQueueDataConvert>
<m_sFileFrom>$IN</m_sFileFrom>
<m_sFileTo>$OUT</m_sFileTo>
<m_nFormatTo>513</m_nFormatTo>
<m_bIsNoBase64>true</m_bIsNoBase64>
<m_sFontDir>$DS/core-fonts</m_sFontDir>
<m_sAllFontsPath>$DS/server/FileConverter/bin/AllFonts.js</m_sAllFontsPath>
<m_sThemeDir>$DS/sdkjs/slide/themes</m_sThemeDir>
<m_sOverrideSdkJsPath>$DS/sdkjs</m_sOverrideSdkJsPath>
</TaskQueueDataConvert>
EOF

LD_LIBRARY_PATH="$LIB:$ICU:$DS/server/FileConverter/bin" "$BIN/x2t" "$TASK"
rm -f "$TASK"
ls -lh "$OUT"
