#!/bin/bash
# Builds an ad-hoc signed Release of MacCleaner and packages it for download.
#
# The app is not signed with a Developer ID or notarized, so Gatekeeper asks
# users to approve it on first launch (see "Install" in README.md).
#
# Usage: scripts/release.sh
# Output: dist/MacCleaner-<version>.zip and dist/MacCleaner-<version>.zip.sha256

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/.derived-release"
DIST_DIR="$ROOT/dist"
APP="$BUILD_DIR/Build/Products/Release/MacCleaner.app"

cd "$ROOT"

if [[ -n "$(git status --porcelain)" ]]; then
    echo "warning: the working tree has uncommitted changes; the release will include them." >&2
fi

echo "==> Running tests"
swift test

echo "==> Building Release"
rm -rf "$BUILD_DIR"
xcodebuild -project mac-cleaner.xcodeproj -scheme MacCleaner \
    -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$BUILD_DIR" \
    build CODE_SIGNING_ALLOWED=NO -quiet

echo "==> Signing ad hoc"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
ZIP="$DIST_DIR/MacCleaner-$VERSION.zip"

echo "==> Packaging $VERSION ($BUILD)"
mkdir -p "$DIST_DIR"
rm -f "$ZIP" "$ZIP.sha256"
# ditto keeps the bundle's symlinks, permissions and signature intact.
ditto -c -k --keepParent "$APP" "$ZIP"
(cd "$DIST_DIR" && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")

echo
echo "Created $ZIP"
cat "$ZIP.sha256"
