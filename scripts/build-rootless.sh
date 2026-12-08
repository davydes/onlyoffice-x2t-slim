#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="$ROOT/tools/bin:$PATH"
export BUILD_PLATFORM=linux_64
ln -sf /usr/bin/python3 "$ROOT/tools/bin/python"
[ -x "$ROOT/tools/bin/7zz" ] && ln -sf 7zz "$ROOT/tools/bin/7z"

cd "$ROOT/vendor/build_tools"

if [ -f "$ROOT/patches/build_tools.patch" ]; then
  if ! git apply --reverse --check "$ROOT/patches/build_tools.patch" >/dev/null 2>&1; then
    git apply "$ROOT/patches/build_tools.patch"
  fi
fi

phase="${1:-all}"

if [ "$phase" = "deps" ] || [ "$phase" = "all" ]; then
  python3 - <<'PY'
import sys
sys.path[:0] = ["scripts", "scripts/core_common", "scripts/core_common/modules", "scripts/develop"]
import config
config.parse()
config.parse_defaults()
import make_common
import cef
cef.make = lambda: None
make_common.make()
PY
fi

if [ "$phase" = "core" ] || [ "$phase" = "all" ]; then
  python3 - <<'PY'
import sys
sys.path[:0] = ["scripts", "scripts/core_common", "scripts/core_common/modules"]
import config, qmake, sln
config.parse()
config.parse_defaults()
skip = (
    "/Test/", "vboxtester", "standardtester", "x2ttester", "MetafileTester",
    "docbuilder", "AllFontsGen", "allthemesgen", "pluginsmanager",
    "hunspell/test", "ooxml_crypt",
)
projects = [p for p in sln.get_projects("./sln.json", "linux_64") if not any(s in p for s in skip)]
for pro in projects:
    print("=== " + pro, flush=True)
    qmake.make("linux_64", pro)
PY
fi
