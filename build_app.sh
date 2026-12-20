#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/.build/release"
APP_DIR="$PROJECT_DIR/build/OpenFanControl.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Building Open Fan Control (SwiftUI app)..."
cd "$PROJECT_DIR"
swift build -c release

echo "==> Building smc-helper (privileged SMC writer)..."
swiftc -O -framework IOKit "$PROJECT_DIR/Sources/SMCHelper/main.swift" -o "$PROJECT_DIR/.build/smc-helper"

echo "==> Assembling OpenFanControl.app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BUILD_DIR/OpenFanControl" "$MACOS_DIR/OpenFanControl"
cp "$PROJECT_DIR/.build/smc-helper" "$MACOS_DIR/smc-helper"
chmod +x "$MACOS_DIR/OpenFanControl" "$MACOS_DIR/smc-helper"

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>OpenFanControl</string>
    <key>CFBundleDisplayName</key>
    <string>Open Fan Control</string>
    <key>CFBundleIdentifier</key>
    <string>org.openfancontrol.app</string>
    <key>CFBundleVersion</key>
    <string>4</string>
    <key>CFBundleShortVersionString</key>
    <string>1.2.1</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>OpenFanControl</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> Generating AppIcon.icns..."
swift "$PROJECT_DIR/generate_icon.swift" "$PROJECT_DIR/.build"
iconutil -c icns "$PROJECT_DIR/.build/AppIcon.iconset" -o "$RESOURCES_DIR/AppIcon.icns"

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "$APP_DIR"

echo "==> Done! Built: $APP_DIR"
