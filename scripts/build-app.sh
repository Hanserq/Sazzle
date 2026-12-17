#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/Sazzle.app"
BUILD_CACHE="${SWIFTPM_MODULECACHE_OVERRIDE:-/tmp/sazzle-swift-cache}"
TMP_DIR="/tmp/sazzle-tmp"

mkdir -p "$BUILD_CACHE" "$TMP_DIR"
export CLANG_MODULE_CACHE_PATH="$BUILD_CACHE"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_CACHE"
export TMPDIR="$TMP_DIR"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

echo "[1/4] Building arm64 release binaries..."
swift build --disable-sandbox -c release --arch arm64 --product Sazzle --package-path "$ROOT"
swift build --disable-sandbox -c release --arch arm64 --product sazzle-ai --package-path "$ROOT"

BIN_DIR="$(swift build --disable-sandbox -c release --arch arm64 --package-path "$ROOT" --show-bin-path)"

echo "[2/4] Assembling Sazzle.app bundle..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/Sazzle" "$APP/Contents/MacOS/Sazzle"
cp "$BIN_DIR/sazzle-ai" "$APP/Contents/MacOS/sazzle-ai"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/Complete.wav" "$APP/Contents/Resources/Complete.wav"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/THIRD-PARTY-NOTICES.md" "$APP/Contents/Resources/THIRD-PARTY-NOTICES.md"

strip -x "$APP/Contents/MacOS/Sazzle"
strip -x "$APP/Contents/MacOS/sazzle-ai"

echo "[3/4] Generating crisp app & menu bar icons..."
ICON_GEN="$(mktemp -d "$TMP_DIR/icon.XXXXXX")"
cat > "$ICON_GEN/gen_icons.swift" <<'EOF'
import AppKit

func renderBitmap(size: Int, draw: (NSRect) -> Void) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
        NSGraphicsContext.current = ctx
        draw(NSRect(x: 0, y: 0, width: size, height: size))
        ctx.flushGraphics()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func makeAppIconPNG(size: Int) -> Data? {
    renderBitmap(size: size) { rect in
        let pad = CGFloat(size) * 0.08
        let orb = rect.insetBy(dx: pad, dy: pad)
        let path = NSBezierPath(roundedRect: orb, xRadius: orb.width * 0.28, yRadius: orb.height * 0.28)
        let grad = NSGradient(colors: [
            NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.18, alpha: 1.0),
            NSColor(calibratedRed: 0.16, green: 0.21, blue: 0.34, alpha: 1.0),
        ])!
        grad.draw(in: path, angle: -45)

        let ring = orb.insetBy(dx: orb.width * 0.16, dy: orb.height * 0.16)
        let ringPath = NSBezierPath(ovalIn: ring)
        NSColor.white.withAlphaComponent(0.22).setStroke()
        ringPath.lineWidth = CGFloat(size) * 0.075
        ringPath.stroke()

        let core = orb.insetBy(dx: orb.width * 0.31, dy: orb.height * 0.31)
        let corePath = NSBezierPath(ovalIn: core)
        let coreGrad = NSGradient(colors: [
            NSColor(calibratedRed: 0.42, green: 0.78, blue: 1.0, alpha: 0.95),
            NSColor(calibratedRed: 0.56, green: 0.46, blue: 0.98, alpha: 0.95),
        ])!
        coreGrad.draw(in: corePath, angle: -45)
        NSColor.white.withAlphaComponent(0.55).setStroke()
        corePath.lineWidth = max(1.0, CGFloat(size) * 0.018)
        corePath.stroke()
    }
}

func makeTrayIconPNG(size: Int) -> Data? {
    renderBitmap(size: size) { full in
        let rect = full.insetBy(dx: CGFloat(size) * 0.14, dy: CGFloat(size) * 0.14)
        let outer = NSBezierPath(ovalIn: rect)
        NSColor.black.setStroke()
        outer.lineWidth = CGFloat(size) * 0.11
        outer.stroke()

        let inner = rect.insetBy(dx: rect.width * 0.28, dy: rect.height * 0.28)
        NSColor.black.setFill()
        NSBezierPath(ovalIn: inner).fill()
    }
}

let outDir = CommandLine.arguments[1]

func appendBE32(_ data: inout Data, _ val: UInt32) {
    var be = val.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

let icnsChunks: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64),
    ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024)
]
var body = Data()
for (tag, sz) in icnsChunks {
    if let png = makeAppIconPNG(size: sz) {
        body.append(contentsOf: tag.utf8)
        appendBE32(&body, UInt32(8 + png.count))
        body.append(png)
    }
}
var icns = Data("icns".utf8)
appendBE32(&icns, UInt32(8 + body.count))
icns.append(body)
try icns.write(to: URL(fileURLWithPath: "\(outDir)/AppIcon.icns"))

if let trayData = makeTrayIconPNG(size: 36) {
    try trayData.write(to: URL(fileURLWithPath: "\(outDir)/tray-template.png"))
}
EOF

swift -Xcc -fmodules-cache-path="$BUILD_CACHE" "$ICON_GEN/gen_icons.swift" "$ICON_GEN"
cp "$ICON_GEN/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ICON_GEN/tray-template.png" "$APP/Contents/Resources/tray-template.png"
rm -rf "$ICON_GEN"

echo "[4/4] Signing Sazzle.app (ad-hoc, arm64)..."
codesign --force --deep --sign - --entitlements "$ROOT/Resources/Entitlements.plist" "$APP"

echo "Built: $APP"
du -sh "$APP"
file "$APP/Contents/MacOS/Sazzle"
