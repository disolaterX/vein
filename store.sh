#!/bin/sh
set -eu
export VERSION=${1:?usage: store.sh VERSION BUILD} BUILD=${2:?usage: store.sh VERSION BUILD}
cd "$(dirname "$0")"
[ -z "$(git status --porcelain)" ] || { echo "commit your changes first" >&2; exit 1; }
. ./local.env
OUT=build/store
APP="$OUT/Vein.app"
mkdir -p "$OUT/Icon.xcassets/AppIcon.appiconset"
./build.sh
[ ! -e "$APP" ] || mv "$APP" "$OUT/previous-$(date +%s).app"
ditto build/Vein.app "$APP"

swift icon/make.swift "$OUT/Icon.iconset"
cp "$OUT"/Icon.iconset/*.png "$OUT/Icon.xcassets/AppIcon.appiconset/"
cp icon/Contents.json "$OUT/Icon.xcassets/AppIcon.appiconset/"
xcrun actool "$OUT/Icon.xcassets" --compile "$APP/Contents/Resources" --app-icon AppIcon --platform macosx \
    --minimum-deployment-target 26.0 --output-partial-info-plist "$OUT/icon.plist" >/dev/null
rm "$APP/Contents/Resources/Vein.icns"
plutil -replace CFBundleIconFile -string AppIcon "$APP/Contents/Info.plist"
plutil -replace CFBundleIconName -string AppIcon "$APP/Contents/Info.plist"
cp store/PrivacyInfo.xcprivacy "$APP/Contents/Resources/"
cp vendor/vein.provisionprofile "$APP/Contents/embedded.provisionprofile"

security cms -D -i vendor/vein.provisionprofile 2>/dev/null | plutil -extract Entitlements xml1 -o "$OUT/entitlements.plist" -
plutil -remove keychain-access-groups "$OUT/entitlements.plist"
/usr/libexec/PlistBuddy -c "Merge store/sandbox.entitlements" "$OUT/entitlements.plist"
chmod -R u+w,a+rX "$APP"
xattr -cr "$APP"
codesign --force --options runtime --timestamp --sign "Apple Distribution" "$APP/Contents/Frameworks/CTranscribe.framework"
codesign --force --options runtime --timestamp --sign "Apple Distribution" "$APP/Contents/Frameworks/libVeinSpeech.dylib"
codesign --force --options runtime --timestamp --sign "Apple Distribution" --entitlements "$OUT/entitlements.plist" "$APP"
codesign --verify --strict --deep "$APP"

security unlock-keychain -p "$(security find-generic-password -s "$VEIN_INSTALLER_KEYCHAIN-keychain" -w)" "$HOME/Library/Keychains/$VEIN_INSTALLER_KEYCHAIN.keychain-db"
rm -f "$OUT/Vein-$VERSION-$BUILD.pkg"
productbuild --component "$APP" /Applications --keychain "$HOME/Library/Keychains/$VEIN_INSTALLER_KEYCHAIN.keychain-db" \
    --sign "3rd Party Mac Developer Installer" "$OUT/Vein-$VERSION-$BUILD.pkg"
pkgutil --check-signature "$OUT/Vein-$VERSION-$BUILD.pkg" | grep "signed by"
