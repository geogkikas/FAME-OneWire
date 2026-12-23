# Thermochron & Hygrochron Family Migration Reference

Technical blueprint for extending **FAME Hygrochron** beyond the **DS1923-F5#** (`0x41`) to support the full Analog Devices / Maxim Integrated iButton data-logger family (**DS1921G/H/Z**, **DS1922L/T/E**, **DS1923**, and **DS1925**).

- **Primary Application Note:** [Thermochron Code Migration (Analog Devices)](https://www.analog.com/en/resources/app-notes/thermochron-code-migration.html)
- **Existing DS1923 Register Map:** [DS1923_REGISTER_MAP.md](./DS1923_REGISTER_MAP.md)
- **USB Adapter Protocol:** [DS2490_USB_PROTOCOL.md](./DS2490_USB_PROTOCOL.md)

---

## 1. Family Codes & Model Identification Matrix

Host software **must not** identify `0x41` devices by family code alone — `DS1922L`, `DS1922T`, `DS1922E`, and `DS1923` all share family code `0x41` and are distinguished by reading the **Device Configuration / Flavor Byte** at memory address `0x0226` (Register Page 17).

| Model | 1-Wire Family Code | Flavor Byte (`0x0226`) | Sensors | Temperature Range | Resolution | Datalog Capacity |
| :--- | :---: | :---: | :--- | :--- | :--- | :--- |
| **DS1921G** | `0x21` | N/A | Temp only | `-40 °C` to `+85 °C` | `0.5 °C` (8-bit) | 2,048 (2 KB) |
| **DS1921H** | `0x21` | N/A | Temp only | `+15 °C` to `+46 °C` | `0.125 °C` (8-bit) | 2,048 (2 KB) |
| **DS1921Z** | `0x21` | N/A | Temp only | `-5 °C` to `+26 °C` | `0.125 °C` (8-bit) | 2,048 (2 KB) |
| **DS1922L** | `0x41` | `0x40` | Temp only | `-40 °C` to `+85 °C` | `0.5 °C` (8-bit) / `0.0625 °C` (11-bit) | 8,192 (8-bit) / 4,096 (11-bit) |
| **DS1922T** | `0x41` | `0x60` | Temp only | `0 °C` to `+125 °C` | `0.5 °C` (8-bit) / `0.0625 °C` (11-bit) | 8,192 (8-bit) / 4,096 (11-bit) |
| **DS1922E** | `0x41` | `0x80` | Temp only | `+15 °C` to `+140 °C` | `0.5 °C` (8-bit) / `0.0625 °C` (11-bit) | 8,192 (8-bit) / 4,096 (11-bit) |
| **DS1923** | `0x41` | `0x20` | Temp + RH | `-20 °C` to `+85 °C` | Temp `0.5`/`0.0625 °C`, RH `0.6`/`0.04 %RH` | 8,192 (8-bit) / 4,096 (paired/hi-res) |
| **DS1925** | `0x53` | Config reg | Temp only | `-40 °C` to `+85 °C` | `0.5 °C` (8-bit) / `0.0625 °C` (16-bit) | 122,880 (8-bit) / 61,440 (16-bit) |

> **Note (`0x41` Device Configuration Byte `0x0226`):** Per the DS1923 datasheet (p. 23), `0x20` = DS1923, `0x40` = DS1922L, `0x60` = DS1922T, `0x80` = DS1922E, and `0x00` = DS2422. Any unrecognized `0x0226` code should be handled safely.

---

## 2. Memory Map & Register Evolution

| Feature / Region | DS1921 (`0x21`) | DS1922L / DS1922T / DS1923 (`0x41`) | DS1925 (`0x53`) |
| :--- | :--- | :--- | :--- |
| **User SRAM** | `0x0000–0x01FF` (512 B) | `0x0000–0x01FF` (512 B) | `0x0000–0x01FF` (512 B) |
| **Register Page(s)** | `0x0200–0x021F` (Page 16) | `0x0200–0x023F` (Pages 16–17) | `0x0200–0x023F` (Pages 16–17) |
| **Calibration Memory** | None (fixed linear scale) | `0x0240–0x027F` (Pages 18–19 + CRC8) | `0x0240–0x027F` (Pages 18–19) |
| **Datalog Memory** | `0x1000–0x17FF` (2 KB) | `0x1000–0x2FFF` (8 KB) | `0x1000+` (122 KB Flash/FRAM) |
| **RTC Format** | Split BCD (`0x0200–0x0206`) | Split BCD (`0x0200–0x0206`, `CENT` bit) | **32-bit binary Epoch seconds** (`0x0219–0x021C`, seconds since `1970-01-01 00:00:00 UTC`) |
| **Status Flags** | Single register (`0x0214`: `MIP`, `EOM`, `MEMCLR` bit 6, `TAF`) | Two registers (`0x0214–0x0215`: `MEMCLR` moved to `0x0215` bit 3) | Two registers (aligned with `0x41`, accessed via XPC) |
| **Control / Mission Config** | Single register (`0x020E`) | Expanded across `0x0210–0x0215` | Expanded across `0x0210–0x0215` |
| **Sample Rate Unit** | Minutes (`0x020D`, `1–255` min) | Seconds (`1–65535` s, or `1s` test mode) | Seconds |
| **Temperature Readout** | Single byte `0x0211` | 2 bytes `0x020C–0x020D` (`TLFS` selects 8/11-bit) | 2 bytes `0x020C–0x020D` (`TLFS` selects 8/16-bit) |
| **Password Security** | None | Dual 64-bit (Read-Only + Full-Access), `EPW` at `0x0228` | Dual 64-bit + `EPW` at `0x0228`, inline in XPC commands |

---

## 3. 1-Wire Command Set & DS1925 XPC Wrapper (`0x66`)

The **DS1925** replaces direct memory commands with **Extended Protocol Commands (XPC)** prefixed by `0x66` + length byte after ROM selection (`Match ROM 0x55` / `Skip ROM 0xCC`) and requires a **strong pull-up** on the 1-Wire bus during flash/copy operations.

| Operation | DS1921 (`0x21`) | DS1922 / DS1923 (`0x41`) | DS1925 (`0x53` via XPC `0x66`) |
| :--- | :--- | :--- | :--- |
| **Read Memory** | `0xF0` + Addr (2B) | `0x69` Read Memory w/ Password + Addr (2B) + Password (8B) | `0x66` + Len + `0x44` (**XPC Read Memory**) + Addr (2B) + Password (8B) |
| **Write Scratchpad** | `0x0F` + Addr (2B) | `0x0F` + Addr (2B) | `0x0F` + Addr (2B) |
| **Read Scratchpad** | `0xAA` | `0xAA` | `0xAA` |
| **Copy Scratchpad** | `0x55` + Auth (3B) | `0x99` + Auth (3B) + Password (8B) | `0x66` + Len + `0x99` (**XPC Copy Scratchpad**) + Auth (3B) + Password (8B) |
| **Clear Memory** | Write control bit | `0x3C` Clear Memory + Password (8B) | `0x66` + Len + Clear sub-command + Password (8B) |
| **Forced Conversion** | Control bit | `0x55` Do Conversion + Password (8B) | `0x66` + Len + `0x55` / `0x33` sub-command |

---

## 4. Temperature Conversion & Calibration Formulas

### A. DS1921 (`0x21`) — Single-Byte Unsigned `T[7..0]` (`0...255`)
- **DS1921G** (`0.5 °C` step, `-40 °C` to `+85 °C`):
  - `T_C = (Double(rawByte) / 2.0) - 40.0`
  - Alarm code: `UInt8(2.0 * targetC + 80.0)`
- **DS1921H** (`0.125 °C` step, `+15 °C` to `+46 °C`):
  - `T_C = (Double(rawByte) / 8.0) + 14.5` *(verify exact baseline offset in DS1921H/Z datasheet)*
- **DS1921Z** (`0.125 °C` step, `-5 °C` to `+26 °C`):
  - `T_C = (Double(rawByte) / 8.0) - 5.5`

### B. DS1922L / DS1922T / DS1922E / DS1923 (`0x41`) — 2-Byte (`DataH`, `DataL`)
$$\text{Raw}_{^\circ\text{C}} = \frac{\text{DataH}}{2} + \frac{\text{DataL}}{512} - \text{Offset}$$

| Flavor (`0x0226`) | Model(s) | `Offset` | `Tr1` | Notes |
| :---: | :--- | :---: | :---: | :--- |
| `0x40` | **DS1922L**, **DS1923** | `41` | `60` | Used for raw conversion & Page 18 `Tr2`/`Tr3` calibration polynomial (`A, B, C`) |
| `0x60` | **DS1922T** | `1` | `90` | Higher-temperature range (`0 °C` to `+125 °C`) |
| `0x20` | **DS1922E** | `1` *(verify)* | — | High-temperature variant (`+15 °C` to `+140 °C`); verify `Offset`/`Tr1` in DS1922E datasheet |

### C. DS1925 (`0x53`)
- **8-bit mode (`TLFS = 0`):** `0.5 °C` per LSB (`Raw_MSB * 0.5 - Offset`; verify signed/offset range in DS1925 datasheet).
- **16-bit mode (`TLFS = 1`):** `0.0625 °C` per LSB (`Raw_16bit * 0.0625`; upper bits of `0x020D` provide fractional precision).

---

## 5. Multi-Sensor Implementation Roadmap (`OneWireCore` & `OneWireViewerApp`)

1. **Capabilities & Protocol Abstraction (`OneWireCore`):**
   - Introduce `ThermochronCapabilities` (`supportsHumidity: Bool`, `supportsPasswords: Bool`, `sampleRateUnit: .seconds | .minutes`, `maxDatalogBytes: Int`, `usesXPC: Bool`) and a unified `ThermochronDriver` protocol so `OneWireViewModel` and `CSVExporter` / `XLSXTemplateExporter` are not tied to `DS1923Driver` alone.
2. **Wave 1 — `DS1922L / DS1922T / DS1922E` (`0x41`) — Implemented:**
   - Reuses `DS1923Driver` (`0x69`/`0x99`/`0x3C`, Page 18 calibration) parameterized by `ThermochronModel` (`0x0226` flavor byte `Offset` & `Tr1`) and skips humidity channels/sheets when `supportsHumidity == false`.
3. **Wave 2 — `DS1921G / DS1921H / DS1921Z` (`0x21`) — Implemented:**
   - Implemented `ThermochronDriver` protocol and `DS1921Driver` (`0xF0` read, `0x0F`/`0xAA`/`0x55` scratchpad, `0x3C` clear, `0x44` convert, single status byte `0x0214`, minute-based sample rate `0x020D`, 2 KB datalog at `0x1000`, ROM `4F2h`/`3B2h` model detection, and G/H/Z linear conversion).
4. **Wave 3 — `DS1925` (`0x53`) — Implemented:**
   - Implemented `DS1925Driver` with XPC (`0x66`) command framing (`0x44`, `0x99`, `0x3C`, `0xCC`, `0x33`, `0x55`), 24-bit addressing (`0x00000..0x1F9FF`), 32-bit Epoch RTC encode/decode, 8/16-bit signed temperature decoding, and 122 KB datalog downloads.
5. **UI Adaptation (`OneWireViewerApp`):**
   - When `capabilities.supportsHumidity == false`, automatically hide the **Humidity** KPI card, **Humidity** & **Dew Pt** chart controls/series, **Calibration** toolbar popover, and **Humidity** CSV/XLSX sheet options.
