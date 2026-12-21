# OneWireViewer for macOS

Native macOS application for the **DS9490R#** USB-to-1-Wire adapter and **DS1923-F5#** Hygrochron iButton.

## Requirements

- Mac with **macOS 14 (Sonoma)** or newer (Apple Silicon)
- **DS9490R#** USB-to-1-Wire adapter (no separate kernel driver required)

---

## Option 1: Install Prebuilt App (`OneWireViewer.app`)

If you received a compiled `OneWireViewer.app`:

1. Move `OneWireViewer.app` into `/Applications`.
2. Because the app is ad-hoc signed, macOS Gatekeeper may block the first launch. Run this once in **Terminal**:
   ```bash
   xattr -cr /Applications/OneWireViewer.app
   ```
3. Open **OneWireViewer** from `/Applications` (or Spotlight). `libusb` is already bundled inside the app, so no extra packages are needed.

---

## Option 2: Build and Install from Source

1. Install Xcode Command Line Tools (if not already installed):
   ```bash
   xcode-select --install
   ```
2. Install [Homebrew](https://brew.sh) (if not already installed), then install `libusb` and `pkg-config`:
   ```bash
   brew install libusb pkg-config
   ```
3. Clone the repository and choose the branch you want (`main` for Classic, or `feature/researcher-ux` for the Researcher UI):
   ```bash
   git clone https://github.com/geogkikas/OneWireViewer_MacOS.git
   cd OneWireViewer_MacOS
   git checkout feature/researcher-ux   # omit for main
   ```
4. Build the standalone `.app` bundle and copy it to `/Applications`:
   ```bash
   ./scripts/bundle_app.sh
   cp -R build/OneWireViewer.app /Applications/
   ```
5. Open `/Applications/OneWireViewer.app`.

---

## Connection Notes

- Only one app or process can claim the **DS9490R#** USB interface at a time. Make sure no other instance of `OneWireViewer` is running in the background.
- If the adapter is not detected through an unpowered USB hub, connect it directly to the Mac (or through a powered hub).
