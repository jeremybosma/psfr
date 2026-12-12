#!/bin/bash
# Builds the download: PSFR.app with its libraries inside, signed with a Developer ID, notarized, zipped, and listed
# in the update feed that installed copies check. Writes into site/ (download/PSFR.zip, download/psfr-source.zip,
# appcast.xml, version.json); run bash scripts/deploy-site.sh --prod afterwards.
# usage: release.sh VERSION BUILD      for example: release.sh 1.0.1 2   (BUILD must rise with every release)
# Needs, once per Mac:
#   - a "Developer ID Application" certificate in the keychain (PSFR_SIGN_IDENTITY overrides the default)
#   - xcrun notarytool store-credentials psfr-notary        (PSFR_NOTARY_PROFILE overrides; the release stops without it)
#   - the Sparkle update key in the keychain: .build/artifacts/sparkle/Sparkle/bin/generate_keys --account dev.jeremybosma.psfr
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
VERSION="${1:?usage: release.sh VERSION BUILD}"; BUILD="${2:?usage: release.sh VERSION BUILD}"
IDENTITY="${PSFR_SIGN_IDENTITY:-Developer ID Application: Jeremy Bosma (VUV7YRN5FS)}"
PROFILE="${PSFR_NOTARY_PROFILE:-psfr-notary}"
SITE_URL="https://psfr.jeremybosma.nl"
SPARKLE=".build/artifacts/sparkle/Sparkle/bin"; ACCOUNT="dev.jeremybosma.psfr"
APP="$ROOT/build/PSFR.app"; FW="$APP/Contents/Frameworks"

(
  umask 022
  PSFR_VERSION="$VERSION" PSFR_BUILD="$BUILD" ./scripts/make-app.sh >/dev/null
  chmod 755 "$APP/Contents/MacOS/PSFR" "$APP/Contents/MacOS/fgctl"
)
KEY="$("$SPARKLE/generate_keys" --account "$ACCOUNT" -p)"
PB=/usr/libexec/PlistBuddy; INFO="$APP/Contents/Info.plist"
$PB -c "Add :SUFeedURL string $SITE_URL/appcast.xml" -c "Add :SUPublicEDKey string $KEY" -c "Add :SUEnableAutomaticChecks bool true" \
    -c "Add :SUAutomaticallyUpdate bool true" -c "Add :SUVerifyUpdateBeforeExtraction bool true" \
    -c "Add :PSFRTelemetryURL string $SITE_URL/api/telemetry/v1/session" "$INFO"

# Copy every Homebrew library the player loads into the app and point the references at the copies.
python3 - "$APP/Contents/MacOS/PSFR" "$FW" <<'PY'
import os, shutil, subprocess, sys
os.umask(0o022)
exe, fw = sys.argv[1], sys.argv[2]
def deps(path):
    out = subprocess.check_output(["otool", "-L", path], text=True).splitlines()[1:]
    return [l.split(" (")[0].strip() for l in out]
todo, done = [exe], {}
while todo:
    path = todo.pop()
    for dep in deps(path):
        if not dep.startswith(("/opt/homebrew", "/usr/local", "@loader_path", "@rpath/lib")): continue
        real = os.path.realpath(dep if dep.startswith("/") else os.path.join(os.path.dirname(done.get(path, path)), os.path.basename(dep)))
        name = os.path.basename(dep)
        target = os.path.join(fw, name)
        if not os.path.exists(target):
            if not os.path.exists(real): sys.exit("cannot find " + dep + " needed by " + path)
            shutil.copy(real, target); os.chmod(target, 0o755)
            subprocess.check_call(["install_name_tool", "-id", "@executable_path/../Frameworks/" + name, target], stderr=subprocess.DEVNULL)
            done[target] = real; todo.append(target)
        if dep != "@executable_path/../Frameworks/" + name:
            subprocess.check_call(["install_name_tool", "-change", dep, "@executable_path/../Frameworks/" + name, path], stderr=subprocess.DEVNULL)
print("bundled", len(done), "libraries")
PY
if otool -L "$APP/Contents/MacOS/PSFR" "$FW"/*.dylib | grep -q "/opt/homebrew\|/usr/local"; then echo "a library still points outside the app" >&2; exit 1; fi

sign() ( umask 022; codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"; )
SP="$FW/Sparkle.framework/Versions/B"
sign "$FW"/*.dylib
sign "$SP/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SP/XPCServices/Downloader.xpc"
sign "$SP/Autoupdate" "$SP/Updater.app"
sign "$FW/Sparkle.framework"
sign "$APP/Contents/MacOS/fgctl"
sign "$APP"
codesign --verify --deep --strict "$APP"

OUT="$ROOT/build/release"; rm -rf "$OUT"; mkdir -p "$OUT" "$ROOT/site/download"
ZIP="$OUT/PSFR-$VERSION.zip"
archive() ( umask 022; ditto -c -k --keepParent "$APP" "$ZIP"; )
archive
python3 scripts/check-release-modes.py "$ZIP" "$APP"
# A signed build that Apple has not notarized is blocked on every other Mac, so nothing is published without it.
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 || { echo "no notarytool profile '$PROFILE': run  xcrun notarytool store-credentials $PROFILE --team-id VUV7YRN5FS" >&2; exit 1; }
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait | tee "$OUT/notary.log"
grep -q 'status: Accepted' "$OUT/notary.log" || { echo "Apple did not accept the build for notarization" >&2; exit 1; }
(umask 022; xcrun stapler staple "$APP")
rm "$ZIP"; archive

# Check the file people will download, not the build folder: unpack it, mark it as downloaded, and ask Gatekeeper.
CHECK="$OUT/check"; mkdir -p "$CHECK"; (umask 022; ditto -x -k "$ZIP" "$CHECK")
python3 scripts/check-release-modes.py "$ZIP" "$CHECK/PSFR.app"
xattr -w com.apple.quarantine "0083;$(printf '%x' "$(date +%s)");Safari;" "$CHECK/PSFR.app"
xcrun stapler validate "$CHECK/PSFR.app"
spctl --assess --type execute --verbose=2 "$CHECK/PSFR.app" 2>&1 | tee "$OUT/spctl.log"
grep -q 'source=Notarized Developer ID' "$OUT/spctl.log" || { echo "Gatekeeper does not see a notarized Developer ID build" >&2; exit 1; }
find "$CHECK/PSFR.app" -type f -perm +111 -o -type f -name '*.dylib' | while read -r f; do
  if file -b "$f" | grep -q Mach-O && otool -L "$f" | tail -n +2 | grep -q '/opt/homebrew\|/usr/local'; then echo "$f still loads a library from outside the app" >&2; exit 1; fi
done
rm -rf "$CHECK"
NOTARIZED=true

# The update feed: keep earlier entries, add this build, sign it with the Sparkle key.
[ -f site/appcast.xml ] && cp site/appcast.xml "$OUT/appcast.xml"
[ -f "release-notes/$VERSION.html" ] && cp "release-notes/$VERSION.html" "$OUT/PSFR-$VERSION.html"
"$SPARKLE/generate_appcast" --account "$ACCOUNT" --embed-release-notes --download-url-prefix "$SITE_URL/download/" --maximum-versions 0 --maximum-deltas 0 --link "$SITE_URL" "$OUT"
grep -q 'sparkle:edSignature' "$OUT/appcast.xml" || { echo "the update feed is not signed" >&2; exit 1; }
cp "$OUT/appcast.xml" site/appcast.xml
cp "$ZIP" "site/download/PSFR-$VERSION.zip"; cp "$ZIP" site/download/PSFR.zip
git archive --format=zip --prefix="psfr-$VERSION/" -o site/download/psfr-source.zip HEAD
SIZE="$(du -m "$ZIP" | cut -f1) MB"
printf '{"version":"%s","build":"%s","date":"%s","size":"%s","notarized":%s}\n' "$VERSION" "$BUILD" "$(date +%F)" "$SIZE" "$NOTARIZED" > site/version.json
echo "Release $VERSION ($BUILD) is in site/. Notarized: $NOTARIZED. Publish with bash scripts/deploy-site.sh --prod."
