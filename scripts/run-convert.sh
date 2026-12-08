#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DS="$ROOT/vendor/ds-image/root/var/www/onlyoffice/documentserver"
BIN="$ROOT/vendor/core/build/bin/linux_64"
LIB="$ROOT/vendor/core/build/lib/linux_64"
ICU="$(find "$ROOT/vendor/core/Common/3dParty/icu" -name 'libicuuc.so.*' -print 2>/dev/null | sort -V | tail -1 | xargs -r dirname)"

IN="$(realpath "$1")"
OUT="$(realpath -m "$2")"
TASK="$(mktemp --suffix=.xml)"
trap 'rm -f "$TASK"' EXIT

CFG="$BIN/DoctRenderer.config"
if [ ! -f "$CFG" ]; then
  python3 - "$CFG" "$DS" <<'PY'
import html, sys
cfg, ds = sys.argv[1], sys.argv[2]
e = lambda s: html.escape(s, quote=False)
open(cfg, "w").write(f"""<Settings>
<file>{e(ds)}/sdkjs/common/Native/native.js</file>
<file>{e(ds)}/sdkjs/common/Native/jquery_native.js</file>
<allfonts>{e(ds)}/server/FileConverter/bin/AllFonts.js</allfonts>
<file>{e(ds)}/web-apps/vendor/xregexp/xregexp-all-min.js</file>
<sdkjs>{e(ds)}/sdkjs</sdkjs>
<dictionaries>{e(ds)}/dictionaries</dictionaries>
</Settings>""")
PY
fi

python3 - "$TASK" "$IN" "$OUT" "$DS" <<'PY'
import html, sys
task, in_, out, ds = sys.argv[1:5]
e = lambda s: html.escape(s, quote=False)
open(task, "w").write(f"""<?xml version="1.0" encoding="utf-8"?>
<TaskQueueDataConvert>
<m_sFileFrom>{e(in_)}</m_sFileFrom>
<m_sFileTo>{e(out)}</m_sFileTo>
<m_nFormatTo>513</m_nFormatTo>
<m_bIsNoBase64>true</m_bIsNoBase64>
<m_sFontDir>{e(ds)}/core-fonts</m_sFontDir>
<m_sAllFontsPath>{e(ds)}/server/FileConverter/bin/AllFonts.js</m_sAllFontsPath>
<m_sThemeDir>{e(ds)}/sdkjs/slide/themes</m_sThemeDir>
<m_sOverrideSdkJsPath>{e(ds)}/sdkjs</m_sOverrideSdkJsPath>
</TaskQueueDataConvert>""")
PY

LD_PATH="$LIB"
if [ -n "$ICU" ]; then
  LD_PATH="$LD_PATH:$ICU"
fi
LD_PATH="$LD_PATH:$DS/server/FileConverter/bin"

LD_LIBRARY_PATH="$LD_PATH" "$BIN/x2t" "$TASK"
test -s "$OUT"
ls -lh "$OUT"
