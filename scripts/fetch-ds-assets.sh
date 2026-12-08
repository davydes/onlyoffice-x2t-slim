#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/vendor/ds-image"
LAYERS="$OUT/layers"
ROOTFS="$OUT/root"
REPO="onlyoffice/documentserver"
DIGEST="sha256:bff1a9fd46f2b79ada776fd0447c3fccf66cbf44c1996ec9316efa8ac4ee3fd5"

mkdir -p "$LAYERS" "$ROOTFS"

token() {
  curl -sS --max-time 30 "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$REPO:pull" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])'
}

TOKEN="$(token)"
curl -sS --max-time 60 -H "Authorization: Bearer $TOKEN" \
  -H "Accept: application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json" \
  "https://registry-1.docker.io/v2/$REPO/manifests/$DIGEST" -o "$OUT/manifest.json"

python3 - "$OUT/manifest.json" "$LAYERS/list.txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
open(sys.argv[2], "w").write("\n".join(l["digest"] for l in d["layers"]) + "\n")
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
done < "$LAYERS/list.txt"

for file in "$LAYERS"/*.tar.gz; do
  echo "extract $(basename "$file")"
  tar -xzf "$file" -C "$ROOTFS" --wildcards \
    'var/www/onlyoffice/documentserver/server/FileConverter/*' \
    'var/www/onlyoffice/documentserver/server/tools/*' \
    'var/www/onlyoffice/documentserver/sdkjs/*' \
    'var/www/onlyoffice/documentserver/core-fonts/*' \
    'usr/share/fonts/*' \
    'etc/onlyoffice/documentserver/*' 2>/dev/null || true
done

echo DONE
du -sh "$ROOTFS"
