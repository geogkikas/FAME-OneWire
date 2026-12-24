<div align="center">
  <img src="Resources/AppIcon.png" alt="FAME OneWire App Icon" width="112" />
  <h1>FAME OneWire</h1>
  <p><strong>Native Apple Silicon macOS app by FAME Lab for the DS9490R# 1-Wire USB adapter and Thermochron / Hygrochron iButton data loggers.</strong></p>

  <p>
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B%20(Apple%20Silicon)-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon" />
    <img src="https://img.shields.io/badge/hardware-DS1923%20%7C%20DS1922%20%7C%20DS1921%20%7C%20DS1925%20%2B%20DS9490R%23-2563EB?style=flat-square" alt="DS1923 | DS1922 | DS1921 | DS1925 + DS9490R#" />
    <img src="https://img.shields.io/badge/swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  </p>
</div>

---

## Supported Hardware

| Model | Family | Sensors | Resolution | Status |
| :--- | :---: | :--- | :--- | :--- |
| **DS1923** | `0x41` (`0x20`) | Temperature + Humidity | `0.5 / 0.0625 °C`, `0.6 / 0.04 %RH` | Supported |
| **DS1922L** | `0x41` (`0x40`) | Temperature | `0.5 / 0.0625 °C` | Supported |
| **DS1922T** | `0x41` (`0x60`) | Temperature | `0.5 / 0.0625 °C` | Supported |
| **DS1922E** | `0x41` (`0x80`) | Temperature | `0.5 / 0.0625 °C` | Supported |
| **DS1921G** | `0x21` | Temperature | `0.5 °C` (`-40` to `+85 °C`) | Supported |
| **DS1921H** | `0x21` | Temperature | `0.125 °C` (`+15` to `+46 °C`) | Supported |
| **DS1921Z** | `0x21` | Temperature | `0.125 °C` (`-5` to `+26 °C`) | Supported |
| **DS1925** | `0x53` | Temperature | `0.5 / 0.0625 °C` (122 KB) | Supported |

> [!IMPORTANT]
> Connect **1 iButton sensor at a time** on the **DS9490R#** probe. Multi-sensor simultaneous polling is untested.

## Key Features

- **1-Click Download & Restart:** Downloads all mission readings, writes and verifies CSV / `.xlsx` exports on disk, then clears memory, syncs the RTC, and starts the next mission.
- **Model-Aware Calibration & UI:** Automatically adapts KPIs, dual-axis charts, mission configuration, and exports for humidity-capable (`DS1923`) vs. temperature-only (`DS1922L/T/E`, `DS1921G/H/Z`, `DS1925`) loggers.
- **Full 4-Stage DS1923 Calibration:** Factory Page 18 coefficients, temperature-compensated humidity, saturation drift compensation, and `0–100 %RH` clamping with `QC_Flag` (`OK`, `CLAMPED_OVER_100`, `INVALID_BELOW_0`).
- **Excel Template Export (`.xlsx`):** Exports clean multi-sheet (`temperature`, `humidity`) or single-sheet (`temperature`) workbooks with real Excel date/time serials and metadata headers.
- **Hardware Clock Safety:** Automatically syncs the RTC on mission start (`CENT = 0` for 2000–2099) and halts the oscillator on stop to preserve battery life.
- **Built-in Updates:** Check for new releases via **FAME OneWire → Check for Updates…**.

## Installation

### Option 1: Prebuilt App via GitHub Releases (Recommended)

> [!NOTE]
> Every `v*` tag is automatically built, tested, and published as a `.zip` + `.sha256` by [GitHub Actions](.github/workflows/release.yml). No Xcode or Homebrew is required.

1. Download the latest `FAME-OneWire-v...-macOS-arm64.zip` from **Releases**.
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

1. Connect the **DS9490R#** USB adapter directly to your Mac (or a powered USB hub) and seat one supported iButton on the probe.
2. Review live KPIs, dual-axis charts, and inspector diagnostics (memory usage, resolution, battery estimate).
3. Use the command bar to **Download & Restart…**, configure a **New Mission…**, **Stop** logging, or **Export** CSV / `.xlsx` template files.

> [!TIP]
> **Sync Clock** and **Halt** are disabled during an active mission on Family `0x41` / `0x21` loggers to protect hardware timing and register integrity. See [docs/datasheets/THERMOCHRON_FAMILY_MIGRATION.md](docs/datasheets/THERMOCHRON_FAMILY_MIGRATION.md) and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for protocol and architecture details.

## Development

```text
Sources/
  CLibUSB/           # libusb-1.0 C module map
  OneWireCore/       # DS2490 USB transport, CRC/search, DS1923 & DS1921 drivers, calibration & exporters
  OneWireProbe/      # Read-only hardware diagnostic CLI
  OneWireViewerApp/  # SwiftUI macOS app, ViewModel, Charts & GitHub Releases update checker
Tests/
  OneWireCoreTests/  # Protocol, calibration, analytics, DS1921/DS1923 driver & CSV/XLSX export tests
scripts/
  dev.sh             # Local debug/watch/release runner
  bundle_app.sh      # Release build, dylib relinking, Info.plist, icon & ad-hoc codesign
```

Run the test suite locally (uses simulated transports — safe with live hardware connected):

```bash
swift test
```

For offline UI testing without physical hardware, run `./scripts/dev.sh` (Debug only) and toggle **Simulator** in the device popover to switch between all 8 simulated iButton models (`DS1923`, `DS1922L/T/E`, `DS1921G/H/Z`, `DS1925`).

## Troubleshooting

- **Adapter not detected:** Connect the DS9490R# directly to the Mac (avoid unpowered hubs) and ensure no other process (`FAME OneWire` or `OneWireProbe`) holds the USB interface.
- **Gatekeeper blocks launch:** Run `xattr -cr "/Applications/FAME OneWire.app"`.

## Classic Edition

Need 1:1 parity with the original Windows 1-Wire Viewer tabs? **FAME Hygrochron Classic** is maintained on the [`classic` branch](https://github.com/geogkikas/FAME-OneWire/tree/classic) with a separate app name and bundle ID so both editions can be installed side-by-side in `/Applications`.

## Windows Edition (`windows/`)

A matching **C# / .NET 8 + Avalonia UI** port lives in [`windows/`](./windows) and uses Analog Devices / Maxim's official **1-Wire TMEX driver (`IBFS64.dll`)** so it runs plug-and-play alongside the original Windows OneWireViewer with zero driver conflicts.

```bash
dotnet test windows/FAMEOneWire.sln
dotnet publish windows/src/FAMEOneWire.App/FAMEOneWire.App.csproj -c Release -r win-x64 --self-contained true
```
