<div align="center">
  <img src="Resources/AppIcon.png" alt="FAME Hygrochron App Icon" width="112" />
  <h1>FAME Hygrochron</h1>
  <p><strong>Native Apple Silicon macOS applications by FAME Lab for the DS9490R# 1-Wire USB adapter and DS1923-F5# Hygrochron iButton.</strong></p>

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

## Editions

Both editions use separate app names, bundle identifiers, and icons, so **you can install both side-by-side in `/Applications`**:

| Edition | Branch & Tag | Icon | Best For | Highlights |
| :--- | :--- | :--- | :--- | :--- |
| **FAME Hygrochron** | `main` (`v2.0.0`) | Titanium Silver | **Daily research & field workflows** *(Recommended)* | Single-page `#28282A` Minimal UI, 1-click **Download & Restart** (verifies CSVs on disk before clearing), Study Presets, `30s`–`30m` quick rates, live capacity/duration calculator, interactive Temp & RH charts, Rollover & Resolution badges, Battery Health Estimate, auto clock sync on start, auto clock halt on stop, 4-stage RH calibration + `QC_Flag`, and **Check for Updates…** |
| **FAME Hygrochron Classic** | `classic` (`v1.1.0-classic`) | Deep Cobalt | **Exact Windows 1-Wire Viewer parity** | All 8 original Windows tabs (*Description*, *Real-Time Temp*, *Real-Time Humidity*, *Clock*, *Memory*, *File*, *Password*, *Mission*) plus Minimal Mode toggle, hardware/calibration/clock fixes, and **Check for Updates…** |

## Installation

### Option 1: Prebuilt App via GitHub Releases (Recommended)

> [!NOTE]
> Every `v*` tag is automatically built, tested, and published as a `.zip` + `.sha256` by [GitHub Actions](.github/workflows/release.yml). No Xcode or Homebrew is required.

1. Download the latest `.zip` from **Releases** (`FAME-Hygrochron-v...-macOS-arm64.zip` or `FAME-Hygrochron-Classic-v...-macOS-arm64.zip`).
2. Unzip and move the `.app` into `/Applications`.
3. Clear the macOS quarantine attribute once in **Terminal** (the bundle is ad-hoc signed, with `libusb` bundled inside):
   ```bash
   xattr -cr "/Applications/FAME Hygrochron.app"
   ```
4. Launch from `/Applications` or Spotlight. For future updates, use **FAME Hygrochron → Check for Updates…** in the menu bar.

### Option 2: One-Command Source Install (Builds, Installs & Cleans Up)

Requires **macOS 14+ (Apple Silicon)**, **Xcode Command Line Tools** (`xcode-select --install`), and **[Homebrew](https://brew.sh)**. Temporary clones and build caches are removed automatically on exit.

<details>
<summary><strong>Install FAME Hygrochron (<code>main</code> — Recommended)</strong></summary>

```bash
(
  set -euo pipefail
  TMP_DIR="$(mktemp -d /tmp/fame-hygrochron.XXXXXX)"
  trap 'rm -rf "$TMP_DIR" /tmp/owv-build /tmp/clang-module-cache' EXIT
  brew list libusb >/dev/null 2>&1 || brew install libusb pkg-config
  git clone --depth 1 --branch main https://github.com/geogkikas/OneWireViewer_MacOS.git "$TMP_DIR/repo"
  cd "$TMP_DIR/repo"
  ./scripts/bundle_app.sh
  rm -rf "/Applications/FAME Hygrochron.app"
  cp -R "build/FAME Hygrochron.app" "/Applications/FAME Hygrochron.app"
  xattr -cr "/Applications/FAME Hygrochron.app"
  echo "Installed /Applications/FAME Hygrochron.app and cleaned up temporary files."
)
```

</details>

<details>
<summary><strong>Install FAME Hygrochron Classic (<code>classic</code>)</strong></summary>

```bash
(
  set -euo pipefail
  TMP_DIR="$(mktemp -d /tmp/fame-hygrochron-classic.XXXXXX)"
  trap 'rm -rf "$TMP_DIR" /tmp/owv-build /tmp/clang-module-cache' EXIT
  brew list libusb >/dev/null 2>&1 || brew install libusb pkg-config
  git clone --depth 1 --branch classic https://github.com/geogkikas/OneWireViewer_MacOS.git "$TMP_DIR/repo"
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
3. Use the top Command Bar:
   - **Download & Restart…** — Downloads all readings, writes and verifies CSVs on disk, then clears memory, syncs the clock, and starts the next mission.
   - **New Mission…** — Pick a Study Preset or sampling rate (`30s`–`30m` quick chips), rollover, and channel resolutions (`11-bit` Temp / `12-bit` RH) with live capacity/end-date preview.
   - **Stop** — Stops logging and **automatically halts the RTC** to preserve battery life.
   - **Export** — Saves `Temperature`, `Humidity`, or `Combined` CSVs using `yyyy-MM-dd HH:mm:ss` timestamps, all 4 DS1923 humidity calibration stages enabled by default, and `QC_Flag` (`OK`, `CLAMPED_OVER_100`, or blank `INVALID_BELOW_0` for `< 0 %RH`).

> [!TIP]
> Starting any mission automatically wakes and synchronizes the DS1923 RTC to Mac time (with `CENT = 0` for 2000–2099). **Sync Clock** and **Halt** are locked during an active mission because DS1923 register pages are hardware write-protected while logging (datasheet p. 28).

See [docs/HUMIDITY_CALIBRATION_GUIDE.md](docs/HUMIDITY_CALIBRATION_GUIDE.md) for downstream data-analysis guidance and legacy Windows CSV differences, and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the module and concurrency blueprint.

## Architecture & Development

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

- **Adapter not detected:** Connect the DS9490R# directly to the Mac (not an unpowered hub) and ensure no other process (`FAME Hygrochron`, `FAME Hygrochron Classic`, or `OneWireProbe`) is claiming the USB interface.
- **Gatekeeper blocks launch:** Run `xattr -cr "/Applications/FAME Hygrochron.app"` (or `FAME Hygrochron Classic.app`).
