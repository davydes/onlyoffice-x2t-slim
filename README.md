# onlyoffice-x2t-slim

Goal: a minimal ONLYOFFICE-based service that converts office documents to PDF.

## Repository layout

- `server/` — Go HTTP wrapper.
- `scripts/` — build, asset fetch, conversion and container entrypoint.
- `patches/` — patches applied to `vendor/build_tools`; the submodule stays clean.
- `vendor/core` — git submodule with full upstream history (`git log` inside).
- `vendor/build_tools` — git submodule with full upstream history.
- `vendor/ds-image/root` — runtime assets fetched from the official image (ignored).
- `testdata/sample.docx` — test input.

The submodules are pinned to the upstream commits used for this build and keep
the full upstream history (`git log` inside `vendor/core`, for example).
`AllFonts.js` and `font_selection.bin` are generated at build/start time.

```bash
git clone --recurse-submodules <repo-url>
# or, in an existing clone:
git submodule update --init --recursive
```

## Status (2026-12-08)

Built `x2t` from `ONLYOFFICE/core` master on Debian 12 without root.

- `vendor/core/build/bin/linux_64/x2t` — 45 MB, version 2.5.565.0
- `vendor/core/build/lib/linux_64/` — 31 shared libraries
- `allfontsgen` and `allthemesgen` also built

### Build patches

`patches/build_tools.patch` is applied by `scripts/build-rootless.sh`:

- `v8_89.py`: forced `use_gold=false` — `ld.gold` cannot parse the sysroot
  linker scripts that `sysroot/fetch.py` rewrites with `=`
- `heif.py`: put the host `/usr/lib/x86_64-linux-gnu` first in `LD_LIBRARY_PATH`
  so the host `cmake` does not load the old sysroot `libstdc++`

The script also creates `tools/bin/python` -> `/usr/bin/python3` and
`tools/bin/7z` -> `7zz`.

### Runtime assets

Taken from the official `onlyoffice/documentserver` image (Docker Hub registry
API, no Docker needed), extracted into `vendor/ds-image/root`:

- `server/FileConverter/bin` (x2t, doctrenderer, libs, `DoctRenderer.config`)
- `sdkjs`
- `core-fonts`
- `dictionaries`
- `web-apps/vendor/xregexp`
- `/usr/share/fonts`

`AllFonts.js` and `font_selection.bin` are generated with `allfontsgen`
(the files in the extracted image are read-only, so `chmod -R u+w` is required).

## Test results

`x2t` from this build, with the official sdkjs/fonts assets, compared against
the official `x2t` from `onlyoffice/documentserver:latest` (10.0.0.169):

| Input | Pages | Text | Pixels |
|---|---|---|---|
| `testdata/sample.docx` | 1 | identical | identical |
| `NumberFormat.xlsx` | 3 | identical | identical |

Only PDF metadata differs: `Creator/Producer` is `ONLYOFFICE/2.5.565.0`
for this build and `ONLYOFFICE/10.0.0.169` for the official one.

Run a local conversion:

```bash
scripts/run-convert.sh testdata/sample.docx testdata/sample.pdf
```

## Custom fonts

Mount a host directory with `.ttf` / `.otf` / `.ttc` files at
`/data/custom-fonts`. On start the entrypoint copies them into
`core-fonts/custom`, regenerates `AllFonts.js` and `font_selection.bin`, and
then starts the server. If the directory is missing or empty, the baked font
set is used and no regeneration happens.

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

## Build the image

```bash
docker build -f Dockerfile.runtime -t onlyoffice-x2t .
docker run --rm -p 8080:8080 \
  -v "$PWD/custom-fonts:/data/custom-fonts:ro" \
  onlyoffice-x2t
```

`.dockerignore` excludes `vendor/`, so the build context stays small.

## Runtime size estimate

| Part | Size |
|---|---|
| `server/FileConverter/bin` | 172 MB |
| `sdkjs` (trimmed) | 79 MB |
| `core-fonts` | 158 MB |
| `dictionaries` (only `hyph_*.dic`) | 5.5 MB |
| `web-apps/vendor/xregexp` | 124 KB |
| Ubuntu 24.04 base + libs | ~110 MB |
| Go wrapper | 8 MB |

About 500–550 MB on disk (rootfs + base), ~250 MB compressed, versus several
GB for the full Document Server. `fonts/` (web fonts, 153 MB) is not needed for
server-side PDF. Spellcheck dictionaries (`*.aff` / `*.dic`, 211 MB) are
editor-only; the PDF layout uses only hyphenation patterns
(`<locale>/hyph_<locale>.dic`).

`Dockerfile.runtime` also drops from `sdkjs`: `pdf` (45 MB), `visio` (13 MB),
`*_ie.js` (28 MB), `sdk-all.bin` (28 MB), `common/spell` (1.5 MB) and
`common/Images` (7 MB). DOCX/XLSX output stays pixel-identical after these cuts.

## Further cuts (optional, corpus-dependent)

- `cmap.bin` (9 MB) + `icudtl_extra.dat` (1.7 MB) — needed for CJK PDFs;
  safe to drop only for Latin/Cyrillic documents.
- `sdkjs/common/SmartArts` (9 MB) — drop only if no SmartArt.
- CJK fonts (`nanum`, `takao-gothic`, `arphic-ukai`, `wqy-zenhei`, `droid`)
  ~83 MB; `noto` 32 MB — drop only if those scripts are not needed.
- `sdkjs/slide/themes` (16 MB) — drop only if PPTX is not needed.
- Base image: ~20–50 MB can be saved by running the self-built binaries on a
  slim Debian/distroless base instead of Ubuntu 24.04.

With the CJK fonts and slide themes removed, the payload is ~280 MB, the
rootfs ~390 MB, and the compressed image ~180 MB.

## Key finding

`x2t` alone is not enough for PDF in modern ONLYOFFICE Docs.

- `X2tConverter/src/lib/pdf_image.h` — `doct_bin2pdf()` calls
  `NSDoctRenderer::CDoctrenderer::Execute()` to produce `pdf.bin`, then
  `CPdfFile::OnlineWordToPdfFromBinary()`.
- `DesktopEditor/doctrenderer/` — the renderer loads `sdkjs` and `AllFonts.js`.
- `DoctRenderer.config` must sit next to `x2t`; its relative paths resolve
  against the process directory.

## Building

The supported path is `build_tools` on Ubuntu 24.04:

```bash
git clone https://github.com/ONLYOFFICE/build_tools.git
cd build_tools/tools/linux
python3 ./automate.py builder
```

This project uses `scripts/build-rootless.sh` with prebuilt Qt 5.9.9 and the
Ubuntu 16 sysroot downloaded from `ONLYOFFICE-data/build_tools_data`.

## License

ONLYOFFICE core, server, sdkjs, core-fonts and build_tools are AGPL-3.0.
See `vendor/core/LICENSE` and the upstream repositories.
