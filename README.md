# onlyoffice-x2t-slim

An ONLYOFFICE-based HTTP service that converts office documents to PDF with
Document Server fidelity, packaged in a ~500 MB image instead of a multi-GB
Document Server deployment.

- `POST /convert` and Feign-compatible `POST /cool/convert-to/pdf`
- PDFs come from the real ONLYOFFICE pipeline (`x2t` + `doctrenderer` +
  `sdkjs` + V8), not from a reimplementation
- pixel-identical output against the official `x2t` on the test fixtures
- custom fonts by mounting a directory; the font index is rebuilt on start
- no Document Server services, database or Node.js runtime

## Quick start

```bash
docker run --rm -p 8080:8080 ghcr.io/<owner>/<repo>:latest
curl -F "data=@testdata/sample.docx" \
  http://localhost:8080/cool/convert-to/pdf -o sample.pdf
```

Or locally with `docker compose up --build`.

### Requirements

- `linux/amd64`: the pinned Document Server image is amd64-only
- ~1 GB RAM for simple DOCX/XLSX, ~2 GB for complex spreadsheets and slides
- building `x2t` from source needs ~100 GB disk and hours, not needed for the image

## HTTP API

Both endpoints accept `multipart/form-data` and return `application/pdf`.

| Endpoint | File part |
|---|---|
| `POST /convert` | `file` |
| `POST /cool/convert-to/pdf` | `data`, falling back to `file` |

```bash
curl -F "file=@testdata/sample.docx" http://localhost:8080/convert -o out.pdf
curl -F "data=@testdata/sample.docx" \
  http://localhost:8080/cool/convert-to/pdf -o out.pdf
```

`GET /health` returns `200`.

| Limit | Value |
|---|---|
| request body | 100 MiB |
| conversion time | 5 minutes |
| concurrent conversions | 2, further requests wait |

| Status | Meaning |
|---|---|
| 400 | missing file part or body over the limit |
| 405 | method other than `POST` |
| 500 | `x2t` failed, its stderr is in the response |
| 503 | client disconnected while waiting for a slot |

The input format comes from the file extension; no extension means `.docx`.

## Custom fonts

Mount `.ttf`/`.otf`/`.ttc` files at `/data/custom-fonts`. On start the
entrypoint copies them into `core-fonts/custom` (following subdirectories and
symlinks), regenerates `AllFonts.js` and `font_selection.bin` (~8 s), then
starts the server. An empty or missing directory regenerates the baked set.
The family name inside the font file is what has to match the document.

```yaml
services:
  onlyoffice-x2t:
    build:
      context: .
      dockerfile: Dockerfile.runtime
    ports:
      - "8080:8080"
    volumes:
      - ./custom-fonts:/data/custom-fonts:ro
```

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `ADDR` | `:8080` | listen address |
| `DS_ROOT` | `/var/www/onlyoffice/documentserver` | asset root |
| `CUSTOM_FONTS_DIR` | `/data/custom-fonts` | mounted fonts |
| `CONVERT_SERVER` | `/usr/local/bin/convert-server` | binary started by the entrypoint |
| `X2T_MEMORY_LIMIT` | `4GiB` (inside `x2t`) | address-space cap per conversion |
| `VERSION` | `dev` | service version shown in the startup log |
| `DS_VERSION` | set by the image | Document Server version, logged at startup |

Keep the container limit above `2 × X2T_MEMORY_LIMIT + ~256 MiB` when lowering
the `x2t` cap.

## Logs

The server writes structured text logs to stdout (`log/slog`, INFO and above):

```text
level=INFO msg=startup version=0.1.0 ds_version=10.0.0 go=go1.22.12 pid=7 addr=:8080 slots=2 max_upload_mb=100 render_timeout_s=300
level=INFO msg=request id=2244f412e9d660d7 path=/cool/convert-to/pdf remote=172.17.0.1:41234 queued_ms=0
level=INFO msg=upload id=2244f412e9d660d7 path=/cool/convert-to/pdf file=sample.docx ext=.docx bytes=998
level=INFO msg=response id=2244f412e9d660d7 path=/cool/convert-to/pdf status=200 pdf_bytes=30612 render_ms=645 total_ms=646 x2t_rss_mb=127
level=INFO msg=shutdown signal=terminated in_flight=0 uptime_s=2
level=INFO msg=stopped uptime_s=2
```

Every request gets an `id`, returned in the `X-Request-ID` response header and
attached to all of its log lines. A client-supplied `X-Request-ID` up to 64
characters is reused, so traces can start upstream.

`startup` prints the service and Document Server versions, Go version, pid,
listen address, `DS_ROOT`, `x2t` path, concurrency slots, upload limit, render
timeout, `X2T_MEMORY_LIMIT` and the custom fonts directory (the last two show
`unset` when not supplied). Each request logs the queue wait, uploaded name/size
and extension, then the status, PDF size, render time, total time including the
queue and the peak RSS of the `x2t` child process. Failures return and log the
first 2 KiB of `x2t` stderr. `shutdown` lets in-flight conversions finish for up
to 30 seconds before the process exits.

## How it works

`x2t` alone cannot produce a PDF. `X2tConverter/src/lib/pdf_image.h` calls
`NSDoctRenderer::CDoctrenderer::Execute()` to render `pdf.bin`, then converts it
with `CPdfFile::OnlineWordToPdfFromBinary()`. The renderer loads `sdkjs`,
`AllFonts.js` and `font_selection.bin`; `DoctRenderer.config` must sit next to
`x2t` because its paths resolve against the process directory.

The Go wrapper writes the upload to disk, runs `x2t` with a small task XML and
streams the PDF back. At most 32 MiB of multipart data stays in memory.

## Fidelity

Compared against the official `x2t` from `onlyoffice/documentserver` 10.0.0.169
with the same `sdkjs` and fonts:

| Input | Pages | Text | Pixels |
|---|---|---|---|
| `testdata/sample.docx` | 1 | identical | identical |
| `testdata/NumberFormat.xlsx` | 3 | identical | identical |

Only the PDF `Creator`/`Producer` metadata differs. Fixture origins are in
`testdata/README.md`.

## Repository layout

- `server/` — Go HTTP wrapper.
- `scripts/` — build, asset fetch, conversion harness and container entrypoint.
- `patches/` — build fixes applied to `vendor/build_tools` during the build.
- `vendor/core`, `vendor/build_tools` — ONLYOFFICE submodules.
- `testdata/` — DOCX/XLSX fixtures.
- `vendor/ds-image/root` — assets fetched from the official image (ignored).

```bash
git clone --recurse-submodules <repo-url>
```

The runtime image does not use the submodules: it copies `server/` and
`scripts/docker-entrypoint.sh` and takes the binaries from the pinned Document
Server image.

## Build the image

```bash
docker build -f Dockerfile.runtime -t onlyoffice-x2t .
docker run --rm -p 8080:8080 onlyoffice-x2t
```

The base is Document Server 10.0.0 (`x2t` 10.0.0.169), pinned by digest:

```dockerfile
ARG DS_VERSION=10.0.0
ARG DS_IMAGE=onlyoffice/documentserver@sha256:bff1a9fd...
```

`scripts/fetch-ds-assets.sh` reads the same `ARG DS_IMAGE`, so the digest lives
in one place. When bumping, resolve the amd64 manifest digest:

```bash
docker buildx imagetools inspect onlyoffice/documentserver:10.0.0 \
  --format '{{json .Manifest.Manifests}}' \
  | jq -r '.[] | select(.platform.os=="linux" and .platform.architecture=="amd64") | .digest'
```

The image size comes from these parts; about 250 MB compressed:

| Part | Size |
|---|---|
| `server/FileConverter/bin` | 172 MB |
| `core-fonts` | 158 MB |
| `sdkjs` (trimmed) | 79 MB |
| `dictionaries` (only `hyph_*.dic`) | 5.5 MB |
| Ubuntu 24.04 base + libs | ~110 MB |
| Go wrapper | 8 MB |

`sdkjs` loses `pdf`, `visio`, `*_ie.js`, `sdk-all.bin`, `common/spell` and
`common/Images`. Web fonts and spell-check dictionaries are editor-only and are
not shipped.

## CI

`.github/workflows/image.yml` builds `Dockerfile.runtime` on `linux/amd64` and
pushes `ghcr.io/<owner>/<repo>` on pushes to `main`, `master` and `v*` tags.
Pull requests only build. `x2t` is not compiled there; a hosted runner is too
small for that.

## Building `x2t` from source (optional)

Only needed to change ONLYOFFICE code.

```bash
git submodule update --init --recursive
scripts/build-rootless.sh all
```

The script downloads `7zz`, Qt 5.9.9 and the Ubuntu 16 sysroot, runs
`configure.py`, and applies `patches/build_tools.patch` for the duration of the
build. The patch forces `use_gold=false` for V8 (`ld.gold` cannot parse the
rewritten sysroot linker scripts) and puts the host library path first for HEIF
so `cmake` does not pick the sysroot `libstdc++`.

Artifacts land in `vendor/core/build/bin/linux_64/` and
`vendor/core/build/lib/linux_64/`. The resulting `x2t` reports `2.5.565.0`: that
is the fallback from `Common/version.txt`, not an older release. Official builds
stamp `PRODUCT_VERSION`/`BUILD_NUMBER` into `INTVER`, so the same source shows
`10.0.0.169`.

```bash
scripts/run-convert.sh testdata/sample.docx testdata/sample.pdf
```

## Troubleshooting

**`x2t` fails with a config error.** `DS_ROOT` must contain
`server/FileConverter/bin/DoctRenderer.config`, `sdkjs` and `core-fonts`.

**Custom fonts are missing.** Check that the mount is readable and holds
`.ttf`/`.otf`/`.ttc` files; allow ~8 s of extra startup.

**First conversion is slow.** Without `sdk-all.bin` the first run compiles the
sdkjs bundle in V8 (~1.2 s instead of ~0.7 s) and writes `sdk-all.cache`.

**OOM kills.** `x2t` needs ~150–210 MB per typical document with a 4 GiB
address-space cap; give the container 1–2 GB with two slots.

## License

This project is licensed under AGPL-3.0; see `LICENSE`. The image bundles
AGPL-3.0 ONLYOFFICE components and other third-party software, listed in
`THIRD_PARTY_NOTICES.md`.

ONLYOFFICE is a trademark of Ascensio System SIA. This project is not
affiliated with or endorsed by Ascensio System SIA.
