Plan: file-aware opening rings, then orb placement and motion.
Completed: automatic drag, paste, hotkey and live Finder routing with Workshop and manual navigation preserved.
Next: test orb summon and dismissal near display edges with real Finder drags.
Verify: export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build && swift run SazzleVerify && ./scripts/build-app.sh
