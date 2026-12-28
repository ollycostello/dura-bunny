#!/bin/bash
# Builds DuraTest.app with its helper inside, signs both with your Apple
# Development certificate, and zips it as build/DuraTest.zip.
# Set IDENTITY to pick a certificate yourself; otherwise the first
# "Apple Development" one in your keychain is used.
set -euo pipefail
cd "$(dirname "$0")"

# Everything is also written to build.log, so the output can be shared.
exec > >(tee build.log) 2>&1
trap 'echo "FAILED at line $LINENO: $BASH_COMMAND (exit $?)"' ERR

echo "== Environment"
sw_vers || true
echo "xcode-select: $(xcode-select -p 2>&1 || true)"
swiftc --version 2>&1 || echo "swiftc not found"
echo "== Signing identities (all, including invalid ones)"
security find-identity -p codesigning 2>&1 || true

if [ -z "${IDENTITY:-}" ]; then
	IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ { print $2; exit }' || true)
fi
if [ -z "$IDENTITY" ]; then
	# Not marked valid: find out why, then try signing with it anyway.
	NAME=$(security find-identity -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ { print $2; exit }' || true)
	HASH=$(security find-identity -p codesigning 2>/dev/null | awk '/Apple Development/ { print $2; exit }' || true)
	[ -n "$HASH" ] || { echo "No Apple Development certificate at all. Do step 1 in README.md first."; exit 1; }
	echo "== '$NAME' isn't marked valid. Checking why:"
	security find-certificate -c "$NAME" -p >cert.pem || true
	openssl x509 -in cert.pem -noout -subject -issuer -dates 2>&1 || true
	echo "-- verify-cert:"
	security verify-cert -c cert.pem -p codeSign 2>&1 || true
	echo "-- Apple intermediate certificates in your keychains:"
	security find-certificate -a -c "Apple Worldwide Developer Relations" 2>/dev/null | grep '"labl"' || echo "   none found"
	rm -f cert.pem
	echo "== Trying to sign with it anyway"
	IDENTITY=$HASH
fi
echo "== Signing with: $IDENTITY"

APP=build/DuraTest.app
# Quit a running copy so the new build is the one that gets tested.
pkill -x DuraTest 2>/dev/null || true
TARGET="$(uname -m)-apple-macos14"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Library/LaunchDaemons"

swiftc -O -target "$TARGET" -parse-as-library App.swift -o "$APP/Contents/MacOS/DuraTest"
swiftc -O -target "$TARGET" Helper.swift -o "$APP/Contents/MacOS/duratest-helper"
cp com.ollycostello.duratest.helper.plist "$APP/Contents/Library/LaunchDaemons/"

cat >"$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>com.ollycostello.duratest</string>
	<key>CFBundleName</key>
	<string>DuraTest</string>
	<key>CFBundleExecutable</key>
	<string>DuraTest</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
</dict>
</plist>
EOF

# Sign the helper first, then the app around it.
codesign --force --sign "$IDENTITY" --identifier com.ollycostello.duratest.helper "$APP/Contents/MacOS/duratest-helper"
codesign --force --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

ditto -c -k --keepParent "$APP" build/DuraTest.zip
echo "Built build/DuraTest.zip"
