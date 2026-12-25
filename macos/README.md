<div align="center">
  <img src="Resources/AppIcon.png" alt="FAME OneWire macOS Icon" width="96" />
  <h1>FAME OneWire — macOS</h1>
  <p><strong>Native Apple Silicon SwiftUI application communicating directly with the DS9490R# USB adapter via <code>libusb-1.0</code>.</strong></p>

  <p>
    <a href="https://github.com/geogkikas/FAME-OneWire/actions/workflows/ci-macos.yml"><img src="https://github.com/geogkikas/FAME-OneWire/actions/workflows/ci-macos.yml/badge.svg" alt="CI — macOS" /></a>
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B%20(Apple%20Silicon)-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon" />
    <img src="https://img.shields.io/badge/swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  </p>
</div>

---

## Installation

### Option 1: Prebuilt App via GitHub Releases (Recommended)

> [!NOTE]
> Every `vX.Y.Z` or `macos-vX.Y.Z` tag is automatically built, tested, and published as a `.zip` + `.sha256` by [GitHub Actions](../.github/workflows/release.yml). No Xcode or Homebrew is required.

1. Download the latest `FAME-OneWire-v...-macOS-arm64.zip` from **[GitHub Releases](https://github.com/geogkikas/FAME-OneWire/releases)**.
2. Unzip and move `FAME OneWire.app` into `/Applications`.
3. Clear the macOS quarantine attribute once in **Terminal**:
   ```bash
   xattr -cr "/Applications/FAME OneWire.app"
   ```
4. Launch from `/Applications` or Spotlight. Existing presets and sensor aliases from `FAME Hygrochron` migrate automatically on first launch.

### Option 2: Build from Source

Requires **macOS 14+ (Apple Silicon)**, **Xcode Command Line Tools** (`xcode-select --install`), and **[Homebrew](https://brew.sh)**.

<details>
<summary><strong>One-Command Source Install</strong></summary>

```bash
(
  set -euo pipefail
  TMP_DIR="$(mktemp -d /tmp/fame-onewire.XXXXXX)"
  trap 'rm -rf "$TMP_DIR" /tmp/owv-build /tmp/clang-module-cache' EXIT
  brew list libusb >/dev/null 2>&1 || brew install libusb pkg-config
  git clone --depth 1 --branch main https://github.com/geogkikas/FAME-OneWire.git "$TMP_DIR/repo"
  cd "$TMP_DIR/repo/macos"
  ./scripts/bundle_app.sh
  rm -rf "/Applications/FAME OneWire.app"
  cp -R "build/FAME OneWire.app" "/Applications/FAME OneWire.app"
  xattr -cr "/Applications/FAME OneWire.app"
  echo "Installed /Applications/FAME OneWire.app and cleaned up temporary files."
)
```

</details>

## Usage

1. Connect the **DS9490R#** USB adapter directly to your Mac (or a powered USB hub) and seat one supported iButton on the probe.
2. Review live KPIs, dual-axis charts, and inspector diagnostics (memory usage, resolution, battery estimate).
3. Use the command bar to **Download & Restart…**, configure a **New Mission…**, **Stop** logging, or **Export** CSV / `.xlsx` template files.
4. Check for or install updates with 1 click via the top update banner or **FAME OneWire → Check for Updates…** (SHA-256 verified, clears quarantine, and restarts automatically).

> [!TIP]
> **Sync Clock** and **Halt** are disabled during an active mission on Family `0x41` / `0x21` loggers to protect hardware timing and register integrity.

## Development

```text
macos/
├── Package.swift
├── Sources/
│   ├── CLibUSB/           # libusb-1.0 C module map
│   ├── OneWireCore/       # DS2490 USB transport, CRC/search, DS1923/DS1921/DS1925 drivers, calibration & exporters
│   ├── OneWireProbe/      # Read-only hardware diagnostic CLI
│   └── OneWireViewerApp/  # SwiftUI macOS app, ViewModel, Charts & GitHub Releases update checker
├── Tests/
│   └── OneWireCoreTests/  # 51 protocol, calibration, analytics, driver & CSV/XLSX export tests
├── Resources/             # AppIcon.icns & AppIcon.png
└── scripts/
    ├── dev.sh             # Local debug / watch / release runner
    └── bundle_app.sh      # Release build (supports APP_VERSION override), dylib relinking, Info.plist, icon & ad-hoc codesign
```

Run the unit test suite from `macos/` (uses simulated transports — safe with live hardware connected):

```bash
cd macos
swift test
```

Run locally with auto-rebuild on save, or build and install the release bundle:

```bash
cd macos
./scripts/dev.sh --watch          # Debug dev bundle with hot reload
./scripts/dev.sh -r --install     # Build Release .app and install to /Applications
```

> [!NOTE]
> Debug builds include a **Simulator** toggle in the device popover to switch between all 8 simulated iButton models (`DS1923`, `DS1922L/T/E`, `DS1921G/H/Z`, `DS1925`) without physical hardware. Release builds strip all simulator UI.

## Troubleshooting

- **Adapter not detected:** Connect the DS9490R# directly to the Mac (avoid unpowered hubs) and ensure no other process (`FAME OneWire` or `OneWireProbe`) holds the USB interface.
- **Gatekeeper blocks launch:** Run `xattr -cr "/Applications/FAME OneWire.app"`.
