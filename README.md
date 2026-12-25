<div align="center">
  <img src="macos/Resources/AppIcon.png" alt="FAME OneWire App Icon" width="112" />
  <h1>FAME OneWire</h1>
  <p><strong>Cross-platform desktop suite by FAME Lab for the DS9490R# 1-Wire USB adapter and Thermochron / Hygrochron iButton data loggers on macOS and Windows.</strong></p>

  <p>
    <a href="https://github.com/geogkikas/FAME-OneWire/actions/workflows/ci-macos.yml"><img src="https://github.com/geogkikas/FAME-OneWire/actions/workflows/ci-macos.yml/badge.svg" alt="CI — macOS" /></a>
    <a href="https://github.com/geogkikas/FAME-OneWire/actions/workflows/ci-windows.yml"><img src="https://github.com/geogkikas/FAME-OneWire/actions/workflows/ci-windows.yml/badge.svg" alt="CI — Windows" /></a>
    <img src="https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon)-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon" />
    <img src="https://img.shields.io/badge/Windows-10%2F11%20(x64)-0078D4?style=flat-square&logo=windows&logoColor=white" alt="Windows 10/11 x64" />
    <img src="https://img.shields.io/badge/hardware-DS1923%20%7C%20DS1922%20%7C%20DS1921%20%7C%20DS1925%20%2B%20DS9490R%23-2563EB?style=flat-square" alt="DS1923 | DS1922 | DS1921 | DS1925 + DS9490R#" />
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
- **1-Click In-App Auto-Updates:** Silently checks GitHub Releases on startup and installs new versions with **SHA-256 verification** and automatic restart on both macOS and Windows.
- **Native Per-Platform Transport:** Uses `libusb-1.0` directly on macOS and Analog Devices / Maxim's official `IBFS64.dll` (TMEX) driver on Windows so it coexists cleanly with the original Windows OneWireViewer.

## Platforms & Installation

Prebuilt binaries for both **macOS (arm64)** and **Windows (x64)** are published automatically to **[GitHub Releases](https://github.com/geogkikas/FAME-OneWire/releases)** on `vX.Y.Z` (unified), `macos-vX.Y.Z`, and `windows-vX.Y.Z` tags.

| Platform | Tech Stack | USB Driver | Guide |
| :--- | :--- | :--- | :--- |
| **macOS 14+ (Apple Silicon)** | Swift 6 + SwiftUI | `libusb-1.0` (bundled) | [macos/README.md](./macos/README.md) |
| **Windows 10 / 11 (x64)** | C# / .NET 10 LTS + Avalonia UI | Maxim `IBFS64.dll` (TMEX) | [windows/README.md](./windows/README.md) |

> [!TIP]
> **Windows Driver Coexistence:** Because the Windows edition uses Maxim's official `IBFS64.dll` API instead of WinUSB/libusb, you can keep **OneWireViewer** and **FAME OneWire** installed on the same PC with zero driver conflicts.

## Repository Structure

```text
FAME-OneWire/
├── macos/                     # Native macOS app (Swift 6 / SwiftUI / libusb-1.0)
│   ├── Package.swift
│   ├── Sources/               # CLibUSB, OneWireCore, OneWireProbe, OneWireViewerApp
│   ├── Tests/                 # 51 unit & driver tests (SimulatedThermochronTransport)
│   ├── Resources/             # AppIcon.icns / AppIcon.png
│   └── scripts/               # dev.sh & bundle_app.sh
├── windows/                   # Native Windows app (C# / .NET 10 LTS / Avalonia UI / TMEX)
│   ├── FAMEOneWire.sln
│   ├── src/                   # FAMEOneWire.Core & FAMEOneWire.App
│   └── tests/                 # xUnit core & driver tests
├── docs/                      # Architecture notes & official iButton/DS2490 datasheets
└── .github/workflows/         # ci-macos.yml, ci-windows.yml & release.yml
```

- **Protocol & Datasheets:** [docs/datasheets/README.md](./docs/datasheets/README.md) and [docs/datasheets/THERMOCHRON_FAMILY_MIGRATION.md](./docs/datasheets/THERMOCHRON_FAMILY_MIGRATION.md)
- **Architecture Notes:** [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md)

## Classic Edition

Need 1:1 parity with the original Windows 1-Wire Viewer tabs on macOS? **FAME Hygrochron Classic** is maintained on the [`classic` branch](https://github.com/geogkikas/FAME-OneWire/tree/classic) with a separate app name and bundle ID so both editions can be installed side-by-side in `/Applications`.
