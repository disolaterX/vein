#!/bin/sh
set -eu
cd "$(dirname "$0")"
ROOT=$PWD
BLOOD="$ROOT/vendor/toolchain/blood"
[ -f local.env ] && . ./local.env
IDENTITY="${VEIN_IDENTITY:--}"
APP="$ROOT/build/Vein.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"

(cd bridge && swift build -c release)
cp -f bridge/.build/release/libVeinSpeech.dylib "$APP/Contents/Frameworks/"
ENGINE="$(echo bridge/.build/artifacts/*/CTranscribe/TranscribeCpp.xcframework)"
ditto --arch arm64 "$ENGINE"/macos-*/CTranscribe.framework "$APP/Contents/Frameworks/CTranscribe.framework"
strip -x "$APP/Contents/Frameworks/libVeinSpeech.dylib" 2>/dev/null
(cd app && "$BLOOD" build vein.main -o "$APP/Contents/MacOS/Vein")
cp -f vendor/tinyasr/LICENSE "$APP/Contents/Resources/TinyASR-LICENSE.txt"
cp -f licences/Rust-LICENSE-MIT.txt "$APP/Contents/Resources/"
for f in LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt; do cp -f "vendor/toolchain/$f" "$APP/Contents/Resources/Blood-$f"; done
cp -f bridge/.build/checkouts/FluidAudio/LICENSE "$APP/Contents/Resources/FluidAudio-LICENSE.txt"
cp -f bridge/.build/checkouts/FluidAudio/ThirdPartyLicenses/*.md "$APP/Contents/Resources/"
cp -Rf bridge/.build/checkouts/FluidAudio/ThirdPartyLicenses/KokoroANE-v3 "$APP/Contents/Resources/KokoroANE-v3-licences"
for f in "$ENGINE"/LICENSE*; do cp -f "$f" "$APP/Contents/Resources/transcribe.cpp-${f##*/}"; done
cp -f sounds/*.wav "$APP/Contents/Resources/"
[ -f icon/Vein.icns ] && cp -f icon/Vein.icns "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Vein</string>
<key>CFBundleExecutable</key><string>Vein</string>
<key>CFBundleIdentifier</key><string>com.disolaterx.vein</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>Vein</string>
<key>CFBundleShortVersionString</key><string>${VERSION:-0.0.2}</string>
<key>CFBundleVersion</key><string>${BUILD:-1}</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>ITSAppUsesNonExemptEncryption</key><false/>
<key>NSHumanReadableCopyright</key><string>© 2026 disolaterX. MIT licence.</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSAppSleepDisabled</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Vein records while you dictate and turns it into text on this Mac.</string>
</dict></plist>
P

codesign --force --sign "$IDENTITY" "$APP/Contents/Frameworks/CTranscribe.framework"
codesign --force --sign "$IDENTITY" "$APP/Contents/Frameworks/libVeinSpeech.dylib"
codesign --force --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

if [ "${1:-}" = install ]; then
    osascript -e 'tell application id "com.disolaterx.vein" to quit' 2>/dev/null || true
    while pgrep -qx Vein; do sleep 0.2; done
    ditto "$APP" /Applications/Vein.app
    open /Applications/Vein.app
fi
echo "built $APP"
