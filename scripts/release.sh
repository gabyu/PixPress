#!/bin/bash
# Builds build/release/PixPress-<version>.dmg (universal Release app, signed, notarized when possible) and
# build/release/appcast.xml, the feed that tells installed copies about it. Both go on the GitHub release v<version>.
# Before each release, raise MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml and write
# docs/releases/<version>.md: Sparkle only offers a higher CURRENT_PROJECT_VERSION.
#
#   scripts/release.sh
#
# Signing uses the "Developer ID Application" certificate in the keychain; without one the app is signed
# ad hoc, and people have to allow it in System Settings the first time (Gatekeeper).
# The appcast is signed with the Sparkle key "com.gabyu.PixPress" from the login keychain (see RESTORE.md).
# Notarization runs when NOTARY_PROFILE names a profile saved with `xcrun notarytool store-credentials`.
# This script publishes nothing.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=build/release
DERIVED="$OUT/DerivedData"
IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)

if [[ -n "${NOTARY_PROFILE:-}" && -z "$IDENTITY" ]]; then
  echo "NOTARY_PROFILE is set but there is no Developer ID Application certificate in the keychain." >&2
  exit 1
fi

mkdir -p "$OUT"
xcodegen generate --quiet
xcodebuild -project PixPress.xcodeproj -scheme PixPress -configuration Release \
  -derivedDataPath "$DERIVED" -destination 'generic/platform=macOS' -quiet build

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/PixPress.app"
ditto "$DERIVED/Build/Products/Release/PixPress.app" "$APP"
cp LICENSE "$STAGE/LICENSE.txt"
ln -s /Applications "$STAGE/Applications"

echo "Signing as: ${IDENTITY:-ad hoc (no Developer ID certificate)}"
scripts/sign-app.sh "$APP" "${IDENTITY:--}"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG="$OUT/PixPress-$VERSION.dmg"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then  # the app itself, so it also opens offline once copied out
  ditto -c -k --keepParent "$APP" "$STAGE.zip"
  xcrun notarytool submit "$STAGE.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  rm -f "$STAGE.zip"
  xcrun stapler staple "$APP"
fi

hdiutil create -volname "PixPress $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov -quiet "$DMG"
if [[ -n "$IDENTITY" ]]; then codesign --force --timestamp --sign "$IDENTITY" "$DMG"; fi
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG"
fi

NOTES="docs/releases/$VERSION.md"
[[ -f "$NOTES" ]] || { echo "Missing $NOTES" >&2; exit 1; }
FEED=$(mktemp -d)
trap 'rm -rf "$STAGE" "$FEED"' EXIT
cp "$DMG" "$FEED/"
cp "$NOTES" "$FEED/PixPress-$VERSION.md"
"$DERIVED/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast" --account com.gabyu.PixPress \
  --download-url-prefix "https://github.com/gabyu/PixPress/releases/download/v$VERSION/" \
  --link "https://github.com/gabyu/PixPress" --embed-release-notes "$FEED"
grep -q 'sparkle:edSignature=' "$FEED/appcast.xml" || { echo "The appcast is not signed." >&2; exit 1; }
cp "$FEED/appcast.xml" "$OUT/appcast.xml"

(cd "$OUT" && shasum -a 256 "$(basename "$DMG")")
echo "$DMG"
echo "$OUT/appcast.xml"
