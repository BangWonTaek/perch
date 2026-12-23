#!/bin/bash
# dist/Perch.app을 만든다. 다른 곳에 만들려면 첫 인자로 경로를 넘긴다.
# UNIVERSAL=1이면 Apple Silicon과 Intel에서 모두 실행되게 만든다.
set -euo pipefail
cd "$(dirname "$0")/.."
build=(swift build -c release)
if [[ ${UNIVERSAL:-} == 1 ]]; then build+=(--arch arm64 --arch x86_64 --scratch-path .build/universal); fi
"${build[@]}"
app=${1:-dist/Perch.app}
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$("${build[@]}" --show-bin-path)/Perch" "$app/Contents/MacOS/Perch"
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
