#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRATCH_PATH="${SCRATCH_PATH:-/tmp/owv-build}"
PRODUCT_NAME="OneWireViewer"
APP_NAME="FAME OneWire"
EXECUTABLE_NAME="FAMEOneWire"
BUNDLE_ID="gr.famelab.onewire"
VERSION="${APP_VERSION:-2.0.0}"
BUILD_NUMBER="200"
APP_BUNDLE="$ROOT_DIR/build/$APP_NAME.app"
LIBUSB_DYLIB="/opt/homebrew/opt/libusb/lib/libusb-1.0.0.dylib"

echo "==> Building release binary ($APP_NAME)..."
TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift build \
    -c release \
    --disable-sandbox \
    --scratch-path "$SCRATCH_PATH" \
    --product "$PRODUCT_NAME" \
    --package-path "$ROOT_DIR"

BIN_PATH="$SCRATCH_PATH/release/$PRODUCT_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: release binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Frameworks"
mkdir -p "$APP_BUNDLE/Contents/Resources"

if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
for img in empty_no_adapter_base.jpg empty_no_adapter_dongle.png empty_no_adapter_laptop_overlay.png empty_place_ibutton_base.jpg empty_place_ibutton_can.png; do
    if [[ -f "$ROOT_DIR/Resources/$img" ]]; then
        cp "$ROOT_DIR/Resources/$img" "$APP_BUNDLE/Contents/Resources/$img"
    fi
done

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
cp "$LIBUSB_DYLIB" "$APP_BUNDLE/Contents/Frameworks/libusb-1.0.0.dylib"
chmod 755 "$APP_BUNDLE/Contents/Frameworks/libusb-1.0.0.dylib"

install_name_tool -change \
    "$LIBUSB_DYLIB" \
    "@executable_path/../Frameworks/libusb-1.0.0.dylib" \
    "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$EXECUTABLE_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

# Stamp the host macOS SDK version while keeping minos 14.0 so macOS 26/27 activates
# native Liquid Glass toolbar pills instead of macOS 14 compatibility rendering.
SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || echo 14.0)"
if command -v vtool >/dev/null 2>&1; then
    vtool -set-build-version macos 14.0 "$SDK_VERSION" -replace \
        -output "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME" \
        "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
fi

echo "==> Signing $APP_BUNDLE (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Verifying bundled dylib linkage..."
otool -L "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
echo "Done: $APP_BUNDLE"
