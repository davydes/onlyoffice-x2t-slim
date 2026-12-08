#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/vendor/ds-image"
LAYERS="$OUT/layers"
ROOTFS="$OUT/root"
DS_IMAGE="${DS_IMAGE:-$(sed -n 's/^ARG DS_IMAGE=//p' "$ROOT/Dockerfile.runtime" | head -1)}"
REPO="${DS_IMAGE%@*}"
DIGEST="${DS_IMAGE##*@}"
if [ -z "$REPO" ] || [ "${DIGEST#sha256:}" = "$DIGEST" ]; then
  echo "DS_IMAGE must look like <repo>@sha256:<digest>; check Dockerfile.runtime" >&2
  exit 1
fi

mkdir -p "$LAYERS"
rm -rf "$ROOTFS"
mkdir -p "$ROOTFS"

token() {
  curl -fsS --max-time 30 "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$REPO:pull" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])'
}

TOKEN="$(token)"
curl -fsS --max-time 60 -H "Authorization: Bearer $TOKEN" \
  -H "Accept: application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json" \
  "https://registry-1.docker.io/v2/$REPO/manifests/$DIGEST" -o "$OUT/manifest.json"

python3 - "$OUT/manifest.json" "$LAYERS/list.txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
open(sys.argv[2], "w").write("\n".join(l["digest"] for l in d["layers"]) + "\n")
PY

python3 - "$LAYERS" "$LAYERS/list.txt" <<'PY'
import os, sys
d, lst = sys.argv[1], sys.argv[2]
keep = {line.strip().replace("sha256:", "", 1) + ".tar.gz" for line in open(lst) if line.strip()}
for name in os.listdir(d):
    if name.endswith(".tar.gz") and name not in keep:
        os.remove(os.path.join(d, name))
PY

while IFS= read -r layer || [ -n "$layer" ]; do
  [ -z "$layer" ] && continue
  file="$LAYERS/${layer#sha256:}.tar.gz"
  if [ ! -s "$file" ]; then
    echo "download $layer"
    TOKEN="$(token)"
    curl -fSL --retry 3 -H "Authorization: Bearer $TOKEN" \
      "https://registry-1.docker.io/v2/$REPO/blobs/$layer" -o "$file"
  fi
  expected="${layer#sha256:}"
  actual="$(sha256sum "$file" | awk '{print $1}')"
  if [ "$actual" != "$expected" ]; then
    rm -f "$file"
    echo "digest mismatch for $layer" >&2
    exit 1
  fi
done < "$LAYERS/list.txt"

while IFS= read -r layer || [ -n "$layer" ]; do
  [ -z "$layer" ] && continue
  file="$LAYERS/${layer#sha256:}.tar.gz"
  echo "extract $(basename "$file")"
  tar -xzf "$file" -C "$ROOTFS" --wildcards \
    'var/www/onlyoffice/documentserver/server/FileConverter/*' \
    'var/www/onlyoffice/documentserver/server/tools/*' \
    'var/www/onlyoffice/documentserver/sdkjs/*' \
    'var/www/onlyoffice/documentserver/core-fonts/*' \
    'var/www/onlyoffice/documentserver/dictionaries/*/hyph_*.dic' \
    'var/www/onlyoffice/documentserver/web-apps/vendor/xregexp/*' \
    'usr/share/fonts/*' \
    'etc/onlyoffice/documentserver/*' 2>/dev/null || true
done < "$LAYERS/list.txt"

DS="$ROOTFS/var/www/onlyoffice/documentserver"
for path in \
  "$DS/server/FileConverter/bin/x2t" \
  "$DS/server/FileConverter/bin/DoctRenderer.config" \
  "$DS/server/tools/allfontsgen" \
  "$DS/sdkjs" \
  "$DS/core-fonts" \
  "$DS/web-apps/vendor/xregexp/xregexp-all-min.js" \
  "$DS/dictionaries"; do
  [ -e "$path" ] || { echo "missing $path after extraction" >&2; exit 1; }
done

"$ROOT/scripts/generate-fonts.sh" "$DS"

echo DONE
du -sh "$ROOTFS"
