# Third-Party Notices

Sazzle is an Apple Silicon (arm64) native macOS rewrite inspired by and compatible with
flipfile (https://github.com/wcksnrdn/flipfile), licensed under the MIT License.

## On-Demand Downloadable Modules (Not Bundled)
To keep Sazzle.app tiny (< 10 MB) and arm64-only, external AI models and optional
CLI engines are downloaded only when requested by the user and can be deleted anytime
from App Settings -> Modules:

- Core ML Upscale / Face / Colorize / DeJPEG Models (Real-ESRGAN, 4xNomos8kSC,
  RestoreFormer++, 4xFaceUpSharpLDAT, FBCNN, DDColor) — hosted by wcksnrdn/flipfile
  releases, SHA-256 verified before use.
- OpenAI Whisper (`ggml-small-q5_1.bin`) & Silero VAD (`ggml-silero-v6.2.0.bin`) via
  whisper.cpp (MIT).
- Optional CLI engines (FFmpeg, 7-Zip `7zz`, Typst, OxiPNG, WebP) — either detected from
  existing system/Homebrew installs or downloaded on demand.
