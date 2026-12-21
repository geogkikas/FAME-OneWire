# OneWireViewer macOS — Researcher UI/UX Design (`feature/researcher-ux`)

**Date:** 2026-12-21  
**Baseline Tag:** `v1.0-classic` (on `main`)  
**Branch:** `feature/researcher-ux`

## 1. Goals
Build on top of the verified `OneWireCore` engine and `v1.0-classic` parity baseline to deliver a modern, native macOS researcher experience following Apple HIG principles:
- **1-Click Turnaround (`Download & Restart Mission`):** Download mission data, export and verify CSV files on disk, sync clock, and start the next mission safely (never erasing the iButton if disk write or verification fails).
- **Study Presets & Live Capacity/Duration Calculator:** Save and apply reusable mission configurations (`ISMED-CLIM Standard`, `High-Res Short`, `Long-Term 8-Bit`, or custom) with live calculation of `Max Samples`, `Duration` (days/hours/minutes), and `Estimated End Date`.
- **Interactive Plots & Instant QC:** Combined Temperature + Humidity view, synchronized hover crosshair & tooltip, time-window zoom (`All`, `7d`, `24h`, `6h`), KPI summary cards (`Min / Mean / Max`), and automatic QC alerts (`< 0 %RH`, `> 100 %RH`, rollover, clock drift).
- **Honest DS1923 Battery Health Estimate:** Estimate battery wear from the hardware `Total Device Samples` counter (`0x0223..0x0225`) against datasheet lifetime budgets (`500,000` Temp+RH / `1,000,000` 8-bit Temp-only), with a clear caveat that age and temperature also affect lithium cell life, plus an idle-clock battery-saving hint when `EOSC=1` and no mission is active.
- **Classic / Minimal Mode Toggle Preserved:** Keep the `Classic | Minimal` switcher in the toolbar and `View -> Minimal Mode` (`⇧⌘M`).

## 2. Architecture
- **`OneWireCore`:** Remains pure Swift + `libusb` with zero UI dependencies. Adds `DS1923Analytics.swift` (`DS1923BatteryEstimate`, `DS1923MissionSummary`, `DS1923MissionConfig` duration helpers, `DS1923StudyPreset`), `Codable` conformance on `DS1923Resolution` and `DS1923MissionConfig`, and `CSVExporter.suggestedStudyFilename(...)`.
- **`OneWireViewerApp`:** Upgrades `OneWireViewModel`, `MissionTabView`, `MissionChartView`, `InitializeNewMissionSheet`, `MainWindowView`, `DeviceListSidebar`, and adds `DownloadAndRestartSheet`.
