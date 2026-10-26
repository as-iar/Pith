#!/bin/sh
set -e
cd "$(dirname "$0")"
APP=Pith.app
rm -rf $APP && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp Pith.icns $APP/Contents/Resources/
swiftc -O -swift-version 5 Pith.swift -o $APP/Contents/MacOS/Pith
cat > $APP/Contents/Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Pith</string>
  <key>CFBundleIdentifier</key><string>local.pith</string>
  <key>CFBundleName</key><string>Pith</string>
  <key>CFBundleIconFile</key><string>Pith</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSServices</key><array><dict>
    <key>NSMenuItem</key><dict><key>default</key><string>Optimize with Pith</string></dict>
    <key>NSMessage</key><string>optimizeFiles</string>
    <key>NSPortName</key><string>Pith</string>
    <key>NSRequiredContext</key><dict/>
    <key>NSSendFileTypes</key><array>
      <string>public.image</string><string>public.movie</string><string>public.audio</string><string>com.adobe.pdf</string>
    </array>
  </dict></array>
</dict></plist>
EOF
codesign -s - --force $APP
echo "Built $APP, run: open $APP"
