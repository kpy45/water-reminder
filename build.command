#!/bin/zsh
set -e
cd "${0:A:h}"
APP="build/雨時.app"
mkdir -p "$APP/Contents/MacOS"
swiftc -module-cache-path build/ModuleCache -target "$(uname -m)-apple-macos13.0" -swift-version 5 -O -framework AppKit native/WaterReminder.swift -o "$APP/Contents/MacOS/WaterReminder"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>雨時</string>
<key>CFBundleDisplayName</key><string>雨時</string>
<key>CFBundleIdentifier</key><string>local.water-reminder.yushi</string>
<key>CFBundleExecutable</key><string>WaterReminder</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.3.1</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
"$APP/Contents/MacOS/WaterReminder" --self-test
echo "已建立：$PWD/$APP"
