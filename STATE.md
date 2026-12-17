Completed: PDF inline word and annotation editing, signature image import and live ink. Photo Studio adds pinch routing, zoom buttons, Vision Cutout and export quality. Folder appears for multi-file selections on normal wheels.
Limit: replacing embedded words rasterizes the affected page, rebuilds search text and fits the replacement on white. Save Copy keeps the source intact.
Next: user tests click-to-edit, drag selection, signature placement, trackpad pinch, Cutout and Folder. No desktop automation. Video deferred.
Verify sequentially with export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build && swift run SazzleVerify && ./scripts/build-app.sh
