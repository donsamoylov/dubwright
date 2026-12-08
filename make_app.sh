#!/bin/zsh
# Build Dubwright.app from app/ (SwiftPM): ~/озвучка/studio/make_app.sh
# The new bundle is assembled next to the old one and swapped in at the end, so the app path is never
# missing for long (the cleanup agent treats a missing app as "deleted"). The previous build goes to the Trash.
# Ad-hoc signature by default; SIGN_ID="Developer ID Application: …" signs with hardened runtime for notarization.
# VERSION=1.2.3 sets the version; --zip also packs build/Dubwright.zip (for releases).
# macOS asks for the microphone and speech recognition on first use.
set -e
cd "${0:A:h}"
ROOT=$PWD
# version: VERSION=…, else the latest v* tag of this clone (the updater compares it with GitHub releases)
VERSION=${VERSION:-$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null)}
VERSION=${VERSION#v}; VERSION=${VERSION:-0.0.0}
( cd app && nice -n 10 swift build -c release 2>&1 | tail -20 )
BIN=app/.build/release/Studio
[[ -x $BIN ]] || { echo "missing $BIN"; exit 1; }
NAME=Dubwright
NEW=.$NAME.app.new
[[ -d $NEW ]] && mv $NEW ~/.Trash/"$NAME.new_$(date +%Y%m%d_%H%M%S).app"
APP=$NEW/Contents
mkdir -p $APP/MacOS $APP/Resources
cp $BIN $APP/MacOS/Studio
[[ -f app/Icon/AppIcon.icns ]] || app/Icon/make_icon.sh
cp app/Icon/AppIcon.icns $APP/Resources/AppIcon.icns
# scripts for a downloaded app: copied to ~/озвучка/studio on first launch (Bundled.swift)
mkdir -p $APP/Resources/studio/tools
cp -R engines setup $APP/Resources/studio/
cp tools/setup.py tools/studio.py $APP/Resources/studio/tools/
find $APP/Resources/studio \( -name __pycache__ -o -name '*.pyc' -o -name .DS_Store \) -prune -exec rm -rf {} +
cat > $APP/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>local.ozvuchka.studio</string>
  <key>CFBundleExecutable</key><string>Studio</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Record your line so Dubwright can voice it as the character.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Check words and align by word, on this Mac only.</string>
</dict></plist>
PLIST
SIGN_ID=${SIGN_ID:--}
if [[ $SIGN_ID == - ]]; then
  codesign --force --sign - --timestamp=none $NEW
else
  codesign --force --sign "$SIGN_ID" --options runtime --timestamp --entitlements app/Dubwright.entitlements $NEW
fi
codesign --verify --strict $NEW
# swap: previous builds (and old names) to the Trash, then the new one into place
for old in $NAME.app Голосмит.app Studio.app; do
  if [[ -d $old ]]; then mv $old ~/.Trash/"${old:r}_$(date +%Y%m%d_%H%M%S).app"; fi
done
mv $NEW $NAME.app
echo "done: $ROOT/$NAME.app"
if [[ " $* " == *" --zip "* ]]; then
  mkdir -p build
  rm -f build/$NAME.zip
  ditto -c -k --keepParent $NAME.app build/$NAME.zip
  echo "zip: $ROOT/build/$NAME.zip"
fi
