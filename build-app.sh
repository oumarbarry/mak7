#!/bin/sh
# Builds "build/Mac 7.app".
set -e
cd "$(dirname "$0")"
swift build -c release
app="build/Mac 7.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/mac7 "$app/Contents/MacOS/mac7"
cp icon/Mac7.icns "$app/Contents/Resources/Mac7.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>mac7</string>
	<key>CFBundleIconFile</key><string>Mac7</string>
	<key>CFBundleIdentifier</key><string>io.github.oumarbarry.mac7</string>
	<key>CFBundleName</key><string>Mac 7</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>0.1</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>15.0</string>
	<key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"
