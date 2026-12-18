# PDF Studio for macOS

## Craft Workspace & Navigation

PDF Studio runs as a full-featured application inside Sazzle with multi-document tabs, Dark and Light Craft themes, resizable chrome, an underlined mode ribbon (`All tools`, `Read`, `Edit`, `Annotate`, `Organize`, `Protect`, `E-Sign`), a collapsible left **All tools** drawer, a floating bottom canvas dock (`Hand`, `Select`, `Move`, `Region`, `Text`, `Highlight`, `Redact`, `Stamp`, `Ink`, `Field`), a contextual action bar, a far-right icon rail (`Comments`, `Bookmarks`, `Thumbnails`, `Form Fields`, `Info`), and a `⌘K` Quick Actions command palette.

| Goal | How to do it |
| --- | --- |
| Edit text & cells | In `Select`, click text or ruled table cells to edit inline. Use `⌘B`/`⌘I` for emphasis and `⌘−`/`⌘+` for size. Apply with `⌘Return` or clicking outside; `Escape` cancels. Complex encodings fall back cleanly to visual mask replacement. |
| Move & layout | Drag paragraphs/annotations with `Move`, `Option`-drag one text line, or drag a rectangle with `Region` to reposition artwork. Use `Hand` to pan. |
| Read comfortably | Switch to `Read` mode for Continuous, Single Page, or Two-Up layouts and Paper, Sepia, or Night reading tones. |
| Annotate & review | Drag with `Highlight`, `Underline`, `Strike`, `Line`, `Arrow`, or `Note`, or place business stamps (`APPROVED`, `CONFIDENTIAL`, `DRAFT`, `FINAL`, `PAID`, `REVIEWED`, `VOID`). Open `Comments` on the right rail to filter by review status (`Accepted`, `Rejected`, `Resolved`), reply, recolor, or delete. |
| Redact permanently | Drag rectangles or select text with `Redact` (`Redaction` marks), then click **Apply Redactions**. Redacted text and pixels are permanently removed from the content stream / image buffer so redacted words cannot be found or copied. |
| Crop, Bates & organize | In `Organize` (or the contextual grid view), crop pages (`Crop`), reset crop, multi-select to duplicate/rotate/delete/extract pages, or add Headers, Footers, and Bates stamps (`SAZ-0001`). |
| Sign & fill forms | Click **Highlight Fields** in the form banner when interactive widgets are present. Open `E-Sign` or `Form Fields` to draw or import signatures saved persistently to Sazzle's Signature Vault. |
| Protect, metadata & export | Set user/owner passwords and print/copy/edit permissions (`Protect`), edit PDF title/author/subject/keywords (`Metadata`), add outline entries (`Bookmarks`), export pages as PNG/JPEG/Text, or flatten annotations and compact output via `⌘S`. |
| Navigate & zoom | Pinch in/out on trackpad (cursor-anchored), type a page number, or pick Page Fit / Width Fit / percentage zoom. Use the green traffic-light button, double-click the tab bar, or press `⌃⌘F` for Fullscreen; `+ Open`, dropping PDFs, or opening additional PDFs from Sazzle appends tabs without discarding open documents. |
| Find & shortcuts | Press `⌘F` for search (`⌘G`/`⇧⌘G` next/previous, `Aa` case sensitivity), `⌘K` for commands, `⌃⌘F` for Fullscreen, and `⌘P` to print. |

## Verification & Limits

Run sequentially:

```bash
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build && swift run SazzleVerify && ./scripts/build-app.sh
```

`SazzleVerify` tests inline paragraph reflow, continuation pages, ruled tables, Vision OCR, fillable forms, save-original conflict checks, permanent redaction, AES/PDF password encryption and access permissions, annotation flattening, stamps, review statuses, cropping, metadata, Bates numbering, bookmarks, and signature vault persistence. Complex encodings, rotated fonts, and editing digitally signed PDFs still have CoreGraphics/PDFKit limits documented in `STATE.md`.
