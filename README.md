# onlyoffice-x2t-slim

An ONLYOFFICE-based HTTP service that converts office documents to PDF with
Document Server fidelity, packaged in a ~500 MB image instead of a multi-GB
Document Server deployment.

- `POST /convert` and Feign-compatible `POST /cool/convert-to/pdf`
- PDFs are produced by the real ONLYOFFICE pipeline (`x2t` + `doctrenderer` +
  `sdkjs` + V8), not by a reimplementation
- pixel-identical output compared with the official `x2t` on test documents
- custom fonts by mounting a directory; `AllFonts.js` is regenerated on start
- no Document Server services, database or Node.js runtime in the image

## Quick start

```bash
docker run --rm -p 8080:8080 ghcr.io/<owner>/<repo>:latest
```

```bash
curl -F "data=@testdata/sample.docx" \
  http://localhost:8080/cool/convert-to/pdf -o sample.pdf
```

Or with Docker Compose:

```bash
docker compose up --build
```

## Requirements

- `linux/amd64`: the pinned Document Server digest is amd64-only
- Docker 20.10+ or any OCI runtime
- ~1 GB RAM for simple DOCX/XLSX conversions, ~2 GB for complex spreadsheets
  and presentations
- for a local build: ~8 GB free disk and access to Docker Hub
- for building `x2t` from source: ~100 GB disk and several hours (see below)

## HTTP API

Both conversion endpoints accept `multipart/form-data` and return
`application/pdf` with `Content-Disposition: attachment`.

### `POST /convert`

File part: `file`.

```bash
curl -F "file=@testdata/sample.docx" http://localhost:8080/convert -o out.pdf
```

### `POST /cool/convert-to/pdf`

File part: `data`, with a fallback to `file`. This matches the Document Server
conversion path used by Feign clients.

```bash
curl -F "data=@testdata/sample.docx" \
  http://localhost:8080/cool/convert-to/pdf -o out.pdf
```

### `GET /health`

Returns `200 OK` with an empty body. It does not run a test conversion.

### Limits and errors

| Limit | Value |
|---|---|
| request body | 100 MiB |
| conversion time | 5 minutes |
| concurrent conversions | 2, further requests wait for a slot |
| `x2t` output captured | 64 KiB |

| Status | Meaning |
|---|---|
| 400 | missing or unreadable file part, body over the limit |
| 405 | method other than `POST` |
| 500 | `x2t` failed; the response body contains its stderr |
| 503 | client disconnected while waiting for a free slot |

The input format is taken from the uploaded file extension; documents without
an extension are treated as `.docx`.

## Custom fonts

Mount a directory with `.ttf`, `.otf` or `.ttc` files at `/data/custom-fonts`
(read-only is enough). On every start the entrypoint:

1. clears `core-fonts/custom`;
2. copies the mounted fonts there, following subdirectories and symlinks;
3. regenerates `AllFonts.js` and `font_selection.bin` (~8 s);
4. starts the server.

If the directory is missing or contains no fonts, the baked font set is
regenerated without custom fonts. Font names must match the names used in the
documents; the original family name inside the font file is what matters.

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

Keep the container memory limit above `2 × X2T_MEMORY_LIMIT + ~256 MiB` if you
lower the `x2t` cap, so the OOM killer does not hit a conversion.

## How it works

`x2t` alone cannot produce a PDF in modern ONLYOFFICE Docs. For PDF,
`X2tConverter/src/lib/pdf_image.h` calls
`NSDoctRenderer::CDoctrenderer::Execute()` to render `pdf.bin`, which then goes
through `CPdfFile::OnlineWordToPdfFromBinary()`. The renderer loads `sdkjs`,
`AllFonts.js` and `font_selection.bin`; `DoctRenderer.config` must sit next to
`x2t` because its paths are resolved against the process directory.

The Go wrapper only accepts the upload, writes a small task XML and runs `x2t`
as a child process. It streams the file to disk, streams the PDF back, and
keeps at most 32 MiB of multipart data in memory.

## Fidelity

Comparison against the official `x2t` from
`onlyoffice/documentserver` (10.0.0.169), same `sdkjs` and fonts. Both inputs
are in `testdata/`; see `testdata/README.md` for their origin.

| Input | Pages | Text | Pixels |
|---|---|---|---|
| `testdata/sample.docx` | 1 | identical | identical |
| `testdata/NumberFormat.xlsx` | 3 | identical | identical |

Only PDF metadata differs: `Creator`/`Producer` is `ONLYOFFICE/2.5.565.0` for
the self-built `x2t` and `ONLYOFFICE/10.0.0.169` for the official one.

## Repository layout

- `server/` — Go HTTP wrapper.
- `scripts/` — build, asset fetch, conversion harness and container entrypoint.
- `.github/workflows/image.yml` — CI build of the runtime image.
- `patches/` — build fixes applied to `vendor/build_tools` for the build only.
- `vendor/core` — ONLYOFFICE core submodule (full upstream history).
- `vendor/build_tools` — ONLYOFFICE build_tools submodule.
- `vendor/ds-image/root` — runtime assets fetched from the official image (ignored).
- `testdata/` — DOCX/XLSX fixtures for the fidelity checks.

The submodules are pinned to the upstream revisions this project builds from.
`AllFonts.js` and `font_selection.bin` are generated at build and start time.

```bash
git clone --recurse-submodules <repo-url>
# or, in an existing clone:
git submodule update --init --recursive
```

The runtime image does **not** use the submodules: it copies only `server/` and
`scripts/docker-entrypoint.sh` and takes the binaries from the pinned Document
Server image.

## Runtime assets

`scripts/fetch-ds-assets.sh` reads the `onlyoffice/documentserver` layers
through the Docker Hub registry API (no Docker daemon needed), verifies layer
digests, extracts what the converter needs into `vendor/ds-image/root` and then
calls `scripts/generate-fonts.sh`:

- `server/FileConverter/bin` — `x2t`, `doctrenderer`, libraries, `DoctRenderer.config`
- `sdkjs`
- `core-fonts`
- `dictionaries`
- `web-apps/vendor/xregexp`
- `/usr/share/fonts`

## Build the image

```bash
docker build -f Dockerfile.runtime -t onlyoffice-x2t .
docker run --rm -p 8080:8080 onlyoffice-x2t
```

The base image is **ONLYOFFICE Document Server 10.0.0** (`x2t` 10.0.0.169),
pinned by digest:

```dockerfile
ARG DS_VERSION=10.0.0
ARG DS_IMAGE=onlyoffice/documentserver@sha256:bff1a9fd...
```

`scripts/fetch-ds-assets.sh` reads the same `ARG DS_IMAGE` from
`Dockerfile.runtime`, so the digest is defined in one place. To track another
release, resolve the amd64 manifest digest and update `ARG DS_VERSION` and
`ARG DS_IMAGE`:

```bash
docker buildx imagetools inspect onlyoffice/documentserver:10.0.0 \
  --format '{{json .Manifest.Manifests}}' \
  | jq -r '.[] | select(.platform.os=="linux" and .platform.architecture=="amd64") | .digest'
```

The version is also recorded in the image labels
(`org.opencontainers.image.version`, `com.onlyoffice.documentserver.version`).

`.dockerignore` excludes `vendor/`, so the build context stays small and CI
does not need submodules.

### Image contents

| Part | Size |
|---|---|
| `server/FileConverter/bin` | 172 MB |
| `sdkjs` (trimmed) | 79 MB |
| `core-fonts` | 158 MB |
| `dictionaries` (only `hyph_*.dic`) | 5.5 MB |
| `web-apps/vendor/xregexp` | 124 KB |
| Ubuntu 24.04 base + libs | ~110 MB |
| Go wrapper | 8 MB |

About 500–550 MB on disk and ~250 MB compressed.

Removed from `sdkjs`: `pdf` (45 MB), `visio` (13 MB), `*_ie.js` (28 MB),
`sdk-all.bin` (28 MB), `common/spell` (1.5 MB), `common/Images` (7 MB). The web
fonts directory (153 MB) and spell-check dictionaries (211 MB) are editor-only
and are not shipped; PDF layout needs only hyphenation patterns.

Optional cuts, only safe for a known document corpus:

- `cmap.bin` (9 MB) and `icudtl_extra.dat` (1.7 MB) — required for CJK PDFs
- `sdkjs/common/SmartArts` (9 MB) — drop only if documents have no SmartArt
- CJK fonts (`nanum`, `takao-gothic`, `arphic-ukai`, `wqy-zenhei`, `droid`,
  ~83 MB) and `noto` (32 MB)
- `sdkjs/slide/themes` (16 MB) — drop only if PPTX is not needed

Without CJK fonts and slide themes the payload is ~280 MB and the compressed
image ~180 MB.

## CI

`.github/workflows/image.yml` builds `Dockerfile.runtime` on `ubuntu-latest`
(amd64) and pushes to GHCR on `main` and `v*` tags:

- image: `ghcr.io/<owner>/<repo>:latest`, lowercased automatically;
- pull requests build without pushing;
- `jlumbroso/free-disk-space` runs first: the base and final images need ~6–8 GiB;
- only a minimal build cache is exported (`type=gha,mode=min`), because caching
  the 2.4 GiB base stage would exceed the GitHub cache budget;
- no submodules and no secrets are required; authentication uses `GITHUB_TOKEN`.

The GHCR package is private by default. Either make it public in the package
settings or pull with a token that has `read:packages`.

```bash
docker login ghcr.io -u <user> -p <PAT>
```

This workflow does **not** build `x2t` from source; a GitHub-hosted runner is
too small for that. See the next section.

## Building `x2t` from source (optional)

Needed only to change ONLYOFFICE code. The runtime image consumes the pinned
Document Server binaries.

```bash
git submodule update --init --recursive
scripts/build-rootless.sh all
```

The script downloads `7zz`, the prebuilt Qt 5.9.9 and the Ubuntu 16 sysroot from
`ONLYOFFICE-data/build_tools_data`, runs `configure.py`, applies
`patches/build_tools.patch` for the duration of the build and restores the
submodule afterwards. It builds without root on Ubuntu 24.04.

The patch contains two fixes:

- `v8_89.py`: forced `use_gold=false` — `ld.gold` cannot parse the sysroot
  linker scripts that `sysroot/fetch.py` rewrites with `=`;
- `heif.py`: puts the host `/usr/lib/x86_64-linux-gnu` first in
  `LD_LIBRARY_PATH` so the host `cmake` does not load the old sysroot
  `libstdc++`.

Artifacts land in `vendor/core/build/bin/linux_64/` (`x2t` 45 MB) and
`vendor/core/build/lib/linux_64/` (31 shared libraries). A local build produced
`x2t` 2.5.565.0 from `vendor/core` master.

Preserving the official output requires the matching `sdkjs` and fonts. When
`x2t` is self-built, generate the font index with `scripts/generate-fonts.sh` and
run conversions through `scripts/run-convert.sh`:

```bash
scripts/run-convert.sh testdata/sample.docx testdata/sample.pdf
```

## Troubleshooting

**`x2t` fails with a task or config error.** Check that `DS_ROOT` points at a
tree containing `server/FileConverter/bin/DoctRenderer.config`, `sdkjs` and
`core-fonts`. Relative paths in the config resolve against the `x2t` directory.

**Custom fonts are missing from the PDF.** Confirm the mount is readable and
contains `.ttf`/`.otf`/`.ttc` files; the entrypoint logs `allfontsgen` output.
Allow ~8 s of extra startup time. The family name embedded in the font must match
the document.

**First conversion is slow.** With `sdk-all.bin` removed, the first run
compiles ~10 MB of JavaScript in V8 (~1.2 s instead of ~0.7 s) and writes
`sdk-all.cache`. If `sdkjs` is read-only that cache cannot be reused.

**High memory or OOM kills.** Each `x2t` process needs ~150–210 MB for typical
documents and has a 4 GiB address-space cap. With two slots in flight, give the
container 1–2 GB. Lower `X2T_MEMORY_LIMIT` and keep the container limit above
`2 × X2T_MEMORY_LIMIT + ~256 MiB`.

**Requests hang instead of failing.** Conversions are capped at 5 minutes and
the server accepts two at a time; queued requests wait until the client
disconnects.

## License

This project's own code is licensed under AGPL-3.0; see `LICENSE`.

The image bundles AGPL-3.0 ONLYOFFICE components and other third-party
software. See `THIRD_PARTY_NOTICES.md` for the full list and the corresponding
source locations, and `NOTICE` for the short form.

ONLYOFFICE is a trademark of Ascensio System SIA. This project is not
affiliated with or endorsed by Ascensio System SIA.
