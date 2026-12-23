# Architecture Blueprint — FAME Hygrochron

This document describes the architecture, module boundaries, concurrency model, hardware safety invariants, and build/release pipeline of **FAME Hygrochron** (`OneWireViewer_MacOS`).

## 1. System Overview

FAME Hygrochron is a native macOS Swift 6 / SwiftUI application (`macOS 14+`) that communicates directly with Maxim/Analog **DS9490R#** (`DS2490` USB-to-1-Wire bridge) adapters via `libusb-1.0` to read, configure, calibrate, and export data from **DS1923-F5#** Hygrochron iButtons.

The repository maintains two parallel editions built from the same core architecture:

| Branch | App Name | Bundle ID | UI Focus |
|---|---|---|---|
| `main` (`v2.x`) | **FAME Hygrochron** | `gr.famelab.hygrochron` | Streamlined Researcher UX (merged Mission/Clock, presets, QC flags) |
| `classic` (`v1.x-classic`) | **FAME Hygrochron Classic** | `gr.famelab.hygrochron.classic` | 1:1 Windows OneWireViewer tab & workflow parity |

## 2. Package & Module Topology

```mermaid
flowchart TB
    subgraph App["OneWireViewerApp (SwiftUI, @MainActor)"]
        Views["Views/* (MainWindowView, MissionTabView, MissionChartView, Sheets)"]
        VM["OneWireViewModel (@Observable, @MainActor)"]
        Updater["UpdateChecker (GitHub Releases API)"]
        Views --> VM
        Views --> Updater
    end

    subgraph CLI["OneWireProbe (CLI)"]
        ProbeMain["main.swift (read-only bus & DS1923 diagnostics)"]
    end

    subgraph Core["OneWireCore (Swift 6 Library)"]
        Driver["DS1923Driver / DS1923Models / DS1923Analytics / DS1923Password"]
        Math["DS1923Calibration (4-stage RH & Temp formulas)"]
        Export["CSVExporter (ISO timestamps + QC_Flag)"]
        Bus["OneWireCRC / ROMAddress / OneWireFileSystem"]
        TransportProto["OneWireTransport protocol"]
        USB["DS2490USBTransport / DS2490Protocol"]
        Sim["SimulatedDS1923Transport"]

        Driver --> Math
        Driver --> Bus
        Driver --> TransportProto
        USB -.->|implements| TransportProto
        Sim -.->|implements| TransportProto
    end

    subgraph Sys["CLibUSB (System Library)"]
        LibUSB["libusb-1.0"]
    end

    VM --> Driver
    VM --> Export
    VM --> USB
    VM --> Sim
    ProbeMain --> Driver
    ProbeMain --> USB
    USB --> LibUSB
```

### Target Boundaries (`Package.swift`)

1. **`CLibUSB`** (`Sources/CLibUSB/`): `pkgConfig: "libusb-1.0"` system library wrapper exposing `libusb` C symbols to Swift.
2. **`OneWireCore`** (`Sources/OneWireCore/`): Pure Swift 6 domain and protocol library with no SwiftUI/AppKit dependency.
   - `Bus/`: 1-Wire CRC-8/CRC-16 verification (`OneWireCRC.swift`) and 64-bit ROM address parsing (`ROMAddress.swift`).
   - `Transport/`: `OneWireTransport` abstraction separating `DS2490USBTransport` (real USB hardware via `DS2490Protocol`) from `SimulatedDS1923Transport` (deterministic in-memory simulator for tests and offline UI development).
   - `Devices/`: `DS1923Driver` (register/page reads, mission start/stop/clear, RTC sync/halt, CRC-16 log page verification), `DS1923Models`, `DS1923Analytics` (capacity, duration, battery estimate), and `DS1923Password`.
   - `Math/`: `DS1923Calibration` implementing all 4 DS1923 datasheet calibration stages (factory page 18 coefficients, temperature-compensated humidity, saturation drift compensation, and `0–100 %RH` clamping).
   - `Export/`: `CSVExporter` producing `yyyy-MM-dd HH:mm:ss` CSV files with metadata headers and `QC_Flag` (`OK`, `CLAMPED_OVER_100`, `INVALID_BELOW_0`).
   - `FileSystem/`: `OneWireFileSystem` for 1-Wire memory/file inspection.
3. **`OneWireProbe`** (`Sources/OneWireProbe/`): Read-only diagnostic CLI tool for inspecting attached DS9490R# adapters and DS1923 devices.
4. **`OneWireViewerApp`** (`Sources/OneWireViewerApp/`): Native macOS SwiftUI application (`@main OneWireViewerApp`).
5. **`OneWireCoreTests`** (`Tests/OneWireCoreTests/`): Swift Testing / XCTest suite running exclusively against `SimulatedDS1923Transport`.

## 3. Concurrency & State Model

- **Swift 6 Language Mode** (`swift-tools-version: 6.0`): Strict concurrency checking is enabled across all targets.
- **UI & ViewModel Isolation**: `OneWireViewModel` uses `@Observable` and `@MainActor` isolation so SwiftUI views (`MainWindowView`, `MissionTabView`, `ClockTabView`, etc.) observe granular state changes without manual `ObservableObject` boilerplate.
- **Transport Serialization**: USB control and bulk transfers on `DS2490USBTransport` are serialized so 1-Wire reset, ROM match, and page reads never interleave on the shared physical bus.
- **Background Polling & Cancellation**: Periodic bus polling and RTC clock ticks are structured `Task` loops that respect cancellation and pause automatically during active mission downloads or writes.

## 4. Hardware & Data Safety Invariants

1. **Test Isolation**: Unit tests must only use `SimulatedDS1923Transport` so connected physical DS1923 missions are never overwritten or cleared.
2. **Download-Before-Clear**: **Download & Restart…** writes and verifies CSV files on disk before issuing any memory-clear or new-mission commands to the iButton.
3. **Mission Write Protection**: While a mission is active, `Sync Clock` and `Halt Clock` are disabled in the UI, matching DS1923 hardware write-protection on register pages (datasheet p. 28).
4. **RTC Battery Preservation & Century Bit**: Stopping a mission automatically halts the RTC (`EOSC` bit), and starting any mission automatically wakes and synchronizes the RTC to Mac local time with `CENT = 0` (2000–2099).

## 5. Build, Packaging & Release Pipeline

- **Local Packaging**: `scripts/bundle_app.sh` builds the `OneWireViewer` release binary, creates the `.app` bundle (`build/FAME Hygrochron.app` or `build/FAME Hygrochron Classic.app`), copies `Resources/AppIcon.icns`, embeds `libusb-1.0.0.dylib`, and fixes `@executable_path/../Frameworks` install names via `install_name_tool` + ad-hoc `codesign`.
- **Automated Releases**: `.github/workflows/release.yml` builds universal/native `.app.zip` artifacts on tagged releases (`v*` on `main`, `v*-classic` on `classic`) and publishes them to GitHub Releases, which `UpdateChecker` queries at runtime.
