# Local OCR for scanned PDFs

cronos uses **gImageReader GTK with the local Tesseract engine** for on-demand OCR. This is a graphical, offline workflow; it does not upload documents to an external service and does not use OCRmyPDF or the AUR.

## Create a searchable copy

1. Keep the scanned PDF open in Papers, then open the same source PDF in **gImageReader** from the application launcher and its Open dialog.
2. In gImageReader, select the pages to recognize and choose the **hOCR, PDF** recognition mode.
3. Select the OCR language. Choose `por` for Portuguese, `eng` for English, or `por+eng` for a document that genuinely mixes both. The corresponding Tesseract language data is installed locally.
4. Run recognition and review the text in the output pane.
5. Open the output pane's PDF export menu and select **PDF with invisible text overlay**. This mode keeps the original page image as the visible background and places selectable/searchable OCR text invisibly over it.
6. Save the result under a **new filename**, such as `document-searchable.pdf`. Never choose the source PDF as the output destination and never overwrite it.
7. Open the new copy in Papers. Test Find and text selection/copy on one or more scanned pages. Keep the original PDF unchanged.

The invisible-overlay mode is important: the ordinary reconstructed-PDF mode may rebuild the page appearance, while the overlay mode is specifically intended to keep the source image visually unchanged.

## Packages and boundaries

The required packages are `gimagereader-gtk`, `tesseract`, `tesseract-data-por`, and `tesseract-data-eng`, all declared from Arch Extra in `manifests/ocr.tsv`. No OCRmyPDF, AUR helper, third-party repository, cloud OCR service, or automatic file rewrite is used.

OCR is on demand only. Opening a document in Papers does not trigger recognition. Recognition quality depends on scan quality, language selection, page layout, and manual review. A successful package check or documented procedure does **not** prove the graphical workflow has passed: fresh-install acceptance must confirm a separate searchable output PDF, working search/selection in Papers, and byte-for-byte preservation of the source file.

## Upstream references

- [gImageReader manual](https://github.com/manisandro/gImageReader/blob/master/data/manual.html.in) — PDF input, hOCR/PDF recognition, and the invisible-text-overlay export mode.
- [gImageReader package and feature list](https://github.com/manisandro/gImageReader) — Arch Extra provides the GTK and Qt frontends.
- [Tesseract language data on Arch](https://archlinux.org/groups/x86_64/tesseract-data/) — language packs are installed as separate packages.
- [OCRmyPDF installation notes](https://ocrmypdf.readthedocs.io/en/latest/installation.html) — documents that OCRmyPDF is AUR-only on Arch, so cronos excludes it.
