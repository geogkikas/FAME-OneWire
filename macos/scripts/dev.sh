#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRATCH_PATH="${SCRATCH_PATH:-/tmp/owv-dev-build}"
PRODUCT_NAME="OneWireViewer"

DEV_APP_NAME="FAME OneWire Dev"
DEV_APP_BUNDLE="$ROOT_DIR/build/$DEV_APP_NAME.app"
DEV_BUNDLE_ID="gr.famelab.onewire.dev"

RELEASE_APP_NAME="FAME OneWire"
RELEASE_EXECUTABLE="FAMEOneWire"
RELEASE_BUILD_BUNDLE="$ROOT_DIR/build/$RELEASE_APP_NAME.app"
APPLICATIONS_BUNDLE="/Applications/$RELEASE_APP_NAME.app"

RELEASE_MODE=false
INSTALL_MODE=false
WATCH_MODE=false
APP_PID=""

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Build and run FAME OneWire locally.
By default, runs a fast incremental debug dev bundle (build/FAME OneWire Dev.app).

Options:
  -w, --watch             Watch Sources/ (*.swift) and Package.swift for changes,
                          rebuild, and relaunch automatically on save.
  -r, --release, --prod   Build and run the full production release .app bundle
                          via scripts/bundle_app.sh (build/FAME OneWire.app).
      --install           (With --release) Also install to /Applications and clear
                          quarantine attributes before launching.
  -h, --help              Show this help message and exit.

Examples:
  ./scripts/dev.sh                  # Fast local debug run
  ./scripts/dev.sh --watch          # Dev mode with auto-rebuild & relaunch on save
  ./scripts/dev.sh --release        # Build & run full release bundle (build/FAME OneWire.app)
  ./scripts/dev.sh -r --install     # Build release bundle, install to /Applications & launch
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -w|--watch)
            WATCH_MODE=true
            shift
            ;;
        -r|--release|--prod)
            RELEASE_MODE=true
            shift
            ;;
        --install)
            INSTALL_MODE=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if [[ "$INSTALL_MODE" == true && "$RELEASE_MODE" == false ]]; then
    echo "Note: --install implies --release."
    RELEASE_MODE=true
fi

stop_app() {
    if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" 2>/dev/null; then
        kill -TERM "$APP_PID" 2>/dev/null || true
        # Wait up to ~2s so libusb releases the DS9490R# USB interface cleanly
        for _ in {1..20}; do
            if ! kill -0 "$APP_PID" 2>/dev/null; then
                break
            fi
            sleep 0.1
        done
        if kill -0 "$APP_PID" 2>/dev/null; then
            kill -KILL "$APP_PID" 2>/dev/null || true
        fi
        wait "$APP_PID" 2>/dev/null || true
    fi
    APP_PID=""
}

cleanup() {
    stop_app
}
trap cleanup EXIT INT TERM

build_and_prepare() {
    if [[ "$RELEASE_MODE" == true ]]; then
        echo "==> Building production release bundle via scripts/bundle_app.sh..."
        "$ROOT_DIR/scripts/bundle_app.sh"
        if [[ "$INSTALL_MODE" == true ]]; then
            echo "==> Installing to $APPLICATIONS_BUNDLE..."
            rm -rf "$APPLICATIONS_BUNDLE"
            cp -R "$RELEASE_BUILD_BUNDLE" "$APPLICATIONS_BUNDLE"
            xattr -cr "$APPLICATIONS_BUNDLE"
        fi
        return 0
    fi

    echo "==> Building $PRODUCT_NAME (debug)..."
    TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift build \
        -c debug \
        --disable-sandbox \
        --scratch-path "$SCRATCH_PATH" \
        --product "$PRODUCT_NAME" \
        --package-path "$ROOT_DIR"

    local bin_path="$SCRATCH_PATH/debug/$PRODUCT_NAME"
    if [[ ! -f "$bin_path" ]]; then
        echo "Error: binary not found at $bin_path" >&2
        return 1
    fi

    mkdir -p "$DEV_APP_BUNDLE/Contents/MacOS"
    mkdir -p "$DEV_APP_BUNDLE/Contents/Resources"

    cp "$bin_path" "$DEV_APP_BUNDLE/Contents/MacOS/$PRODUCT_NAME"

    if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
        cp "$ROOT_DIR/Resources/AppIcon.icns" "$DEV_APP_BUNDLE/Contents/Resources/AppIcon.icns"
    fi
    for img in empty_no_adapter_base.jpg empty_no_adapter_dongle.png empty_no_adapter_laptop_overlay.png empty_place_ibutton_base.jpg empty_place_ibutton_can.png; do
        if [[ -f "$ROOT_DIR/Resources/$img" ]]; then
            cp "$ROOT_DIR/Resources/$img" "$DEV_APP_BUNDLE/Contents/Resources/$img"
        fi
    done

    cat > "$DEV_APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$DEV_APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$PRODUCT_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$DEV_BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$DEV_APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>dev</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

    SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || echo 14.0)"
    if command -v vtool >/dev/null 2>&1; then
        vtool -set-build-version macos 14.0 "$SDK_VERSION" -replace \
            -output "$DEV_APP_BUNDLE/Contents/MacOS/$PRODUCT_NAME" \
            "$DEV_APP_BUNDLE/Contents/MacOS/$PRODUCT_NAME" >/dev/null 2>&1 || true
    fi

    codesign --force --sign - "$DEV_APP_BUNDLE" >/dev/null 2>&1 || true
}

launch_app() {
    if [[ "$RELEASE_MODE" == true ]]; then
        local target_bundle="$RELEASE_BUILD_BUNDLE"
        if [[ "$INSTALL_MODE" == true ]]; then
            target_bundle="$APPLICATIONS_BUNDLE"
        fi
        echo "==> Launching $RELEASE_APP_NAME (Release: $target_bundle)..."
        "$target_bundle/Contents/MacOS/$RELEASE_EXECUTABLE" &
        APP_PID=$!
    else
        echo "==> Launching $DEV_APP_NAME (Dev)..."
        "$DEV_APP_BUNDLE/Contents/MacOS/$PRODUCT_NAME" &
        APP_PID=$!
    fi
}

compute_fingerprint() {
    {
        find "$ROOT_DIR/Sources" -type f -name '*.swift' -exec stat -f '%m %N' {} +
        stat -f '%m %N' "$ROOT_DIR/Package.swift"
    } | sort | shasum | awk '{print $1}'
}

build_and_prepare
launch_app

if [[ "$WATCH_MODE" == false ]]; then
    wait "$APP_PID"
    APP_PID=""
    exit 0
fi

echo "==> Watching Sources/ and Package.swift for changes (Ctrl+C to stop)..."
LAST_FP="$(compute_fingerprint)"

while true; do
    sleep 0.8
    CURRENT_FP="$(compute_fingerprint)"
    if [[ "$CURRENT_FP" != "$LAST_FP" ]]; then
        LAST_FP="$CURRENT_FP"
        echo ""
        echo "==> Change detected, rebuilding..."
        if build_and_prepare; then
            stop_app
            launch_app
            echo "==> Reloaded. Watching for changes..."
        else
            echo "==> Build failed. Keeping running app alive; waiting for next save..."
        fi
    fi
done
