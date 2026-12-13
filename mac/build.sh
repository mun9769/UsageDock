#!/bin/bash
# Usage Dock macOS 앱을 Apple Silicon·Intel 공용으로 빌드한다. Xcode 명령줄 도구가 필요하다.
set -euo pipefail
cd "$(dirname "$0")"
out=build
app="$out/UsageDock.app"
rm -rf "$out"
mkdir -p "$app/Contents/MacOS"
for arch in arm64 x86_64; do
    xcrun swiftc -O -target "$arch-apple-macos11.0" -o "$out/UsageDock-$arch" UsageDock.swift
done
lipo -create -output "$app/Contents/MacOS/UsageDock" "$out/UsageDock-arm64" "$out/UsageDock-x86_64"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
ditto -c -k --keepParent "$app" "$out/UsageDock-macOS.zip"
echo "$app"
