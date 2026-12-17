Completed: file-aware rings, interruptible orb fades, Reduce Motion and inward drag placement.
Next: verify Escape and rapid re-summon during a real Finder drag. Automated UI inspection still showed the orb after Escape.
Verify sequentially with export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build && swift run SazzleVerify && ./scripts/build-app.sh
