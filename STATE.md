Completed: PDF Studio uses inline TextKit paragraphs, vector export and on-device OCR for the current page or all scans. Save Copy preserves the source.
Limits: Paragraph grouping and font substitution depend on PDF structure. Reflow stays in the local column. OCR skips existing text and masks scanned ink on white when edited.
Next: user checks cover labels, caret and drag selection at different zoom levels, multiline reflow, OCR and reopened output. No desktop automation. Video deferred.
Verify sequentially with export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build && swift run SazzleVerify && ./scripts/build-app.sh
