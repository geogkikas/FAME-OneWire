# Official Datasheets & Technical References

This directory contains the technical protocol, register map, and calibration documentation for the **DS9490R#** USB-to-1-Wire adapter (built on the **DS2490** bridge chip) and the **DS1923-F5#** Hygrochron Temperature/Humidity iButton.

## Technical Reference Documents (Included)
- [DS1923_REGISTER_MAP.md](./DS1923_REGISTER_MAP.md) — Memory map, 1-Wire function commands, RTC/Mission register bitfields, raw-to-physical conversion, factory polynomial calibration, temperature-compensated humidity, and saturation drift formulas.
- [DS2490_USB_PROTOCOL.md](./DS2490_USB_PROTOCOL.md) — USB VID/PID (`0x04FA:0x2490`), endpoints, alternate setting 3, vendor-specific `CONTROL_CMD` / `COMM_CMD` / `MODE_CMD` setup packets, and 16-byte status register layout.

## Official Analog Devices / Maxim Integrated PDF Datasheets
*(Analog Devices' CDN blocks automated headless `curl` downloads; open these links in a browser to download the original PDFs into this folder if needed for offline reading):*
- **DS1923 Hygrochron Temperature/Humidity Logger iButton:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds1923.pdf>
- **DS2490 USB to 1-Wire Bridge Chip:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds2490.pdf>
- **DS9490R / DS9490B USB to 1-Wire / iButton Adapter:** <https://www.analog.com/media/en/technical-documentation/data-sheets/ds9490-ds9490r.pdf>
