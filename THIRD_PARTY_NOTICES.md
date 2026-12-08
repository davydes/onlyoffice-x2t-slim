# Third-party notices

`onlyoffice-x2t-slim` is licensed under AGPL-3.0 (see `LICENSE`). It builds on,
bundles and ships third-party software that is **not** covered by that license.
This file lists those components, their licenses and where to get their
source. It does not replace the license texts shipped with each component.

The container image keeps the original license files where upstream ships them,
for example `core-fonts/<family>/LICENSE.txt`. Debian/Ubuntu packages keep their
copyright files under `/usr/share/doc/<package>/copyright`.

## Components in the runtime image

| Component | Shipped as | License | Source |
|---|---|---|---|
| ONLYOFFICE core (`x2t`, `doctrenderer`, `libkernel`, `libgraphics`, converters) | `server/FileConverter/bin/` | AGPL-3.0 | <https://github.com/ONLYOFFICE/core> |
| ONLYOFFICE sdkjs | `sdkjs/` | AGPL-3.0 | <https://github.com/ONLYOFFICE/sdkjs> |
| ONLYOFFICE core-fonts | `core-fonts/` | per font family, see below | <https://github.com/ONLYOFFICE/core-fonts> |
| Hyphenation patterns (`hyph_*.dic`) | `dictionaries/` | per file, see below | LibreOffice dictionaries |
| XRegExp | `web-apps/vendor/xregexp/xregexp-all-min.js` | MIT | <https://github.com/slevithan/xregexp> |
| Go standard library | inside `convert-server` | BSD-3-Clause | <https://go.dev/>

Upstream Document Server binaries are taken unmodified from the pinned
`onlyoffice/documentserver` image digest recorded in `Dockerfile.runtime` and
`scripts/fetch-ds-assets.sh`.

## ONLYOFFICE components (AGPL-3.0)

`x2t`, `doctrenderer` and the shared libraries under
`server/FileConverter/bin/` are built from `ONLYOFFICE/core`; `sdkjs` is the
JavaScript engine that renders documents. Both are AGPL-3.0.

The upstream `LICENSE` for `ONLYOFFICE/core` also contains additional terms
allowed by AGPL-3.0 section 7: no trademark grant, and CC BY-SA 4.0 for
non-code content such as icons and documentation. Those terms apply to the
upstream material, not to this project's own code.

The corresponding source for the shipped binaries is the upstream repositories
above. This repository pins the exact revisions it builds from:

```bash
git submodule status          # vendor/core, vendor/build_tools
git -C vendor/core rev-parse HEAD
```

If you modify ONLYOFFICE code and distribute the result, AGPL-3.0 requires you
to publish the modified Corresponding Source. Running the service for users
over a network (AGPL-3.0 section 13) triggers the same offer for modified
versions.

## Fonts

`core-fonts` bundles fonts from many projects. License families present in the
image:

| License | Families |
|---|---|
| SIL Open Font License 1.1 | `abyssinica`, `asana`, `caladea`, `crosextra`, `liberation`, `lohit-*`, `nanum`, `noto`, `padauk` |
| SIL Open Font License 1.0 | `openoffice` |
| Apache License 2.0 | `droid`, `opensans` |
| Ubuntu Font Licence 1.0 | `ubuntu-font-family` |
| Arphic Public License | `arphic-ukai` |
| IPA Font License 1.0 | `takao-gothic` |
| GPL-3.0-or-later with font exception | `freefont`, `samyak` |
| GPL-2.0-with-font-exception | `wqy-zenhei`, `fonts-beng-extra` |
| GPL-2.0-or-later | `fonts-telu-extra` |
| GPL-2.0 | `kacst`, `kacst-one` |
| GPL-1.0-or-later | `tibetan-machine` |
| LGPL-2.1-or-later | `ttf-khmeros-core` |
| Bitstream Vera / public domain | `dejavu` |
| Free license of George Douros | `ancient-scripts`, `fonts-gujr-extra` |

Each family directory contains its own `LICENSE.txt`; where a family ships no
license file, the upstream Debian package terms apply (the fonts originate from
Debian/Ubuntu font packages).

Fonts you mount at `/data/custom-fonts` are **not** part of this project. You
are responsible for their licensing.

## Hyphenation dictionaries

The image keeps only `dictionaries/<locale>/hyph_<locale>.dic`, used for
automatic hyphenation in PDF output. They derive from the LibreOffice
hyphenation dictionaries and each file carries its own copyright and license
header (commonly LGPL, MPL or permissive terms). Read the header at the top of
the `.dic` file for the exact terms.

Spell-checking dictionaries (`.aff` / `.dic`) are not shipped.

## Base operating system

The runtime stage starts from `ubuntu:24.04` and installs:

| Package | License |
|---|---|
| `libstdc++6`, `libgcc-s1` | GPL-3.0-or-later WITH GCC-exception-3.1 |
| `libxml2` | MIT |
| `libssl3t64` | Apache-2.0 |
| `libcurl4t64` | curl |
| `libicu74` | Unicode-3.0 |
| `libfontconfig1` | MIT-style (HPND) |
| `libfreetype6` | FreeType License or GPL-2.0-or-later |
| `ca-certificates` | MPL-2.0 |
| other Ubuntu base packages | mixed GPL/LGPL/BSD; see `/usr/share/doc/*/copyright` |

The build stage additionally uses `golang:1.22-bookworm`; it is not part of the
final image.

## Trademarks

ONLYOFFICE and ONLYOFFICE Docs are trademarks of Ascensio System SIA. This
project is not affiliated with or endorsed by Ascensio System SIA, and no
trademark rights are granted. Do not use the ONLYOFFICE name or logos to imply
endorsement of a modified build.
