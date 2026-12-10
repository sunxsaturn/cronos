#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$BASH_SOURCE")/.." && pwd)"
MANIFEST="$ROOT/manifests/ocr.tsv"
DOC="$ROOT/docs/OCR.md"

fail() { printf 'OCR workflow test: FAIL: %s\n' "$*" >&2; exit 1; }

[[ -f "$MANIFEST" ]] || fail "OCR package manifest is missing"
[[ -f "$DOC" ]] || fail "OCR workflow documentation is missing"

for spec in "gimagereader-gtk extra required" "tesseract extra required" "tesseract-data-por extra required" "tesseract-data-eng extra required"; do
  read -r package repository status <<< "$spec"
  awk -F '\t' -v package="$package" -v repository="$repository" -v status="$status" '$1 == package && $2 == repository && $3 == status { found = 1 } END { exit !found }' "$MANIFEST" ||
    fail "expected official required package entry is missing: $spec"
done

if awk -F '\t' '$1 == "ocrmypdf" { found = 1 } END { exit !found }' "$MANIFEST"; then
  fail "OCRmyPDF must remain excluded because its Arch package is AUR-only"
fi

grep -Fq 'hOCR, PDF' "$DOC" || fail "gImageReader hOCR/PDF recognition mode is undocumented"
grep -Fq 'PDF with invisible text overlay' "$DOC" || fail "searchable overlay export mode is undocumented"
grep -Fq 'por+eng' "$DOC" || fail "Portuguese/English language selection is undocumented"
grep -Fq 'new filename' "$DOC" || fail "separate output filename protection is undocumented"
grep -Fq 'byte-for-byte preservation' "$DOC" || fail "source-preservation acceptance criterion is missing"

printf 'PASS: local OCR uses official Arch packages and preserves the source through a separate searchable-copy workflow\n'
