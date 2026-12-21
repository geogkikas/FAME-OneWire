# Migration Guide: Windows 1-Wire Viewer → OneWireViewer for macOS

This guide helps you move your **DS9490R# + DS1923-F5# Hygrochron** workflow from Windows **OneWireViewer.exe** to the native Apple Silicon macOS **OneWireViewer** app.

---

## 1. Hardware & Driver Setup on macOS
| Component | Windows | macOS (`OneWireViewer`) |
|---|---|---|
| **USB Adapter** | DS9490R# (`IBFS32/64.dll` Maxim driver) | DS9490R# via bundled **`libusb 1.0`** (user-space, no kernel extension or `owserver` daemon needed) |
| **Probe Cable** | DS1402D-DR8 Blue Dot Receptor (RJ11 → DS9490R#) | Same DS1402D-DR8 Blue Dot Receptor |
| **First-Time Setup** | Port selection wizard (`DS9490 USB` / Port `1`) | Automatic detection (`DS9490 USB1` appears automatically when plugged in) |

> **Note:** On macOS, simply plug the DS9490R# into a USB-C/USB-A adapter and launch `OneWireViewer.app`. No driver installer or background service is required.

---

## 2. UI Mapping (Windows → macOS)
| Windows 1-Wire Viewer | macOS `OneWireViewer` |
|---|---|
| **Section A — Device List** (shows `81` adapter ID + `41` DS1923) | **Left Sidebar — Device List** + `N Devices  DS9490 USB1` footer |
| **1-Wire Search Mode** (`Normal`, `Alarming`, `Chain Mode`, `Pause`) | **1-Wire Search Mode** radio group at bottom of left sidebar |
| **Section B — Tabs** (`Description`, `Real-Time`, `Clock`, `Memory`, `Mission`) | **Right Pane Tabs** with identical names and controls |
| **Section C — Mission Controls** (`Refresh`, `Start New Mission`, `Disable Mission`, `°C/°F`, `Temp Comp RH`, `Limit Sat Drift 100%RH`) | **Mission Tab Command Bar** with identical buttons, units, and compensation checkboxes |
| **Section D — Mission Views** (`Status`, `Temperature Data Log`, `Humidity Data Log`) | **Mission Sub-Tabs** (`Status`, `Temperature Data Log`, `Humidity Data Log`) |
| **Right-Click Graph → `Save data to .csv file`** | **Right-Click Graph → `Save data to .csv file`** (plus optional `Export Combined Temp & RH CSV`) |

---

## 3. CSV Export Compatibility
- **Default Export (`Save data to .csv file`):** Produces the exact Windows OneWireViewer format (`1-Wire/iButton Part Number`, `1-Wire/iButton Registration Number`, `Date/Time,Unit,Value`, and `MM/DD/YY hh:mm:ss a` timestamps) so existing Excel templates and analysis scripts continue to work unchanged.
- **Combined Export (`Export Combined Temp & RH CSV`):** Optional modern ISO-8601 CSV containing synchronized Temperature and Humidity columns plus calibration/compensation metadata in the header.

---

## 4. Clock, Timezones & Battery Care
- **RTC & Timezones:** Just like Windows OneWireViewer, the DS1923 hardware Real-Time Clock has no timezone field—timestamps reflect the Mac's local time at the moment you click **Synchronize Clock** (or check `Synchronize Clock?` in `Initialize New Mission`).
- **Saving Battery After a Mission:** When a mission is complete:
  1. Download and export your CSV data.
  2. Click **Disable Mission** in the `Mission` tab (prevents rollover overwrites and extra power draw).
  3. Open the **Clock** tab and click **Halt Real-Time Clock** to put the DS1923 into minimum-power storage mode.

---

## 5. Data Integrity & Troubleshooting
- **Contact Drop Protection:** If the DS1923 loses contact on the DS1402 Blue Dot receptor during a memory download, `OneWireViewer` verifies CRC-16 on every 32-byte page and retries up to 3 times. If contact is lost, it aborts cleanly with a clear error instead of saving partial or corrupted readings.
- **Active Mission Guard:** Trying to start a new mission while one is already in progress triggers a confirmation prompt so you don't accidentally erase unread logger data.
- **Testing Without Hardware:** Use **Tools → Simulator Mode** to explore all tabs, graphs, and CSV exports using a simulated DS1923-F5.
