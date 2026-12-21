# OneWireViewer for macOS — Implementation Plan

> **For agentic workers:** Follow TDD (`OneWireCoreTests` first, verify fail, implement, verify pass, commit). Never issue write/mission/clear commands to live connected hardware.

**Goal:** Build a native macOS SwiftUI + AppKit `.app` (`OneWireViewer`) with a direct `libusb` DS2490 driver replicating Windows 1-Wire Viewer for the DS1923-F5 Hygrochron, alongside organized manuals, official datasheets, and a migration guide.

**Spec:** `docs/superpowers/specs/2026-12-21-onewireviewer-macos-design.md`

## Tasks
1. **Git Init, Workspace Reorganization, Spec & Plan Docs** — Move existing manuals to `docs/manuals/`, create `docs/datasheets/`, `.gitignore`, spec, and plan.
2. **Official Datasheets & Migration Guide** — Download DS1923, DS2490, and DS9490R PDFs; write `DS1923_REGISTER_MAP.md`, `DS2490_USB_PROTOCOL.md`, and `docs/MIGRATION_GUIDE.md`.
3. **SwiftPM Package Scaffold** — `Package.swift`, `CLibUSB`, `OneWireCore`, `OneWireProbe`, `OneWireViewerApp`, `OneWireCoreTests`.
4. **`OneWireCore` Bus & Simulator (TDD)** — `OneWireCRC`, `ROMAddress`, `OneWireTransport`, `SimulatedDS1923Transport`.
5. **`OneWireCore` `DS2490USBTransport` (TDD)** — `DS2490Protocol` + `DS2490USBTransport` via `libusb`.
6. **`OneWireCore` `DS1923Calibration` & `DS1923Driver` (TDD)** — Exact datasheet calibration, status/clock/memory/mission read & control, 3-retry CRC page read + clean abort.
7. **`OneWireCore` `CSVExporter` (TDD)** — Exact Windows OneWireViewer CSV + optional Combined Temp & RH CSV.
8. **`OneWireViewerApp` & `.app` Bundler** — Full Windows OneWireViewer UI parity + `scripts/bundle_app.sh`.
9. **Read-Only Live Hardware Verification (`OneWireProbe`)** — Non-destructive live DS9490R# + DS1923-F5 verification.
