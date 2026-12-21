# DS1923-F5# Hygrochron Register Map, Commands & Calibration Formulas

**Family Code:** `0x41` (DS1923 Hygrochron Temperature/Humidity Logger, 8 KB Data-Log Memory)

## 1. Memory Map (32-Byte Pages)
| Pages | Address Range | Size | Description |
|---|---|---|---|
| Pages 0–15 | `0000h–01FFh` | 512 B | General-purpose SRAM (user/application data) |
| Pages 16–17 | `0200h–023Fh` | 64 B | Real-Time Clock (RTC), Alarm, Mission Control, Status, Counters |
| Pages 18–19 | `0240h–027Fh` | 64 B | Factory Calibration Data (Page 19 is an exact mirror of Page 18) |
| Pages 20–127 | `0280h–0FFFh` | — | Reserved |
| Pages 128–383 | `1000h–2FFFh` | 8192 B | Data-Log Memory (up to 8,192 8-bit readings or 4,096 16-bit readings) |

## 2. Key Register Addresses (Pages 16–17)
| Address | Name | Description |
|---|---|---|
| `0200h–0206h` | RTC | Seconds, Minutes, Hours, Day, Date, Month, Year (BCD); bit 7 of `020Ch`/`0212h` controls `EOSC` |
| `020Ch–020Dh` | Temp Latest | Latest Temperature Conversion Result (Low/High byte) |
| `020Eh–020Fh` | RH Latest | Latest Humidity Conversion Result (Low/High byte) |
| `0210h–0211h` | Sample Rate | Sampling interval (16-bit little-endian; units determined by `EHSS`/Control) |
| `0212h` | Control 1 | `EOSC` (Enable Oscillator), `EHSS` (Extended High Sample Speed), clock/alarm bits |
| `0213h` | Mission Control | `ETL` (Enable Temp), `EHL` (Enable RH), `TLFS` (16-bit Temp), `HLFS` (16-bit RH), `RO` (Rollover), `SUTA` (Start Upon Temp Alarm) |
| `0214h–0215h` | Status | `MIP` (Mission In Progress), `WFTA` (Waiting For Temp Alarm), `MEMCLR` (Memory Cleared), Alarm flags |
| `0216h–021Ah` | Start Delay / Mission Timestamp | Mission start delay (minutes) and mission start RTC timestamp |
| `0220h–0222h` | Sample Counter | Total mission samples recorded (24-bit) |

## 3. 1-Wire Function Commands (after `Match ROM 0x55` or `Skip ROM 0xCC`)
| Code | Command | Purpose |
|---|---|---|
| `0x0F` | Write Scratchpad | Write data to 32-byte scratchpad before copying |
| `0xAA` | Read Scratchpad | Verify TA1/TA2/E-S and scratchpad payload |
| `0x99` | Copy Scratchpad (w/ Password) | Commit scratchpad to SRAM/Registers (`0200h–023Fh`) |
| `0x69` | Read Memory with Password & CRC | Read memory pages with 16-bit inverted CRC (`CRC-16/ARC`) |
| `0x55` | Force Conversion | Trigger immediate on-demand temperature/humidity conversion (when mission inactive) |
| `0xCC` / `0x66` / `0x3C` | Mission Control / Stop / Clear | Start Mission, Stop Mission (`MIP -> 0`), Clear Data-Log & Counters (`MEMCLR -> 1`) |

## 4. Raw-to-Physical Conversion Formulas
### Temperature (°C)
Let `Offset = 41.0`:
- **16-bit (`TLFS = 1`, 0.0625 °C resolution):**
  $$T_{\text{raw}} = \frac{T_H}{2.0} + \frac{T_L}{512.0} - 41.0$$
- **8-bit (`TLFS = 0`, 0.5 °C resolution):**
  $$T_{\text{raw}} = \frac{T_H}{2.0} - 41.0$$

### Relative Humidity (%RH)
- **16-bit (`HLFS = 1`, 0.04 %RH resolution):**
  $$\text{IVAL} = \left\lfloor \frac{\text{HRH} \times 256 + \text{HRL}}{16} \right\rfloor, \quad \text{ADVAL} = \frac{\text{IVAL} \times 5.02}{4096.0}$$
- **8-bit (`HLFS = 0`, 0.6 %RH resolution):**
  $$\text{ADVAL} = \frac{\text{HRH} \times 5.02}{256.0}$$
- **Raw %RH:**
  $$\text{RH}_{\text{raw}} = \frac{\text{ADVAL} - 0.958}{0.0307}$$

## 5. Factory Calibration & Compensation
### Calibration Memory (`0240h–025Fh`, Page 18 / mirrored Page 19)
- `0240h–0241h`: `Tr2` (Cold ref temp), `0242h–0243h`: `Tc2` (Cold conversion)
- `0244h–0245h`: `Tr3` (Hot ref temp), `0246h–0247h`: `Tc3` (Hot conversion)
- Fixed reference `Tr1 = 60.0 °C`; quadratic coefficients `A, B, C` yield:
  $$T_{\text{corr}} = T_c - (A \cdot T_c^2 + B \cdot T_c + C)$$

### Temperature-Compensated Humidity (`H_Tcorr`)
With $K = 0.0307$, $\alpha = 0.0035$, $\beta = 0.000043$, $\delta = 0.000002$, $\gamma = 0.00001$ ($T > 15^\circ\text{C}$) or $-0.00005$ ($T \le 15^\circ\text{C}$), and $\Delta T = T - 25$:
$$H_{T\text{corr}} = \frac{H_{\text{corr}} \cdot K + \alpha \cdot \Delta T - \beta \cdot \Delta T^2}{K + \gamma \cdot \Delta T - \delta \cdot \Delta T^2}$$

### Saturation Drift Compensation
For continuous exposure $\ge 70\%\text{RH}$ over hour index $k$:
$$\text{Drift}_k = \frac{0.0156 \cdot \text{ARH}_k \cdot 2.54 - 0.3502 \cdot k}{1 + \frac{T_k - 25}{100}}$$
(with optional clamping to `100.0 %RH` when *Limit Saturation Drift to 100%RH* is enabled).
