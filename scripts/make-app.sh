#!/bin/bash
# Builds the release binaries and assembles "PS5 Frame Gen.app" in build/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[ -f vendor/build/lib/libchiaki.a ] || ./scripts/build-chiaki.sh
swift build -c release
APP="$ROOT/build/PS5 Frame Gen.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Licenses"
cp .build/release/PS5FrameGen .build/release/fgctl .build/release/fgbench "$APP/Contents/MacOS/"
cp LICENSE NOTICE.md "$APP/Contents/Resources/Licenses/" 2>/dev/null || true
cp vendor/chiaki-ng/LICENSES/AGPL-3.0-only-OpenSSL.txt "$APP/Contents/Resources/Licenses/chiaki-ng-AGPL-3.0-only-OpenSSL.txt" 2>/dev/null || true
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key><string>dev.jeremybosma.ps5framegen</string>
	<key>CFBundleName</key><string>PS5 Frame Gen</string>
	<key>CFBundleDisplayName</key><string>PS5 Frame Gen</string>
	<key>CFBundleExecutable</key><string>PS5FrameGen</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>0.1.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>27.0</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.games</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSPrincipalClass</key><string>NSApplication</string>
	<key>GCSupportsControllerUserInteraction</key><true/>
	<key>NSLocalNetworkUsageDescription</key><string>PS5 Frame Gen finds your PlayStation 5 on the local network and streams its video, audio, and controller input.</string>
</dict>
</plist>
PLIST
codesign --force --sign - --deep "$APP" >/dev/null 2>&1
echo "$APP"
