The native macOS PDF Studio is on main and merged here alongside the cross-platform Rust/Tauri desktop app (`sazzle-desktop/`).

Select opens positioned text with the original line breaks. The preview shows movement on the current page. Click outside or use Command-Return to apply the edit and insert any continuation pages before the next original page. Undo removes those pages together. Save opens a size preview with original and new-file destinations. See [PDF Studio](docs/PDF-Studio.md) for the editing controls and verification checklist.

Move drags paragraphs and annotations. Option-drag moves one line. Region moves a rectangular piece of page artwork in two drags. Field creates a fillable text widget. Use Select to enter values. Forms offers three offline templates and imports PDF and Word documents. Highlight, Underline and Strike support drag selection. Ruled grids support cell editing and empty cell entry. OCR runs locally on opening textless pages without widgets.

Limits include font substitution, scanned backgrounds, rotated pages, complex text positioning, and inferred columns. Reflow moves following text and attached annotations, leaving fixed page artwork in place. Region includes the background inside its rectangle. Word conversion can change layout. Manually check gestures, Spaces, minimize and notch placement on hardware.

Verify sequentially with export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build && swift run SazzleVerify && ./scripts/build-app.sh

PDF Studio includes Craft multi-tab workspace (`PDFTabState` per tab + drop-to-add-tab + Sazzle multi-PDF queue), cursor-anchored trackpad pinch zoom, Fullscreen (`⌃⌘F` / green button / double-click tab bar), permanent redaction, encryption, stamps, crop grid, Bates, bookmarks, and Signature Vault. Photo Studio includes Lightroom/Snapseed tone curves, 8-band HSL 3D LUT, 3-way split toning, live histogram, Auto Tone, split compare divider, Ambiance/Clarity/Texture/Dehaze/Grain, Straighten/Perspective, Selective Control Points, Spot Heal, and custom presets. Compression uses level-9 DEFLATE (`PureZipWriter`), vector-preserving/text-searchable PDF compression, multi-frame palette GIFs, bitrate-targeted `AVAssetReader`/`AVAssetWriter`, and compressed alpha codecs.
