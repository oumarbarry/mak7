#!/bin/sh
# Builds "build/Mak 7.app".
set -e
cd "$(dirname "$0")"
swift build -c release
app="build/Mak 7.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/mak7 "$app/Contents/MacOS/mak7"
cp icon/Mak7.icns "$app/Contents/Resources/Mak7.icns"
version=$(sed -n 's/.*static let version = "\(.*\)"/\1/p' Sources/mak7/Options.swift)
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>mak7</string>
	<key>CFBundleIconFile</key><string>Mak7</string>
	<key>CFBundleIdentifier</key><string>io.github.oumarbarry.mak7</string>
	<key>CFBundleName</key><string>Mak 7</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$version</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>15.0</string>
	<key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"
