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
| `0200h–0205h` | RTC | Seconds, Minutes, Hours (12/24h), Date, Month, Year (BCD, 2000+) |
| `0206h–0207h` | Sample Rate | 14-bit little-endian (`& 0x3FFF`); seconds if `EHSS=1`, minutes if `EHSS=0` |
| `020Ch–020Dh` | Temp Latest | Latest Temperature Conversion Result (Low/High byte) |
| `020Eh–020Fh` | RH Latest | Latest Humidity Conversion Result (Low/High byte) |
| `0212h` | Control 1 | Bit 0 (`0x01`): `EOSC` (Enable Oscillator); Bit 1 (`0x02`): `EHSS` (1 = seconds, 0 = minutes) |
| `0213h` | Mission Control | `ETL` (`0x01`), `EHL` (`0x02`), `TLFS` (`0x04`), `HLFS` (`0x08`), `RO` (`0x10`), `SUTA` (`0x20`) |
| `0214h` | Alarm Flags | Temperature / Humidity high & low excursion flags |
| `0215h` | General Status | Bit 1 (`0x02`): `MIP` (Mission In Progress), Bit 2 (`0x04`): `WFTA`, Bit 3 (`0x08`): `MEMCLR` |
| `0216h–0218h` | Start Delay | 24-bit little-endian mission start delay (minutes) |
| `0219h–021Eh` | Mission Timestamp | Mission start RTC timestamp (6 bytes BCD) |
| `0220h–0222h` | Sample Counter | Total mission samples recorded (24-bit little-endian) |

## 3. 1-Wire Function Commands (after `Match ROM 0x55` or `Skip ROM 0xCC`)
| Code | Command | Purpose |
|---|---|---|
| `0x0F` | Write Scratchpad | Write data to 32-byte scratchpad before copying |
| `0xAA` | Read Scratchpad | Verify TA1/TA2/E-S and scratchpad payload |
| `0x99` | Copy Scratchpad (w/ Password) | Commit scratchpad to SRAM/Registers (`0200h–023Fh`) |
| `0x69` | Read Memory with Password & CRC | Read memory pages with 16-bit inverted CRC (`CRC-16/ARC`) |
| `0x55` (+ `0xFF`) | Force Conversion | Trigger immediate on-demand temperature/humidity conversion (when mission inactive) |
| `0xCC` (+ 8B pw + `0xFF`) | Start Mission | Arm/start logging mission (`MIP -> 1`) |
| `0x33` (+ 8B pw + `0xFF`) | Stop Mission | Halt active logging mission (`MIP -> 0`) |
| `0x96` (+ 8B pw + `0xFF`) | Clear Memory | Clear data-log & counters (`MEMCLR -> 1`) |

### Data-Log Partition Layout (`0x1000–0x2FFF`, Big-Endian 16-bit `[MSB, LSB]`)
- **Temperature:** Starts at `1000h` (Page 128) when `ETL = 1`.
- **Humidity:** Starts at `1000h` (Page 128) if only humidity; `2000h` (Page 256) if `TLFS == HLFS`; `1A00h` (Page 208) if `!TLFS && HLFS`; `2400h` (Page 288) if `TLFS && !HLFS`.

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

### Saturation Drift Compensation (DS1923.pdf pp. 51–52)
For continuous exposure $\ge 70\%\text{RH}$ over $N$ hours ($k = 1 \dots N$):
$$H_{S\text{corr}} = H_{T\text{corr}} - \sum_{k=1}^{N} \frac{0.0156 \cdot \text{ARH}_k \cdot 2.54^{-0.3502 \cdot k}}{1 + \frac{T_k - 25}{100}}$$
(with optional clamping to `0%–100%` when *Limit %RH to 0% and 100%* is enabled).
