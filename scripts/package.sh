#!/bin/bash
#
# Builds FoldPeek and packages it as a ZIP for hand-to-hand distribution.
#
# This script is run by hand and does nothing else. It does not install,
# does not touch /Applications, does not register anything with the system,
# does not restart Finder, does not download tools, and installs no hook that
# would run it again on its own. The project leaves those behaviours out
# deliberately; see docs/SECURITY_AUDIT.md.
#
# Usage:  ./scripts/package.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD_DIR="Build/Release"
APP="$BUILD_DIR/FoldPeek.app"
APPEX="$APP/Contents/PlugIns/FoldPeekPreviewExtension.appex"
DIST="dist"
# Kept outside Build/, which every run deletes first. Each run overwrites it.
LOG_DIR="${TMPDIR:-/tmp}"
BUILD_LOG="${LOG_DIR%/}/foldpeek-package.log"

echo "==> Building Release (full log: $BUILD_LOG)"
# The build folder is this script's own and is made afresh each time.
# `xcodebuild clean` cannot do that: it refuses a folder that an earlier build
# did not mark as the build system's.
rm -rf "$ROOT/Build"
if ! xcodebuild -project FoldPeek.xcodeproj \
             -scheme FoldPeek \
             -configuration Release \
             -derivedDataPath "$ROOT/Build/DerivedData" \
             build \
             SYMROOT="$ROOT/Build" \
             OBJROOT="$ROOT/Build/Intermediates.noindex" \
             CODE_SIGN_IDENTITY=- \
             CODE_SIGNING_REQUIRED=YES \
             CODE_SIGNING_ALLOWED=YES \
             ARCHS="arm64 x86_64" \
             ONLY_ACTIVE_ARCH=NO \
             > "$BUILD_LOG" 2>&1; then
  grep 'error:' "$BUILD_LOG" >&2 || true
  echo "Build failed. Full log: $BUILD_LOG" >&2
  exit 1
fi
grep -E '^\*\* BUILD' "$BUILD_LOG" || true

if [[ ! -d "$APP" ]]; then
  echo "Build produced no app at $APP. Full log: $BUILD_LOG" >&2
  exit 1
fi

HOST_BINARY="$APP/Contents/MacOS/FoldPeek"
EXT_BINARY="$APPEX/Contents/MacOS/FoldPeekPreviewExtension"

# A build keeps its debugging symbols, and they name the folders it was built
# in: this Mac's user and where the repository sits. The warning strip gives
# about the signature is expected; both are signed again below.
echo "==> Removing debugging symbols"
strip -S "$HOST_BINARY" "$EXT_BINARY" 2>/dev/null

# Ad-hoc signing injects com.apple.security.get-task-allow, which lets any
# process attach a debugger. Re-sign with the entitlements this repo declares
# so a shipped build carries exactly those and nothing else.
echo "==> Re-signing with the repository entitlements"
codesign --force --sign - -o runtime \
  --entitlements FoldPeekPreviewExtension/FoldPeekPreviewExtension.entitlements "$APPEX"
codesign --force --sign - -o runtime \
  --entitlements FoldPeekApp/FoldPeekApp.entitlements "$APP"

echo "==> Verifying"
codesign --verify --deep --strict "$APP"

# LaunchServices scans the whole disk, so an app left inside the repository is
# registered alongside the installed one. Two copies of the same extension is
# how the Quick Look panel ends up showing a stale build, or none at all. This
# copy is unregistered as soon as it is built; the ZIP below is the deliverable.
"/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister" \
  -u "$APP" 2>/dev/null || true

# Prints how many entitlements a codesign dump lists. grep exits 1 when it
# counts none, which under `set -e` would end the script here instead of at the
# check below that says what is wrong.
count_entitlements() {
  grep -c '\[Key\]' <<< "$1" || true
}

# Prints one entitlement of a signature as plutil writes it: true or false for
# a flag, JSON for a list, "absent" when the signature does not carry the key.
# $1 is the signature as XML, $2 the key, $3 the form to print it in.
entitlement() {
  plutil -extract "${2//./\\.}" "$3" -o - - <<< "$1" 2>/dev/null || echo "absent"
}

# Each signature is read once and matched as text. Piping codesign into
# `grep -q` is not safe under pipefail: grep leaves at the first match, and a
# codesign still writing then fails the pipeline, so a match reads as a miss.
host_signature=$(codesign -d --entitlements - "$APP" 2>&1)
ext_signature=$(codesign -d --entitlements - "$APPEX" 2>&1)
host_entitlement_xml=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null || true)
ext_entitlement_xml=$(codesign -d --entitlements - --xml "$APPEX" 2>/dev/null || true)
ext_content_types=$(plutil -extract NSExtension.NSExtensionAttributes.QLSupportedContentTypes json -o - \
  "$APPEX/Contents/Info.plist" 2>/dev/null || echo "absent")

app_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
app_build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")
host_bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")
ext_bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APPEX/Contents/Info.plist")
host_archs=$(lipo -archs "$HOST_BINARY")
ext_archs=$(lipo -archs "$EXT_BINARY")
host_entitlements=$(count_entitlements "$host_signature")
ext_entitlements=$(count_entitlements "$ext_signature")
echo "    version:                $app_version (build $app_build)"
echo "    host bundle ID:         $host_bundle_id"
echo "    extension bundle ID:    $ext_bundle_id"
echo "    host architectures:     $host_archs"
echo "    extension architectures: $ext_archs"
echo "    host entitlements:      $host_entitlements (expected 1)"
echo "    extension entitlements: $ext_entitlements (expected 3)"

if [[ "$host_bundle_id" != "com.yichenlin.foldpeek" \
  || "$ext_bundle_id" != "com.yichenlin.foldpeek.preview" ]]; then
  echo "Unexpected bundle identity — refusing to package." >&2
  exit 1
fi

if LC_ALL=C grep -a -q -F -e "$ROOT/" -e "$HOME/" "$HOST_BINARY" "$EXT_BINARY"; then
  echo "An executable names a folder of this Mac — refusing to package." >&2
  exit 1
fi

if [[ "$host_archs" != *arm64* || "$host_archs" != *x86_64* \
  || "$ext_archs" != *arm64* || "$ext_archs" != *x86_64* ]]; then
  echo "Universal 2 architecture check failed — refusing to package." >&2
  exit 1
fi

# The counts rule out anything extra, and the values below rule out a different
# set of the same size or a flag switched off. Together they hold the shipped
# entitlements to exactly these: the sandbox for the host; the sandbox,
# read-only access to what the reader selected, and one lookup of Apple's
# thumbnail service for the extension.
if [[ "$host_entitlements" != "1" || "$ext_entitlements" != "3" ]]; then
  echo "Unexpected entitlement count — refusing to package." >&2
  exit 1
fi

if [[ "$(entitlement "$host_entitlement_xml" com.apple.security.app-sandbox raw)" != "true" \
  || "$(entitlement "$ext_entitlement_xml" com.apple.security.app-sandbox raw)" != "true" \
  || "$(entitlement "$ext_entitlement_xml" com.apple.security.files.user-selected.read-only raw)" != "true" ]]; then
  echo "A sandbox entitlement is missing or switched off — refusing to package." >&2
  exit 1
fi

ext_services=$(entitlement "$ext_entitlement_xml" \
  com.apple.security.temporary-exception.mach-lookup.global-name json)
if [[ "$ext_services" != '["com.apple.quicklook.ThumbnailsAgent"]' ]]; then
  echo "Extension's mach-lookup exception is $ext_services, not the thumbnail service alone — refusing to package." >&2
  exit 1
fi

# Folders and volumes are all the extension may be offered.
if [[ "$ext_content_types" != '["public.folder","public.directory","public.volume"]' ]]; then
  echo "Extension registers $ext_content_types, not folders and volumes alone — refusing to package." >&2
  exit 1
fi

if [[ "$host_signature" == *get-task-allow* || "$ext_signature" == *get-task-allow* ]]; then
  echo "Debug entitlement survived re-signing — refusing to package." >&2
  exit 1
fi

echo "==> Packaging"
mkdir -p "$DIST"
rm -f "$DIST/FoldPeek.zip" "$DIST/FoldPeek.zip.sha256"
# ditto is the archiver that preserves a bundle's signature; zip does not.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/FoldPeek.zip"
zip_checksum=$(shasum -a 256 "$DIST/FoldPeek.zip" | cut -d' ' -f1)
printf '%s  FoldPeek.zip\n' "$zip_checksum" > "$DIST/FoldPeek.zip.sha256"

echo
echo "Packaged FoldPeek $app_version (build $app_build)"
echo "Wrote $DIST/FoldPeek.zip ($(du -h "$DIST/FoldPeek.zip" | cut -f1))"
echo "SHA-256: $zip_checksum"
echo
echo "Send the zip together with INSTALL.md — the app is ad-hoc signed, so"
echo "macOS will refuse to open it until the recipient clears the quarantine"
echo "flag. INSTALL.md explains what that means before asking anyone to do it."
