<div align="center">
  <img src="Resources/AppIcon.png" alt="FAME Hygrochron Classic App Icon" width="112" />
  <h1>FAME Hygrochron Classic</h1>
  <p><strong>Native Apple Silicon macOS app by FAME Lab for the DS9490R# 1-Wire USB adapter and DS1923-F5# Hygrochron iButton — with 1:1 Windows 1-Wire Viewer tab parity.</strong></p>

  <p>
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B%20(Apple%20Silicon)-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon" />
    <img src="https://img.shields.io/badge/hardware-DS1923--F5%23%20%2B%20DS9490R%23-2563EB?style=flat-square" alt="DS1923-F5# + DS9490R#" />
    <img src="https://img.shields.io/badge/swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  </p>
</div>

---

> [!IMPORTANT]
> **Supported Hardware & Scope**
> - **Verified & Supported:** **DS1923-F5# Hygrochron** (family `0x41`) via the **DS9490R#** USB-to-1-Wire adapter, reading **1 iButton sensor at a time**.
> - **Other iButton Models (`DS1921`, `DS1922`, `DS1925`, `DS199x`):** **Unsupported / untested** for mission logging, calibration, or clock control. Their ROM address is detected on the bus with read-only device info and an in-app warning banner.
> - **Multiple Simultaneous Sensors:** Untested — connect **1 sensor at a time** on the probe.

## Key Features

- **1:1 Windows 1-Wire Viewer Parity:** Includes all 8 original tabs (*Description*, *Real-Time Temp*, *Real-Time Humidity*, *Clock*, *Memory*, *File*, *Password*, and *Mission*) plus an optional **Minimal Mode** toggle.
- **Full 4-Stage DS1923 Calibration:** Factory Page 18 coefficients, temperature-compensated humidity, saturation drift compensation, and `0–100 %RH` clamping with `QC_Flag` (`OK`, `CLAMPED_OVER_100`, `INVALID_BELOW_0`).
- **Mission Logging & CSV Export:** Start/stop missions, inspect live gauges and interactive Temperature & Humidity charts, and export `Temperature`, `Humidity`, or `Combined` CSVs (`yyyy-MM-dd HH:mm:ss`).
- **Hardware Clock Safety:** Automatically synchronizes the RTC on mission start (`CENT = 0` for 2000–2099) and halts the RTC on mission stop to preserve battery life.
- **Low-Level Inspection Tools:** Browse raw memory pages, 1-Wire file system entries, and DS1923 password settings directly from dedicated tabs.
- **Built-in Updates:** Check for new releases directly via **FAME Hygrochron Classic → Check for Updates…**.

## Installation

### Option 1: Prebuilt App via GitHub Releases (Recommended)

> [!NOTE]
> Every `v*` tag is automatically built, tested, and published as a `.zip` + `.sha256` by [GitHub Actions](.github/workflows/release.yml). No Xcode or Homebrew is required.

1. Download the latest `FAME-Hygrochron-Classic-v...-macOS-arm64.zip` from **Releases**.
2. Unzip and move `FAME Hygrochron Classic.app` into `/Applications`.
3. Clear the macOS quarantine attribute once in **Terminal** (the bundle is ad-hoc signed, with `libusb` bundled inside):
   ```bash
   xattr -cr "/Applications/FAME Hygrochron Classic.app"
   ```
4. Launch from `/Applications` or Spotlight.

### Option 2: One-Command Source Install

Requires **macOS 14+ (Apple Silicon)**, **Xcode Command Line Tools** (`xcode-select --install`), and **[Homebrew](https://brew.sh)**. Temporary clones and build caches are removed automatically on exit.

<details>
<summary><strong>Build & Install FAME Hygrochron Classic from Source</strong></summary>

```bash
(
  set -euo pipefail
  TMP_DIR="$(mktemp -d /tmp/fame-hygrochron-classic.XXXXXX)"
  trap 'rm -rf "$TMP_DIR" /tmp/owv-build /tmp/clang-module-cache' EXIT
  brew list libusb >/dev/null 2>&1 || brew install libusb pkg-config
  git clone --depth 1 --branch classic https://github.com/geogkikas/FAME-Hygrochron.git "$TMP_DIR/repo"
  cd "$TMP_DIR/repo"
  ./scripts/bundle_app.sh
  rm -rf "/Applications/FAME Hygrochron Classic.app"
  cp -R "build/FAME Hygrochron Classic.app" "/Applications/FAME Hygrochron Classic.app"
  xattr -cr "/Applications/FAME Hygrochron Classic.app"
  echo "Installed /Applications/FAME Hygrochron Classic.app and cleaned up temporary files."
)
```

</details>

## Usage

1. Connect the **DS9490R#** USB adapter directly to your Mac (or a powered USB hub) and seat one **DS1923-F5#** iButton in the probe.
2. Select the device (`...41`) in the **Devices** sidebar.
3. Switch between the 8 tabs (or toggle **Minimal Mode**) to initialize or stop missions, monitor real-time readings, inspect clock/memory/files/passwords, or export `Temperature`, `Humidity`, or `Combined` CSVs (`yyyy-MM-dd HH:mm:ss`).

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
  OneWireCoreTests/  # Protocol, calibration, driver, filesystem & CSV export tests (SimulatedDS1923Transport)
scripts/
  bundle_app.sh      # Release build, dylib relinking, Info.plist, icon & ad-hoc codesign
```

Run the test suite locally (uses `SimulatedDS1923Transport` — safe with live hardware plugged in):

```bash
swift test
```

## Troubleshooting

- **Adapter not detected:** Connect the DS9490R# directly to the Mac (not an unpowered hub) and ensure no other process (`FAME Hygrochron Classic` or `OneWireProbe`) is claiming the USB interface.
- **Gatekeeper blocks launch:** Run `xattr -cr "/Applications/FAME Hygrochron Classic.app"`.

## Modern Edition

Looking for a streamlined single-page researcher workflow with **1-Click Download & Restart** and **Study Presets**? **FAME Hygrochron** is maintained on the [`main` branch](https://github.com/geogkikas/FAME-Hygrochron/tree/main) with a separate app name and bundle ID so both editions can be installed side-by-side in `/Applications`.
