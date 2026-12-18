The native macOS PDF Studio is on main. The separate Tauri desktop implementation is on operating-system.

Select opens positioned text with the original line breaks. The preview shows movement on the current page. Click outside or use Command-Return to apply the edit and insert any continuation pages before the next original page. Undo removes those pages together. Save Copy preserves the source.

Move drags paragraphs and annotations. Option-drag moves one line. Region moves a rectangular piece of page artwork in two drags. Field creates a fillable text widget. Use Select to enter values. Forms offers three offline templates and imports PDF and Word documents. Highlight supports drag selection. OCR runs locally on opening textless pages without widgets.

Limits include font substitution, scanned backgrounds, rotated pages, complex text positioning, and inferred columns. Reflow moves following text and attached annotations, leaving fixed page artwork in place. Region includes the background inside its rectangle. Word conversion can change layout. Manually check gestures, Spaces, minimize and notch placement on hardware.

Verify sequentially with export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build && swift run SazzleVerify && ./scripts/build-app.sh
