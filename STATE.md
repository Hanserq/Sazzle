Completed: smart opening rings, interruptible orb fades, keyboard focus, drag cleanup, display handoff, teal Back tiles and navigation previews.
Verified: Escape, rapid re-entry and nine AppKit placements. Automated Finder drags failed the Finder-to-Finder control test.
Next: check physical Finder drag wake, cancellation and display handoff.
Verify sequentially with export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build && swift run SazzleVerify && ./scripts/build-app.sh
