#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BT="$ROOT/vendor/build_tools"

phase="${1:-all}"
case "$phase" in
  deps|core|all) ;;
  *) echo "usage: $0 [deps|core|all]" >&2; exit 2 ;;
esac

mkdir -p "$ROOT/tools/bin"
if [ ! -x "$ROOT/tools/bin/7zz" ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL -o "$tmp/7z.tar.xz" "https://www.7-zip.org/a/7z2501-linux-x64.tar.xz"
  tar -xf "$tmp/7z.tar.xz" -C "$ROOT/tools/bin"
  rm -rf "$tmp"
  trap - EXIT
fi
ln -sf 7zz "$ROOT/tools/bin/7z"
ln -sf /usr/bin/python3 "$ROOT/tools/bin/python"

export PATH="$ROOT/tools/bin:$PATH"
export BUILD_PLATFORM=linux_64

if [ ! -d "$BT/tools/linux/qt_build/Qt-5.9.9" ]; then
  (cd "$BT/tools/linux" && python3 ./qt_binary_fetch.py amd64)
fi
if [ ! -d "$BT/tools/linux/sysroot/ubuntu16-amd64-sysroot" ]; then
  (cd "$BT/tools/linux/sysroot" && python3 ./fetch.py amd64)
fi
if [ ! -f "$BT/config" ]; then
  (cd "$BT" && python3 ./configure.py --module builder --sysroot 1 \
    --qt-dir "$BT/tools/linux/qt_build/Qt-5.9.9" --update 0 --clean 0 --multiprocess 1)
fi

PATCHED=0
cleanup() {
  if [ "$PATCHED" = 1 ]; then
    git -C "$BT" checkout -- scripts/core_common/modules/heif.py scripts/core_common/modules/v8_89.py 2>/dev/null || true
  fi
}
trap cleanup EXIT

if [ -f "$ROOT/patches/build_tools.patch" ]; then
  if git -C "$BT" apply --reverse --check "$ROOT/patches/build_tools.patch" >/dev/null 2>&1; then
    PATCHED=1
  else
    git -C "$BT" apply "$ROOT/patches/build_tools.patch"
    PATCHED=1
  fi
fi

cd "$BT"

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
    "docbuilder", "pluginsmanager", "hunspell/test", "ooxml_crypt",
)
projects = [p for p in sln.get_projects("./sln.json", "linux_64") if not any(s in p for s in skip)]
for pro in projects:
    print("=== " + pro, flush=True)
    qmake.make("linux_64", pro)
PY
fi
