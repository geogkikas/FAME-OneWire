# OneWireViewer for macOS — Design Specification

**Date:** 2026-12-21
**Target Hardware:** DS9490R# USB-to-1-Wire Adapter (`0x04FA:0x2490`) + DS1923-F5# Hygrochron iButton (`0x41`)
**Target Platform:** macOS 14+ (Apple Silicon `arm64`)

## 1. Intent & Why
Replace Maxim/Analog Devices' Windows-only **1-Wire Viewer** on Apple Silicon macOS with a native, reliable desktop application that faithfully replicates the Windows workflow for reading, configuring, starting/stopping missions, and exporting data from **DS1923-F5 Hygrochron** iButtons via a **DS9490R#** USB adapter (one sensor at a time), while organizing the repository with official datasheets and a Windows-to-macOS migration guide.

## 2. Goals, Non-Goals & Anti-Goals
- **Goals:**
  - 1:1 functional and layout parity with Windows OneWireViewer for DS1923-F5 (`0x41`) and DS9490R# (`0x04FA:0x2490`).
  - Exact Maxim/Analog Devices DS1923 calibration math (factory calibration coefficients from Pages 18–19, Temperature-Compensated Humidity toggle, and Saturation Drift / 100%RH limit toggle).
  - Exact Windows OneWireViewer CSV export format by default (right-click on graph → `Save data to .csv file`), plus an optional **Combined Temp & RH CSV** export.
  - Zero silent data corruption: CRC-verified 32-byte page reads with automatic retry (up to 3 attempts) and clean abort on probe contact drop.
  - Clean project layout with official datasheets (DS1923, DS2490, DS9490R), Markdown register/protocol references, and a `MIGRATION_GUIDE.md`.
- **Non-Goals (V1):**
  - Hardware password management (Read/Full-Access passwords) and DS1921/DS1922 mission tabs.
  - Multi-sensor simultaneous batch programming.
- **Anti-Goals:**
  - Silently writing partial/corrupt CSVs when an iButton loses contact on the DS1402 Blue Dot receptor.
  - Overwriting an active mission without confirmation.
  - Requiring a background daemon (`owserver`) or manual terminal commands to use the app.

## 3. Approaches Considered & Selected
| Decision | Selected Approach | Alternatives Considered & Why Rejected |
|---|---|---|
| **Desktop App Stack** | **Native macOS Swift / SwiftUI + AppKit (`.app` bundle)** | *Python + PySide6:* heavier runtime packaging, less native macOS feel. *Electron/Tauri:* unnecessary web overhead for a hardware utility. |
| **DS9490R# USB Layer** | **Direct `libusb` DS2490 driver** (`libusb 1.0.30` via SwiftPM `CLibUSB`, bundled in `.app`) | *`owfs` (`owserver`):* requires managing a background daemon and obscures low-level DS1923 registers, RTC halt, alarming search, and raw calibration toggles. |

## 4. Architecture & Modules
- `Sources/CLibUSB/`: C system module wrapping `libusb-1.0`.
- `Sources/OneWireCore/`: Pure Swift hardware/protocol/math engine (`OneWireTransport`, `DS2490Protocol`, `DS2490USBTransport`, `SimulatedDS1923Transport`, `OneWireCRC`, `ROMAddress`, `DS1923Driver`, `DS1923Calibration`, `CSVExporter`).
- `Sources/OneWireProbe/`: Strictly read-only CLI probe for non-destructive live hardware verification.
- `Sources/OneWireViewerApp/`: SwiftUI + AppKit macOS app replicating Windows OneWireViewer (Device List + Search Modes, `Description`, `Real-Time Temp/Humidity`, `Clock`, `Memory`, `Mission` with `Status` / `Temperature Data Log` / `Humidity Data Log`, and `Initialize New Mission` modal).
- `scripts/bundle_app.sh`: Builds standalone `OneWireViewer.app` with bundled `libusb-1.0.0.dylib` and ad-hoc codesign.
