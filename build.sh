#!/bin/sh
set -e
cd "$(dirname "$0")"
A=TrackpadInvertido.app
mkdir -p $A/Contents/MacOS $A/Contents/Resources
cp icono/icono.icns $A/Contents/Resources/
cat > $A/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.trackpadinvertido</string>
<key>CFBundleName</key><string>TrackpadInvertido</string>
<key>CFBundleExecutable</key><string>TrackpadInvertido</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0</string>
<key>CFBundleIconFile</key><string>icono</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
clang -fobjc-arc -O2 -Wall main.m -o $A/Contents/MacOS/TrackpadInvertido -framework Cocoa -framework ApplicationServices -framework IOKit
codesign --force --sign - $A
