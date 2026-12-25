#!/bin/sh
set -e
cd "$(dirname "$0")"
A=TrackpadInverter.app
mkdir -p $A/Contents/MacOS $A/Contents/Resources
cp icon/icon.icns $A/Contents/Resources/
cp -R es.lproj $A/Contents/Resources/
cat > $A/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.trackpadinverter</string>
<key>CFBundleName</key><string>TrackpadInverter</string>
<key>CFBundleExecutable</key><string>TrackpadInverter</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>es</string></array>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
clang -fobjc-arc -O2 -Wall main.m command.m -o $A/Contents/MacOS/TrackpadInverter -framework Cocoa -framework ApplicationServices -framework IOKit
codesign --force --sign - $A
