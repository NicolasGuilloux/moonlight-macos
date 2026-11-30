#!/bin/sh
# Builds and runs the unit tests of the Sunlight client (Limelight/macOS/Sunlight), which only need Foundation:
# the app target has no test target, so the tests are compiled into an XCTest bundle with swiftc. The app build
# checks the macOS 12 availability; the tests target macOS 14 like the XCTest Swift support library.
#
#   Tests/run-sunlight-tests.sh [build directory]
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:-"${TMPDIR:-/tmp}/moonshine-sunlight-tests"}
PLATFORM=$(xcrun --show-sdk-platform-path)
BUNDLE="$OUT/SunlightTests.xctest"

rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS"
cat > "$BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SunlightTests</string>
<key>CFBundleIdentifier</key><string>com.moonshine.SunlightTests</string>
<key>CFBundlePackageType</key><string>BNDL</string>
</dict></plist>
PLIST

xcrun swiftc -swift-version 5 -emit-library -Xlinker -bundle -module-name SunlightTests \
    -target "$(uname -m)-apple-macos14.0" \
    -F "$PLATFORM/Developer/Library/Frameworks" -I "$PLATFORM/Developer/usr/lib" -L "$PLATFORM/Developer/usr/lib" \
    -Xlinker -rpath -Xlinker "$PLATFORM/Developer/Library/Frameworks" -Xlinker -rpath -Xlinker "$PLATFORM/Developer/usr/lib" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightModels.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightEventStream.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightClient.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightPairing.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightStore.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightAuth.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightLibrarySource.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightProbe.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightShortcuts.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightPrompts.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightDownloads.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunlightStreamReadiness.swift" \
    "$ROOT/Limelight/macOS/Sunlight/HostFailure.swift" \
    "$ROOT/Limelight/macOS/Sunlight/GameStreamReply.swift" \
    "$ROOT/Limelight/macOS/Sunlight/SunshineHealth.swift" \
    "$ROOT"/Tests/SunlightTests/*.swift \
    -o "$BUNDLE/Contents/MacOS/SunlightTests"

xcrun xctest "$BUNDLE"
