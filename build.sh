#!/bin/bash
# Builds build/Dura-bunny.app (Apple silicon and Intel), signs it with your
# Apple Development certificate, and zips it as build/Dura-bunny.zip.
# See docs/signing.md for the certificate setup. Set IDENTITY to choose a
# certificate; otherwise the first valid "Apple Development" one is used.
# Output also goes to build.log.
set -euo pipefail
cd "$(dirname "$0")"
exec > >(tee build.log) 2>&1
trap 'echo "FAILED at line $LINENO: $BASH_COMMAND"' ERR

VERSION=$(tr -d '[:space:]' <VERSION)
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
APP=build/Dura-bunny.app

IDENTITY=${IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ { print $2; exit }' || true)}
if [ -z "$IDENTITY" ]; then
	echo "No valid Apple Development certificate. See docs/signing.md (setup and troubleshooting)."
	security find-identity -p codesigning || true
	exit 1
fi
echo "dura-bunny $VERSION (build $BUILD), signing with: $IDENTITY"

# Quit a running copy built here, so the new one is what gets opened.
pkill -if "$PWD/$APP/Contents/MacOS/dura-bunny" 2>/dev/null || true
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Library/LaunchDaemons" build/obj

# Compiles one executable for both architectures.
compile() {
	local out=$1
	shift
	for arch in arm64 x86_64; do
		swiftc -O -swift-version 5 -target "$arch-apple-macos14" "$@" -o "build/obj/$(basename "$out")-$arch"
	done
	lipo -create "build/obj/$(basename "$out")-arm64" "build/obj/$(basename "$out")-x86_64" -output "$out"
}

compile "$APP/Contents/MacOS/dura-bunny" -parse-as-library App/*.swift Shared/*.swift
compile "$APP/Contents/MacOS/dura-bunny-helper" Helper/main.swift Shared/*.swift

cp Resources/com.ollycostello.dura-bunny.helper.plist "$APP/Contents/Library/LaunchDaemons/"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist >"$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"

# The app icon, in the sizes macOS wants.
mkdir -p "$APP/Contents/Resources" build/obj/AppIcon.iconset
for size in 16 32 128 256 512; do
	sips -z $size $size Resources/AppIcon.png --out "build/obj/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
	sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "build/obj/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns build/obj/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# Sign the helper first, then the app around it. No --deep.
codesign --force --sign "$IDENTITY" --identifier com.ollycostello.dura-bunny.helper "$APP/Contents/MacOS/dura-bunny-helper"
codesign --force --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

ditto -c -k --keepParent "$APP" build/Dura-bunny.zip
rm -rf build/obj
echo "Built build/Dura-bunny.zip"
