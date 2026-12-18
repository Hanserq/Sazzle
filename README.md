# Sazzle

**Sazzle** is a free, offline conversion orb and studio suite for **macOS**, **Windows 10/11/12**, and **Linux** — summon a glass wheel beside any file, inspect exact byte savings before converting, or open full built-in PDF Craft and Lightroom-grade Photo studios locally.

- Website & Auto-Detect Downloads: **[hanserq.github.io/Sazzle](https://hanserq.github.io/Sazzle/)**
- Latest Installers: **[GitHub Releases](https://github.com/Hanserq/Sazzle/releases/latest)**

## What It Does

- **Floating File-Aware Radial Orb:** Drag files from Finder/Explorer or press `⌘⇧K` (`Ctrl+Shift+K` on Windows/Linux) to summon the wheel around your selected items. Radial rooms adapt automatically to photos, PDFs, Office/tabular documents, videos, audio, archives, and fonts (`100+` conversions).
- **Live Compression Mode (Hold `⌥` / `Alt`):** Hold Option/Alt while aiming any photo, PDF, GIF, ZIP/DOCX/PPTX package, audio file, or video to preview predicted **Light**, **Balanced**, **Strong**, and **Extreme** output sizes before firing — including alpha-preserving PNG quantization and embedded image recompression inside Office/ZIP packages.
- **Craft PDF Studio (Built-In):** Drop a PDF (or open multiple PDFs cleanly via `+ Open` without losing open tabs) to enter a multi-tab Craft workspace:
  - 7-mode underlined toolbar (**All tools**, **Read**, **Edit**, **Annotate**, **Organize**, **Protect**, **E-Sign**)
  - Cursor-anchored trackpad pinch-in / pinch-out zoom, Dark & Light Craft themes, and Fullscreen (`⌃⌘F` / `Ctrl+Shift+F`)
  - Permanent page redaction (`Apply Redactions`), Bates headers/footers, diagonal watermarks, metadata stripping, page crop, page reorder/extract grid, comments w/ statuses, and Signature Vault
- **Lightroom & Snapseed Photo Studio (Built-In):** Live 64-bin RGB Histogram with highlight/shadow clipping alerts, `Auto` Tone, Copy/Paste Edits, Split Compare divider, draggable 5-node Tone Curve, 8-band HSL Mixer, Split Toning, Snapseed **Ambiance**, Texture, Clarity, Dehaze, Selective Control Points, Spot Healing Brush, keystone crop, and 15+ Film Looks.
- **Ring Workshop & Profiles:** Switch between **All Rooms** and **1-Click Direct Ring**, reorder `2–10` clockwise radial slices per workspace profile, customize frost/darkness across 7 glass themes, and browse 100+ targets.
- **Offline AI Summary & On-Demand Engines:** Instant local document summaries (`TL;DR`, key takeaways, facts, Q&A) plus optional SHA-256 verified downloads for FFmpeg, 7-Zip, and Whisper/ONNX models (`0 MB` upfront bloat).

## Two Engines, One Experience

| Platform | Engine | Highlights |
| :--- | :--- | :--- |
| **macOS Apple Silicon (`arm64`)** | Native SwiftUI + AppKit + Metal (`~5.5 MB`) | Built on Apple ImageIO, CoreImage, PDFKit, Vision OCR, VideoToolbox & Speech without browser overhead |
| **Windows 10/11/12 (`x64`, `arm64`, `x86`), Linux (`x64`, `arm64`), Intel Mac (`x64`)** | Rust Backend + Tauri v2 Desktop | Same radial orb, Craft PDF Studio, Lightroom/Snapseed Photo Studio, and local batch engines |

## Privacy & Automatic Updates

- **100% local processing:** No accounts, no telemetry, and no cloud uploads. Photos, PDFs, Office files, and extracted text stay on your machine.
- **In-App Auto-Updater & 1-Click Relaunch:** Open **Settings → Updates & About** (or **Check for Updates…** from the menu bar / system tray) to check GitHub Releases manually, turn on weekly automatic checks, or enable automatic verified download, swap, and relaunch when idle.
- **macOS Permissions (optional):**
  - *Accessibility / Automation:* Used only to detect Finder selection and position the orb beside dragged files.
  - *Downloads / Documents / Desktop:* Prompted cleanly by macOS only when saving or opening files outside the sandbox.

## Install

### Option 1: Download Prebuilt Installer

1. Visit **[hanserq.github.io/Sazzle](https://hanserq.github.io/Sazzle/)** (auto-detects your OS & CPU) or pick your package on **[Releases](https://github.com/Hanserq/Sazzle/releases/latest)**:
   - **macOS Apple Silicon (`M1–M4+`):** `Sazzle-macOS-arm64.dmg` or `Sazzle-macOS-arm64.zip`
   - **macOS Intel (`x64`):** `Sazzle-macos-x64.dmg` or `Sazzle-macos-x64.zip`
   - **Windows 10/11/12 (`x64`, `ARM64`, `x86`):** `Sazzle-windows-<arch>-setup.exe`, `.msi`, or `-portable.zip`
   - **Linux (`x64`, `ARM64`):** `Sazzle-linux-<arch>.AppImage`, `.deb`, or `.tar.gz`
2. **First-time launch note:** Because Sazzle is free, independent open-source software without paid signing certificates:
   - On **macOS**, drag **Sazzle.app** to `/Applications`. If Gatekeeper warns on first launch, open **System Settings → Privacy & Security** and click **Open Anyway**.
   - On **Windows**, click **More info → Run anyway** if SmartScreen prompts on a fresh `.exe`.

### Option 2: Build from Source

**macOS Native Swift (`arm64`):**

```bash
git clone https://github.com/Hanserq/Sazzle.git
cd Sazzle
./scripts/build-app.sh
cp -R dist/Sazzle.app /Applications/
open /Applications/Sazzle.app
```

**Cross-Platform Rust + Tauri (`Windows`, `Linux`, `macOS`):**

```bash
git clone https://github.com/Hanserq/Sazzle.git
cd Sazzle/sazzle-desktop
npm install
npm run tauri build
```

## Verify Checksums

Every release ships with `SHA256SUMS.txt` generated during GitHub Actions packaging. Check full release notes in [CHANGELOG.md](CHANGELOG.md).

## License

[MIT](LICENSE) · Third-party notices and inspirations (`wcksnrdn/flipfile`, `pdf-lib`, `pdfjs-dist`) in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
