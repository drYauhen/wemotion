#!/bin/bash
# Builds app/build/WeMotion.app (release).
# Usage: ./app/build_app.sh          build only
#        ./app/build_app.sh --run    build, quit the running app (it saves its project) and launch the new one
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=build/WeMotion.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/WeMotion" "$APP/Contents/MacOS/WeMotion"
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # redraw with: .venv/bin/python app/icon/make_icon.py
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>WeMotion</string>
  <key>CFBundleDisplayName</key><string>WeMotion</string>
  <key>CFBundleIdentifier</key><string>app.wemotion.editor</string>
  <key>CFBundleExecutable</key><string>WeMotion</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "$PWD/$APP"

if [[ "${1:-}" == "--run" ]]; then
  if pgrep -x WeMotion >/dev/null; then
    osascript -e 'tell application id "app.wemotion.editor" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 1 50); do pgrep -x WeMotion >/dev/null || break; sleep 0.1; done
    pkill -x WeMotion 2>/dev/null || true
  fi
  open "$APP"
fi
