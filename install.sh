#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="HardwareMonitor"
PROJECT_DIR="$SCRIPT_DIR"
BUILD_DIR="$PROJECT_DIR/.build/release"
APP_BUNDLE="$SCRIPT_DIR/$APP_NAME.app"
INSTALL_PATH="$HOME/Applications/$APP_NAME.app"
PLIST_PATH="$HOME/Library/LaunchAgents/com.devminsang.hardwaremonitor.plist"

echo "=== Hardware Monitor Build & Install ==="

# 1. Check Swift
if ! command -v swift &>/dev/null; then
    echo "Error: Swift not found."
    echo "Install Xcode Command Line Tools: xcode-select --install"
    exit 1
fi

# 2. Build
echo "[1/4] Building (release)..."
cd "$PROJECT_DIR"
swift build -c release
echo "  Done."

# 3. Create .app bundle
echo "[2/4] Creating .app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/"

cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>HardwareMonitor</string>
    <key>CFBundleIdentifier</key>
    <string>com.devminsang.hardwaremonitor</string>
    <key>CFBundleName</key>
    <string>Hardware Monitor</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "  App bundle: $APP_BUNDLE"

# 4. Install to ~/Applications
echo "[3/4] Installing to ~/Applications..."
mkdir -p "$HOME/Applications"
rm -rf "$INSTALL_PATH"
cp -r "$APP_BUNDLE" "$INSTALL_PATH"
echo "  Installed: $INSTALL_PATH"

# 5. Register LaunchAgent (auto-start on login)
echo "[4/4] Registering LaunchAgent..."
mkdir -p "$HOME/Library/LaunchAgents"

cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.devminsang.hardwaremonitor</string>
    <key>ProgramArguments</key>
    <array>
        <string>$INSTALL_PATH/Contents/MacOS/$APP_NAME</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
PLIST

launchctl unload "$PLIST_PATH" 2>/dev/null || true
launchctl load "$PLIST_PATH"
echo "  Registered."

echo ""
echo "=== Installation Complete ==="
echo "Hardware Monitor is now running in the menu bar."
echo "It starts automatically on login."
echo ""
echo "To stop:      launchctl unload \"$PLIST_PATH\""
echo "To uninstall: rm -rf \"$INSTALL_PATH\" \"$PLIST_PATH\""
