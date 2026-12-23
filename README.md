# FAME Hygrochron (macOS)

Native Apple Silicon macOS applications by **FAME Lab** for the **DS9490R#** USB-to-1-Wire adapter and **DS1923-F5#** Hygrochron iButton.

---

## Supported Hardware & Limitations

- **Verified & Supported:** **DS1923-F5# Hygrochron** (family code `0x41`) using the **DS9490R#** USB-to-1-Wire adapter, reading **1 iButton sensor at a time**.
- **Other iButton Models (e.g., DS1921G/H/Z, DS1922L/T/E, DS1925, DS199x):** **Not supported / untested** for mission logging, calibration, or clock control. Their ROM address will still be detected on the bus (just like the adapter's internal `DS1990A` ID), and only basic read-only device info is shown — the app will not attempt to read or write mission registers on other device families.
- **Multiple Sensors Simultaneously:** Untested; connect **1 sensor at a time** on the probe.

---

## Which Version Should I Use?

Both editions have distinct app names, bundle IDs, and icons, so **you can even install both side-by-side in `/Applications`**:

| App | Branch & Release Tag | Icon | Who It Is For | Key Features |
| :--- | :--- | :--- | :--- | :--- |
| **FAME Hygrochron** *(Recommended)* | `main` (`v2.0.0`) | Titanium Silver | **All researchers & daily field/lab work** | Single-page Minimal UI (`#28282A` dark theme), 1-click **Download & Restart** (verifies CSVs on disk before clearing), Study Presets, quick sample rates (`30s`–`30m`), live capacity/duration/end-date calculator, interactive combined Temp & RH charts (zoom + hover crosshair), color-coded Rollover & Resolution badges, Battery Health Estimate, automatic clock sync on start, automatic clock halt on stop, full 4-stage RH calibration + `QC_Flag`, and **Check for Updates…** via GitHub Releases. |
| **FAME Hygrochron Classic** | `classic` (`v1.1.0-classic`) | Deep Cobalt | Users needing **exact Windows 1-Wire Viewer parity** or low-level tabs | All 8 original Windows tabs (*Description*, *Real-Time Temp*, *Real-Time Humidity*, *Clock*, *Memory*, *File*, *Password*, *Mission*) plus an optional Minimal Mode toggle. Includes all core hardware, calibration, clock-sync/halt, CSV fixes, and **Check for Updates…**. |

> **Recommendation:** Install **FAME Hygrochron (`main`)** unless you specifically need the low-level *Memory*, *File*, or *Password* tabs.

---

## Requirements

- Mac with **macOS 14 (Sonoma)** or newer (Apple Silicon)
- **DS9490R#** USB-to-1-Wire adapter (no separate kernel driver required)
- For building from source (Option 2 only):
  - **Xcode Command Line Tools**: `xcode-select --install`
  - **Homebrew**: [brew.sh](https://brew.sh)

---

## Option 1: Install Prebuilt App from GitHub Releases (Recommended — No Xcode Needed)

Every tagged release (`v*`) is automatically built by GitHub Actions (`.github/workflows/release.yml`):

1. Download the latest `.zip` from **GitHub Releases** (`FAME-Hygrochron-v...-macOS-arm64.zip` or `FAME-Hygrochron-Classic-v...-macOS-arm64.zip`).
2. Unzip and move the `.app` into `/Applications`.
3. Because the app is ad-hoc signed, macOS Gatekeeper may block the first launch. Run this once in **Terminal**:
   ```bash
   xattr -cr "/Applications/FAME Hygrochron.app"
   ```
   *(Or `xattr -cr "/Applications/FAME Hygrochron Classic.app"` for Classic.)*
4. Open the app from `/Applications` or Spotlight (`libusb` is bundled inside the app).
5. To check for newer releases later, click **FAME Hygrochron → Check for Updates…** in the macOS menu bar.

---

## Option 2: One-Command Install from Source (Builds, Installs to `/Applications`, and Cleans Up)

These commands install `libusb` if needed, clone only the selected branch into a temporary folder, build the `.app`, install it into `/Applications`, unblock Gatekeeper, and **automatically delete all temporary clones and build caches**.

### Install `FAME Hygrochron` (`main` — Recommended)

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

### Install `FAME Hygrochron Classic` (`classic`)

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

---

## Quick Usage Guide

### Connecting Hardware
1. Plug the **DS9490R#** USB adapter directly into your Mac (or a powered USB hub) and seat the **DS1923-F5#** iButton in the probe.
2. The device (`...41`) appears in the left **Devices** sidebar automatically.

### Daily Workflow (`FAME Hygrochron`)
- **Download & Restart…** (recommended between study legs): Downloads all readings, writes & verifies the selected CSVs (`TEMP`, `HUM`, `COMBINED`) on disk, and only then clears memory, syncs the clock, and starts the next mission.
- **New Mission…**: Choose a Study Preset or configure Sampling Rate (`30s`–`30m` quick chips or custom), Rollover, and Channel Resolutions (`11-bit` Temp / `12-bit` RH recommended). Capacity, max duration, and estimated end date update live.
- **Stop**: Stops the active mission and **automatically halts the RTC clock** to preserve battery life while the sensor is idle.
- **Clock Safety**:
  - Starting any mission **always synchronizes and wakes the DS1923 RTC** to Mac time automatically.
  - **Sync Clock** and **Halt** are automatically disabled while a mission is active because DS1923 register pages are hardware write-protected during logging (datasheet p. 28).
- **Export & Humidity Calibration**:
  - All 4 DS1923 humidity calibrations (*Factory Page 18*, *%RH Temperature Compensation*, *Saturation Drift Compensation*, *Limit 0–100%*) are enabled by default.
  - Readings `< 0 %RH` are exported as blank cells with `QC_Flag = INVALID_BELOW_0` rather than clamped to `0`.
  - See [docs/HUMIDITY_CALIBRATION_GUIDE.md](docs/HUMIDITY_CALIBRATION_GUIDE.md) for downstream analysis notes and legacy Windows CSV differences.

---

## Connection & Troubleshooting Notes

- **Single-process USB lock:** Only one app or terminal process can claim the **DS9490R#** USB interface at a time. Make sure no other instance is running in the background.
- **USB power:** If the adapter is not detected through an unpowered USB hub, connect it directly to the Mac or through a powered hub.
- **Gatekeeper warning:** If macOS says the app cannot be opened or is damaged, run `xattr -cr "/Applications/FAME Hygrochron.app"` (or `FAME Hygrochron Classic.app`).
