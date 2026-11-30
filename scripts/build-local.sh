#!/bin/sh
# Build a Release Moonshine.app signed with the first local "Apple Development"
# identity. Ad-hoc signing does not work: the target uses the hardened runtime,
# whose library validation rejects ad-hoc embedded frameworks (SDL2, OpenSSL).
set -eu
cd "$(dirname "$0")/.."

LINE=$(security find-identity -v -p codesigning | grep '"Apple Development' | head -1)
[ -n "$LINE" ] || { echo "No 'Apple Development' signing identity found." >&2; exit 1; }
IDENTITY=$(echo "$LINE" | awk '{print $2}')
TEAM=$(security find-certificate -c "$(echo "$LINE" | sed 's/.*"\(.*\)"/\1/')" -p \
  | openssl x509 -noout -subject -nameopt multiline | awk -F' = ' '/organizationalUnitName/{print $2}')

xcodebuild -project Moonlight.xcodeproj -scheme "Moonlight for macOS" -configuration Release \
  -derivedDataPath build/DerivedData -destination 'platform=macOS' \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" \
  PROVISIONING_PROFILE_SPECIFIER="" build

APP="$(pwd)/build/DerivedData/Build/Products/Release/Moonshine.app"
PLIST="$APP/Contents/Info.plist"
echo "Built: $APP"
echo "Version $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST") (build $(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$PLIST"))"
