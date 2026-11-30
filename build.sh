#!/bin/sh
# build.sh: Code Filler (Mantra).app, swiftc straight, no Xcode, signed "Mantra Apps"
# (MANTRA_MANIFEST mac-app-signing.md), installed in /Applications (swift-apps.md). The version is the one number in
# app/App.swift. The running copy is asked to go (distributed notification <bundle id>.quit), then the new one opens
# quietly (--login: no window, no question). --no-run only builds and installs.
set -e
cd "$(dirname "$0")"
V=$(sed -n 's/^let VERSION = \([0-9]*\)/\1/p' app/App.swift)
NAME="Code Filler (Mantra)"
BUNDLE=community.auroville.mantracodefiller
EXE=MantraCodeFiller
APP="build/$NAME.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -parse-as-library -o "$APP/Contents/MacOS/$EXE" app/*.swift 2>&1 | grep -v "warning:" || true
[ -x "$APP/Contents/MacOS/$EXE" ] || { echo "the app did not build"; exit 1; }
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleDisplayName</key><string>$NAME</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>$BUNDLE</string>
<key>CFBundleExecutable</key><string>$EXE</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$V</string>
<key>CFBundleVersion</key><string>$V</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PL
swift icon/make_icon.swift "$V" icon/icon_1024.png
I=build/AppIcon.iconset; rm -rf $I; mkdir -p $I
for s in 16 32 128 256 512; do
  sips -z $s $s icon/icon_1024.png --out $I/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) icon/icon_1024.png --out $I/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $I -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force -s "${SIGN:-Mantra Apps}" "$APP"
WAS=0
if pgrep -xq "$EXE"; then
  WAS=1
  osascript -l JavaScript -e "ObjC.import('Foundation'); \$.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately('$BUNDLE.quit', \$(), \$(), true)" >/dev/null
  for i in $(seq 1 30); do pgrep -xq "$EXE" || break; sleep 0.2; done
  if pgrep -xq "$EXE"; then echo "the running copy did not quit: not installed"; exit 1; fi
  echo "the running copy quit"
fi
[ -n "$NO_INSTALL" ] && { echo "built $APP (v$V), not installed (GitHub)"; exit 0; }   # GitHub Actions: the Mac downloads the release
rm -rf "/Applications/$NAME.app"; cp -R "$APP" /Applications/
echo "built $APP (v$V) and installed it in /Applications"
if [ "${1:-}" != "--no-run" ]; then
  open -g -j "/Applications/$NAME.app" --args --login
  sleep 1; echo "opened quietly, pid $(pgrep -x "$EXE")"
fi
true
