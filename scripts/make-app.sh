#!/bin/bash
# Builds the release binaries and assembles "PSFR.app" in build/, signed ad hoc for use on this Mac.
# scripts/release.sh turns it into a signed, notarized download with automatic updates.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[ -f vendor/build/lib/libchiaki.a ] || ./scripts/build-chiaki.sh
swift build -c release
APP="$ROOT/build/PSFR.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Licenses" "$APP/Contents/Frameworks"
cp -R .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$APP/Contents/Frameworks/"
cp .build/release/PSFR .build/release/fgctl "$APP/Contents/MacOS/"
cp LICENSE NOTICE.md "$APP/Contents/Resources/Licenses/" 2>/dev/null || true
cp vendor/chiaki-ng/LICENSES/AGPL-3.0-only-OpenSSL.txt "$APP/Contents/Resources/Licenses/chiaki-ng-AGPL-3.0-only-OpenSSL.txt" 2>/dev/null || true
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key><string>dev.jeremybosma.psfr</string>
	<key>CFBundleName</key><string>PSFR</string>
	<key>CFBundleDisplayName</key><string>PSFR</string>
	<key>CFBundleExecutable</key><string>PSFR</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>VERSION</string>
	<key>CFBundleVersion</key><string>BUILD</string>
	<key>LSMinimumSystemVersion</key><string>27.0</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.games</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSPrincipalClass</key><string>NSApplication</string>
	<key>GCSupportsControllerUserInteraction</key><true/>
	<key>NSLocalNetworkUsageDescription</key><string>PSFR finds your PlayStation 5 on the local network and streams its video, audio, and controller input.</string>
</dict>
</plist>
PLIST
sed -i '' -e "s/>VERSION</>${PSFR_VERSION:-1.0.0}</" -e "s/>BUILD</>${PSFR_BUILD:-1}</" "$APP/Contents/Info.plist"
codesign --force --sign - --deep "$APP" >/dev/null 2>&1
echo "$APP"
