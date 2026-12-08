# Test fixtures

Inputs used by the fidelity checks in the top-level `README.md` and by
`scripts/run-convert.sh`.

| File | Origin | Expected PDF |
|---|---|---|
| `sample.docx` | written for this project | 1 page, plain text |
| `NumberFormat.xlsx` | `vendor/core` test corpus (`Test/Applications/AVSOfficeEWSEditorTest/.../NumberFormat.xlsx`) | 3 pages of number-format examples |

Both files are licensed under AGPL-3.0 together with this repository.

## Reproducing the check

```bash
scripts/run-convert.sh testdata/sample.docx /tmp/sample.pdf
scripts/run-convert.sh testdata/NumberFormat.xlsx /tmp/number-format.pdf
```

Render both PDFs to PNG and compare against the output of the official `x2t`
from `onlyoffice/documentserver` (`10.0.0.169`). Text and pixels match; only the
PDF `Creator`/`Producer` metadata differs (`ONLYOFFICE/2.5.565.0` for a
self-built `x2t`).

`NumberFormat.xlsx` carries the document properties of the upstream test file
(`Microsoft Excel`, 2010), not of this project. Keep the upstream copy
unchanged so the comparison stays reproducible.
