#!/bin/bash
# Signs an app bundle and the Sparkle helpers inside it, innermost first.
#   scripts/sign-app.sh <PixPress.app> <"Developer ID Application: ..." or - for ad hoc>
set -euo pipefail
APP="$1"; IDENTITY="$2"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$IDENTITY" == "-" ]]; then
  ENTITLEMENTS="$ROOT/App/PixPress-adhoc.entitlements"  # library validation off: Sparkle would not load otherwise
  SIGN=(codesign --force --options runtime --sign -)
else
  ENTITLEMENTS="$ROOT/App/PixPress.entitlements"
  SIGN=(codesign --force --options runtime --timestamp --sign "$IDENTITY")
fi
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
V="$FRAMEWORK/Versions/B"
"${SIGN[@]}" "$V/XPCServices/Installer.xpc"
"${SIGN[@]}" --preserve-metadata=entitlements "$V/XPCServices/Downloader.xpc"
"${SIGN[@]}" "$V/Autoupdate" "$V/Updater.app"
"${SIGN[@]}" "$FRAMEWORK"
"${SIGN[@]}" --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --strict --deep "$APP"
