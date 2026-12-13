#!/bin/zsh
# Builds Nananotch for release and zips it into dist/Nananotch.zip.
#
#   scripts/release.sh
#
# Signed ad hoc by default, which is enough to run it but not to get past
# Gatekeeper on someone else's Mac without them choosing Open Anyway.
#
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" scripts/release.sh
#
# signs with that certificate from the keychain. Add NOTARY_PROFILE, the name
# of a profile saved with `xcrun notarytool store-credentials`, and the zip is
# sent to Apple to be notarised and the ticket stapled to the app.
set -euo pipefail
cd "$(dirname "$0")/.."

identity="${SIGN_IDENTITY:--}"
app="build/Build/Products/Release/Nananotch.app"
zip="dist/Nananotch.zip"

if command -v xcodegen >/dev/null; then xcodegen generate --quiet; fi
xcodebuild -project Nananotch.xcodeproj -scheme Nananotch -configuration Release \
  -derivedDataPath build build | grep -E "error|warning: |BUILD (SUCCEEDED|FAILED)" || true
[[ -d "$app" ]] || { echo "No app at $app" >&2; exit 1; }

# Sign again from the inside out, with exactly the entitlements in the
# project. Xcode's own build adds one for debugging that Apple's notary
# service turns away.
flags=(--force --options runtime --sign "$identity")
[[ "$identity" != "-" ]] && flags+=(--timestamp)
codesign "${flags[@]}" "$app/Contents/MacOS/nananotch-hook"
codesign "${flags[@]}" --entitlements Nananotch/Nananotch.entitlements "$app"
codesign --verify --deep --strict "$app"

mkdir -p dist
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"

if [[ "$identity" != "-" && -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$app"
  # The zip has to hold the stapled app, so it's made again.
  rm -f "$zip"
  ditto -c -k --keepParent "$app" "$zip"
fi

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
echo "Nananotch $version → $zip"
echo "Signed: $([[ "$identity" == "-" ]] && echo "ad hoc" || echo "$identity")"
shasum -a 256 "$zip"
