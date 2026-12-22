#!/bin/bash
# Builds build/release/PixPress-<version>.dmg: universal Release app, signed, notarized when possible.
#
#   scripts/release.sh
#
# Signing uses the "Developer ID Application" certificate in the keychain; without one the app is signed
# ad hoc, which is fine on this Mac only (Gatekeeper blocks it elsewhere).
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

if [[ -n "$IDENTITY" ]]; then
  echo "Signing as: $IDENTITY"
  codesign --force --options runtime --timestamp --entitlements App/PixPress.entitlements --sign "$IDENTITY" "$APP"
else
  echo "No Developer ID certificate: ad hoc signature, for this Mac only."
  codesign --force --options runtime --entitlements App/PixPress.entitlements --sign - "$APP"
fi
codesign --verify --strict --deep "$APP"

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
(cd "$OUT" && shasum -a 256 "$(basename "$DMG")")
echo "$DMG"
