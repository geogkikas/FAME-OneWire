# DS2490 / DS9490R# USB-to-1-Wire Bridge Protocol

**USB Vendor ID:** `0x04FA` (Dallas Semiconductor / Maxim Integrated)
**USB Product ID:** `0x2490` (DS2490 / DS9490R# / DS9490B#)

## 1. USB Interface & Endpoints
- **Configuration:** `1`
- **Interface:** `0`, **Alternate Setting:** `3` (bulk endpoints active with 64-byte max packet size)
- **EP1-IN (`0x81`):** Interrupt endpoint — 16-byte+ Device Status / Comm Result register
- **EP2-OUT (`0x02`):** Bulk OUT endpoint — 1-Wire outbound data buffer
- **EP3-IN (`0x83`):** Bulk IN endpoint — 1-Wire inbound data buffer

## 2. Vendor-Specific USB Control Requests (`bmRequestType = 0x40`)
| `bRequest` | Category | Purpose |
|---|---|---|
| `0x00` | `CONTROL_CMD` | Bridge reset (`0x0000`), start/resume/halt execution (`0x0001–0x0004`), flush buffers |
| `0x01` | `COMM_CMD` | 1-Wire bus commands (`COMM_1_WIRE_RESET`, `COMM_BIT_IO = 0x0020`, `COMM_BYTE_IO = 0x0052`, `COMM_BLOCK_IO = 0x0074`, `COMM_SEARCH_ACCESS = 0x00F4`, `COMM_SET_DURATION = 0x0012`) |
| `0x02` | `MODE_CMD` | Configure speed (Standard ~16 kbps / Overdrive ~140 kbps), slew rate, pull-up duration, and strong pullup |

## 3. 16-Byte Status Packet (EP1-IN `0x81`)
- **Byte 0 (`enableFlags`):** Strong pull-up, dynamic speed change flags
- **Byte 1 (`speed`):** Current 1-Wire speed (`0x00` Standard, `0x02` Overdrive)
- **Byte 2 (`pullupDuration`):** Strong pullup duration
- **Byte 4 (`commCmdBufferStatus`):** Command buffer state
- **Byte 5 (`dataOutBufferStatus`):** Outbound FIFO byte count
- **Byte 6 (`dataInBufferStatus`):** Inbound FIFO byte count
- **Byte 8 (`deviceStatusFlags`):** `SPUA` (Strong Pullup Active), `PRGA` (Prog Active), `12VP` (12V Present), `PMOD` (Powered), `HALT` (Halted), `IDLE` (Idle)
- **Bytes 16+:** Optional result codes (e.g., `0x00` = Presence Pulse Detected on Reset; `0x01` = No Presence Pulse / Short).

## 4. Built-in DS2401 ID Chip
Every DS9490R# includes an internal DS2401 silicon serial number with family code **`0x81`**, which always appears in the OneWireViewer Device List alongside any connected iButton.
