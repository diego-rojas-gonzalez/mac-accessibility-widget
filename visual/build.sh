#!/bin/sh
set -e
cd "$(dirname "$0")"
A="Mac Accessibility Widget.app"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp ../icon/icon.icns "$A/Contents/Resources/"
cp -R es.lproj "$A/Contents/Resources/"
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.trackpadvisual</string>
<key>CFBundleName</key><string>Mac Accessibility Widget</string>
<key>CFBundleExecutable</key><string>TrackpadVisual</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>es</string></array>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 main.swift -o "$A/Contents/MacOS/TrackpadVisual"
codesign --force --sign - "$A"
