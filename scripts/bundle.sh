#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release
products=$(swift build -c release --show-bin-path)
app=build/T3Pet.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$products/T3Pet" "$app/Contents/MacOS/T3Pet"
ditto "$products/T3Pet_T3Pet.bundle" "$app/Contents/Resources/T3Pet_T3Pet.bundle"
icons=$(mktemp -d)
trap 'rm -rf "$icons"' EXIT
mkdir "$icons/Byte.iconset"
swift - Sources/T3Pet/Resources/Pets/byte/idle.png "$icons/Byte.iconset" <<'SWIFT'
import Foundation
import ImageIO
import UniformTypeIdentifiers

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let source = CGImageSourceCreateWithURL(input as CFURL, nil)!
let strip = CGImageSourceCreateImageAtIndex(source, 0, nil)!
let sprite = strip.cropping(to: CGRect(x: 0, y: 0, width: strip.height, height: strip.height))!
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = points * scale
        let canvas = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.interpolationQuality = .none
        canvas.draw(sprite, in: CGRect(x: 0, y: 0, width: size, height: size))
        let suffix = scale == 2 ? "@2x" : ""
        let file = output.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, canvas.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
    }
}
SWIFT
iconutil -c icns "$icons/Byte.iconset" -o "$app/Contents/Resources/Byte.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDisplayName</key><string>T3 Pet</string>
    <key>CFBundleName</key><string>T3 Pet</string>
    <key>CFBundleExecutable</key><string>T3Pet</string>
    <key>CFBundleIdentifier</key><string>dev.t3pet.T3Pet</string>
    <key>CFBundleIconFile</key><string>Byte</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSHumanReadableCopyright</key><string>T3 Pet contributors</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
codesign --verify "$app"
printf '%s\n' "$PWD/$app"
