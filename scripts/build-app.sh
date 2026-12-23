#!/bin/bash
# dist/Perch.app을 만든다.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
app=dist/Perch.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Perch" "$app/Contents/MacOS/Perch"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.perch.app</string>
<key>CFBundleName</key><string>Perch</string>
<key>CFBundleExecutable</key><string>Perch</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>크게 보기를 누르면 대화를 터미널 앱에서 엽니다.</string>
</dict></plist>
P
codesign --force --sign - "$app"
echo "$app"
