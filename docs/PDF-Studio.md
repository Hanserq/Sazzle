# PDF Studio for macOS

## Editing and review

| Goal | How to do it |
| --- | --- |
| Edit text | In Select, click existing text. Use ⌘B or ⌘I for emphasis, ⌘− or ⌘+ for size. With no selected characters these commands affect the block. Apply with ⌘Return or a click outside. Escape cancels. |
| Edit a table | Click inside a ruled cell. Existing text opens in place. Click an empty cell and type to create a fillable field. For grids without detectable borders, drag with Field. |
| Annotate | Choose Highlight, Underline or Strike in the top bar and drag across text. The tool stays active. Click it again or choose Select to leave markup mode. Selecting text first also works. |
| Review | Open the speech bubble in the header. Filter by type or note content. Click a row to jump to its page, change its color or delete it. |
| Add artwork | Choose Image, pick a file and drag the destination. The aspect ratio is preserved. Line and Arrow use the current stroke and color. |
| Move | Drag a paragraph or annotation with Move. Option-drag targets one text line. For artwork, use Region to draw a rectangle and drag its contents. |
| Find | ⌘F focuses search. Aa toggles case sensitivity. ⌘G and ⇧⌘G step through matches in either direction. |
| Navigate | Type a page number in the bottom bar and press Return. The zoom menu offers page fit, width fit and fixed percentages. |
| Extract | Pages → Extract pages saves an inclusive range as a separate PDF. The working document retains those pages. |
| Print | Use the printer button or ⌘P. |

## Saving

⌘S opens a size comparison and two destinations. Save to Original checks for outside changes before replacing the file atomically. Save as New File opens a location picker. Choose an unused name to keep both versions. Saving closes the editor.

The default export recompresses compatible Quartz streams without changing the decoded bytes. Independent text replacements can share font subsets. New fonts, OCR and annotations may still increase the final size. Screen optimization is optional and can reduce picture quality. The exported PDF is reopened for validation.

## Design references

The [PDFCraft overview](https://getartcraft.com/apps/pdfcraft) informed the review and page tools. Its [annotation code](https://github.com/storytold/pdfcraft/blob/main/crates/annot/src/create.rs) groups text markup by kind. Its [save implementation](https://github.com/storytold/pdfcraft/blob/main/crates/engine/src/session/save.rs) distinguishes incremental updates from full rewrites and validates output. Sazzle uses its own Swift implementation with PDFKit, Quartz and TextKit, and writes complete PDFs.

## Verification and limits

SazzleVerify covers positioned headings, continuation pages, table edits, repeated neighboring values, markup undo and redo, field persistence, page extraction, in-place saving and conflicts. For a hands-on check, drag across several lines at different zoom levels, reopen both save destinations and inspect the result in Preview.

Cell detection depends on the PDF's drawing instructions. Table borders stay fixed and overflowing cells may need smaller text. Complex encodings, rotated text and unavailable fonts can limit exact editing. Artwork inside a Region includes its background. Screen optimization is intended for reading copies. Editing an already digitally signed file can invalidate its signature.
