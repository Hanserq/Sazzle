# Changelog

## v1.0.3

### What's New in Sazzle v1.0.3

- **Verified 1-Click Terminal & PowerShell Installs:** Added live file sizes, `SHA-256` copy pills, and one-line verified install commands (`Invoke-WebRequest` + `Get-FileHash` on Windows; `curl` + `shasum`/`sha256sum` on macOS and Linux) on the [download site](https://hanserq.github.io/Sazzle/) so users can verify hashes automatically and skip Edge's *"isn't commonly downloaded"* quarantine.
- **Sigstore GitHub Build Provenance:** Automated SLSA provenance attestations (`actions/attest-build-provenance@v2`) for every release artifact (`gh attestation verify`).
- **Turnkey Windows Authenticode CI Signing:** Added optional `signtool.exe` signing in [release.yml](.github/workflows/release.yml) (`WINDOWS_CERTIFICATE` + `WINDOWS_CERTIFICATE_PASSWORD` secrets), ready for SignPath.io free OSS signing or commercial OV/EV certificates.

---

## v1.0.2

### What's New in Sazzle v1.0.2

- **In-App Auto-Updater & 1-Click Relaunch:** Added background release checks, live download progress, verified bundle/binary swap (`codesign` / PowerShell PID wait / AppImage swap), automatic relaunch when idle, and manual **Check Now** + **Relaunch** buttons in both **Settings → Updates & About** and the Menu Bar / System Tray.
- **Redesigned Settings & Ring Workshop UI:** Tactile toggle switches, 7 visual glass theme previews (`Rose Gold`, `Crimson Gold`, `Midnight`, `Ocean`, `Royal Violet`, `Warm Sunset`, `Emerald Mint`), and numbered clockwise radial slice editing in Ring Workshop.
- **Revamped Project Website & Documentation:** Interactive browser orb demo (`docs/index.html`) with live room/compression previews, built-in studio walkthroughs, Light/Dark themes, and comprehensive `README.md`.

---

## v1.0.1

### What's New in Sazzle v1.0.1

- **Craft PDF Studio (macOS + Windows + Linux):** 7-mode ribbon (`All tools`, `Read`, `Edit`, `Annotate`, `Organize`, `Protect`, `E-Sign`), persistent multi-PDF tabs (`+ Open` never discards existing tabs), cursor-anchored trackpad pinch zoom, Fullscreen support, permanent page redactions, Bates numbering, watermarks, metadata stripping, and Signature Vault.
- **Lightroom & Snapseed Photo Studio:** 64-bin RGB Histogram + clipping alerts, Auto Tone, Copy/Paste Edits, Split Compare divider, draggable 5-node Tone Curve, 8-band HSL Mixer, Split Toning, Ambiance, Clarity, Dehaze, Selective U-Points, Spot Healing Brush, and 15+ Looks.
- **Multi-Format Compression Upgrade:** Alpha-safe transparent PNG quantization + `oxipng`, animated GIF compression, PDF stream compaction, Office/ZIP embedded image recompression (`DEFLATE-9`), and multi-category byte estimates.
