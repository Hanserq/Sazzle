Completed: batch wheel, gesture-based photo adjustments, free crop, full-size export dimensions, drag shortcut picker, tile haptics and completion chime.
Next: user checks editor gestures, crop, drag chords, haptics and sound. No desktop automation.
Verify sequentially with export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build && swift run SazzleVerify && ./scripts/build-app.sh
