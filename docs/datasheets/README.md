# Official Datasheets & Technical References

This directory contains the technical protocol, register map, calibration, and multi-sensor migration documentation for **FAME OneWire** — covering the **DS9490R#** USB-to-1-Wire adapter (built on the **DS2490** bridge chip) and the Analog Devices / Maxim Integrated **Thermochron & Hygrochron** iButton family.

## Technical Reference Documents (Included)
- [DS1923_REGISTER_MAP.md](./DS1923_REGISTER_MAP.md) — DS1923 memory map, 1-Wire function commands, RTC/Mission register bitfields, raw-to-physical conversion, factory polynomial calibration, temperature-compensated humidity, and saturation drift formulas.
- [DS2490_USB_PROTOCOL.md](./DS2490_USB_PROTOCOL.md) — USB VID/PID (`0x04FA:0x2490`), endpoints, alternate setting 3, vendor-specific `CONTROL_CMD` / `COMM_CMD` / `MODE_CMD` setup packets, and 16-byte status register layout.
- [THERMOCHRON_FAMILY_MIGRATION.md](./THERMOCHRON_FAMILY_MIGRATION.md) — Cross-generation migration reference for **DS1921 (`0x21`)**, **DS1922L/T/E & DS1923 (`0x41`)**, and **DS1925 (`0x53`)**, including `0x0226` flavor bytes, XPC (`0x66`) commands, 32-bit Epoch RTC, conversion formulas, and the multi-sensor roadmap.

## Included Official PDF Datasheets
- [DS1923_Hygrochron_Datasheet.pdf](./DS1923_Hygrochron_Datasheet.pdf) — Official **DS1923** Hygrochron Temperature/Humidity Logger iButton datasheet
- [DS1922L-DS1922T_Thermochron_Datasheet.pdf](./DS1922L-DS1922T_Thermochron_Datasheet.pdf) — Official **DS1922L / DS1922T** Temperature Logger iButton datasheet
- [DS1922E_Thermochron_Datasheet.pdf](./DS1922E_Thermochron_Datasheet.pdf) — Official **DS1922E** High-Temperature Logger iButton datasheet

## Official Analog Devices / Maxim Integrated References & PDF Datasheets
- **Thermochron Code Migration (Application Note):** <https://www.analog.com/en/resources/app-notes/thermochron-code-migration.html>
- **DS1923 Hygrochron Temperature/Humidity Logger iButton (53 pages):** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds1923.pdf>
- **DS1922L / DS1922T Temperature Logger iButton:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds1922l-ds1922t.pdf>
- **DS1922E High-Temperature Logger iButton:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds1922e.pdf>
- **DS1921G Thermochron iButton:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds1921g.pdf>
- **DS1921H / DS1921Z High-Resolution Thermochron iButton:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds1921h-ds1921z.pdf>
- **DS1925 High-Capacity Temperature Logger iButton:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds1925.pdf>
- **DS2490 USB to 1-Wire Bridge Chip:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds2490.pdf>
- **DS9490R / DS9490B USB to 1-Wire / iButton Adapter:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds9490-ds9490r.pdf>
