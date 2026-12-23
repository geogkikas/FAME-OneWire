<div align="center">
  <img src="Resources/AppIcon.png" alt="FAME OneWire App Icon" width="112" />
  <h1>FAME OneWire</h1>
  <p><strong>Native Apple Silicon macOS app by FAME Lab for the DS9490R# 1-Wire USB adapter and Family 0x41 iButton loggers (DS1923, DS1922L, DS1922T, DS1922E).</strong></p>

  <p>
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B%20(Apple%20Silicon)-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon" />
    <img src="https://img.shields.io/badge/hardware-DS1923%20%2F%20DS1922%20%2B%20DS9490R%23-2563EB?style=flat-square" alt="DS1923 / DS1922 + DS9490R#" />
    <img src="https://img.shields.io/badge/swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  </p>
</div>

---

> [!IMPORTANT]
> **Supported Hardware & Scope**
> - **Verified & Supported:** **DS1923-F5# Hygrochron** and **DS1922L / DS1922T / DS1922E Thermochron** (family `0x41`) via the **DS9490R#** USB-to-1-Wire adapter, reading **1 iButton sensor at a time**.
> - **Other iButton Models (`DS1921`, `DS1925`, `DS199x`):** Currently **unsupported / untested** for mission logging, calibration, or clock control. Their ROM address is detected on the bus with read-only device info and an in-app warning banner.
> - **Multiple Simultaneous Sensors:** Untested — connect **1 sensor at a time** on the probe.

## Key Features

- **1-Click Download & Restart:** Downloads all mission readings, writes and verifies CSV files on disk, then clears memory, syncs the RTC, and starts the next mission.
- **Full 4-Stage DS1923 Calibration:** Factory Page 18 coefficients, temperature-compensated humidity, saturation drift compensation, and `0–100 %RH` clamping with `QC_Flag` (`OK`, `CLAMPED_OVER_100`, `INVALID_BELOW_0`).
- **Streamlined Researcher UX:** Single-page `#28282A` interface with interactive Temperature & Humidity charts, Rollover & Resolution badges, and Battery Health Estimate.
- **Study Presets & Live Calculator:** Quick sampling-rate chips (`30s`–`30m`), reusable presets, and real-time capacity/duration/end-date preview.
- **Hardware Clock Safety:** Automatically synchronizes the RTC on mission start (`CENT = 0` for 2000–2099) and halts the RTC on mission stop to preserve battery life.
- **Built-in Updates:** Check for new releases directly via **FAME OneWire → Check for Updates…**.

## Installation

### Option 1: Prebuilt App via GitHub Releases (Recommended)

> [!NOTE]
> Every `v*` tag is automatically built, tested, and published as a `.zip` + `.sha256` by [GitHub Actions](.github/workflows/release.yml). No Xcode or Homebrew is required.

1. Download the latest `FAME-OneWire-v...-macOS-arm64.zip` from **Releases**.
2. Unzip and move `FAME OneWire.app` into `/Applications`.
3. Clear the macOS quarantine attribute once in **Terminal** (the bundle is ad-hoc signed, with `libusb` bundled inside):
   ```bash
   xattr -cr "/Applications/FAME OneWire.app"
   ```
4. Launch from `/Applications` or Spotlight.

### Option 2: One-Command Source Install

Requires **macOS 14+ (Apple Silicon)**, **Xcode Command Line Tools** (`xcode-select --install`), and **[Homebrew](https://brew.sh)**. Temporary clones and build caches are removed automatically on exit.

<details>
<summary><strong>Build & Install FAME OneWire from Source</strong></summary>

```bash
(
  set -euo pipefail
  TMP_DIR="$(mktemp -d /tmp/fame-onewire.XXXXXX)"
  trap 'rm -rf "$TMP_DIR" /tmp/owv-build /tmp/clang-module-cache' EXIT
  brew list libusb >/dev/null 2>&1 || brew install libusb pkg-config
  git clone --depth 1 --branch main https://github.com/geogkikas/FAME-OneWire.git "$TMP_DIR/repo"
  cd "$TMP_DIR/repo"
  ./scripts/bundle_app.sh
  rm -rf "/Applications/FAME OneWire.app"
  cp -R "build/FAME OneWire.app" "/Applications/FAME OneWire.app"
  xattr -cr "/Applications/FAME OneWire.app"
  echo "Installed /Applications/FAME OneWire.app and cleaned up temporary files."
)
```

</details>

## Usage

1. Connect the **DS9490R#** USB adapter directly to your Mac (or a powered USB hub) and seat one **DS1923-F5#** iButton in the probe.
2. Select the device (`...41`) in the **Devices** sidebar.
3. Use the top Command Bar to **Download & Restart…**, configure a **New Mission…**, **Stop** logging, or **Export** `Temperature`, `Humidity`, or `Combined` CSVs (`yyyy-MM-dd HH:mm:ss`).

> [!TIP]
> **Sync Clock** and **Halt** are locked during an active mission because DS1923 register pages are hardware write-protected while logging (datasheet p. 28). See [docs/datasheets/DS1923_REGISTER_MAP.md](docs/datasheets/DS1923_REGISTER_MAP.md) for calibration formulas and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the module and concurrency blueprint.

## Development

```text
Sources/
  CLibUSB/           # libusb-1.0 C module map
  OneWireCore/       # DS2490 USB transport, 1-Wire CRC/search, DS1923 driver, calibration & CSV exporter
  OneWireProbe/      # Read-only hardware diagnostic CLI
  OneWireViewerApp/  # SwiftUI macOS app, ViewModel, Charts & GitHub Releases update checker
Tests/
  OneWireCoreTests/  # Protocol, calibration, analytics, driver & CSV export tests (SimulatedDS1923Transport)
scripts/
  bundle_app.sh      # Release build, dylib relinking, Info.plist, icon & ad-hoc codesign
```

Run the test suite locally (uses `SimulatedDS1923Transport` — safe with live hardware plugged in):

```bash
swift test
```

## Troubleshooting

- **Adapter not detected:** Connect the DS9490R# directly to the Mac (not an unpowered hub) and ensure no other process (`FAME Hygrochron` or `OneWireProbe`) is claiming the USB interface.
- **Gatekeeper blocks launch:** Run `xattr -cr "/Applications/FAME Hygrochron.app"`.

## Classic Edition

Need 1:1 parity with the original Windows 1-Wire Viewer tabs? **FAME Hygrochron Classic** is maintained on the [`classic` branch](https://github.com/geogkikas/FAME-Hygrochron/tree/classic) with a separate app name and bundle ID so both editions can be installed side-by-side in `/Applications`.
