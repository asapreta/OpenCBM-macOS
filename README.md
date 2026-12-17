# OpenCBM for macOS

[English](README.md) · [Português (Brasil)](README.pt-BR.md)

Native SwiftUI front end for the XUM1541 (including ZoomFloppy) and XU1541 USB adapters. The deployment target is macOS 13. The app offers Light, Dark and 1541 Classic themes, plus a setting that follows the system. The 1541 illustration uses virtual LEDs to indicate detection, activity and errors.

[Download OpenCBM v0.2.11 (Universal 2)](https://github.com/asapreta/OpenCBM-macOS/releases/tag/v0.2.11)

## Screenshots

![Formatting a disk on a Commodore 1541-II. The disk mosaic and progress bar are visible in 1541 Classic Right Keys.](docs/screenshots/formatting-1541-ii.webp)

| Dark | 1541 Classic · Center Keys |
| --- | --- |
| <img src="docs/screenshots/dark.webp" alt="OpenCBM in the Dark theme" width="390"> | <img src="docs/screenshots/classic-center-keys.webp" alt="OpenCBM with Classic keys between the file panes" width="390"> |

## Development build

Download the `OpenCBM-Universal-2` artifact from the [GitHub Actions run](https://github.com/asapreta/OpenCBM-macOS/actions). Extract the archive and open `OpenCBM.app` in Finder. The bundled build contains the native OpenCBM executables, USB plugins and libusb. It generates its adapter configuration in a private temporary directory for each operation. Homebrew supplies two build tools to CI. Opening and using the bundled app does not require Homebrew or Terminal. GitHub development builds use an ad-hoc signature. A distribution build still needs Developer ID signing and notarization.

Choose the USB adapter, click **Detect**, and select a drive. **Directory** lists the floppy contents. The **Tools** menu includes drive identification, status, and IEC reset.

**Read disk** copies a standard 35-track floppy to a D64 on the Mac. The destination is saved only after all 683 blocks have been copied. **Write disk** takes a standard 35-track D64 and overwrites the selected floppy after explicit confirmation. Use a formatted, writable disk. Disk transfers require a detected 1541, 1570 or 1571-compatible drive at address 8–11. A cancelled or failed write can leave a partially overwritten disk.

Select files in **Mac files** or drag them to **Commodore directory**. One selected D64 offers **Write D64…** and opens the overwrite confirmation. A selection of loose files opens a destination prompt in the main window. Choose **Save as D64…** to save an image on the Mac or **Copy to drive** to add the files directly to the selected floppy. Copying uses the chosen PRG, SEQ or USR type and sends the original bytes. An existing name on the disk is reported by the drive instead of being overwritten.

On the Commodore side, use the checkboxes and **Select all files** to select readable files. **Copy to Mac…** or dragging to **Mac files** copies them to the displayed Mac folder. For a full selection, the app also offers **Save whole disk as D64…**. Existing local files keep their names and receive no overwrite; incoming names receive a numeric suffix when needed.

**Tools → Format disk…** formats and verifies a 35-track disk after an explicit erase confirmation. Use **Up** to open the parent folder in Mac files. The progress bar shows the percentage reported by the engine for disk images, tracks for formatting, and files completed for file copies.

The destination prompt can save a D64 without a connected drive. Use **Tools → Review file types…** to change a file type or add files from other folders. Commodore filenames are limited to 16 characters and duplicate normalized names receive suffixes. A standard image can hold up to 144 directory entries and 664 data blocks.

## Build from source

On macOS with the Xcode command-line tools, `bash Scripts/build.sh` builds the Universal 2 UI. For local development it can use an existing OpenCBM installation. The Actions workflow builds the embedded engine on native Intel and Apple Silicon runners, merges both architectures and checks the bundle after moving it to a path with spaces. Tests cover device detection output, subprocess output, timeout, cancellation, complete-transfer reporting, and D64 geometry, file payloads, allocation and error maps.

OpenCBM and libusb are separate upstream components. Their exact source archives and licenses are included in the bundled app under `Contents/Resources/EngineSource`. Build and packaging commands are in [Scripts/build-engine.sh](Scripts/build-engine.sh) and [Scripts/build.sh](Scripts/build.sh).

- [OpenCBM upstream](https://github.com/OpenCBM/OpenCBM)
- [libusb upstream](https://github.com/libusb/libusb)

**Tools → Clean drive head…** runs a short, self-terminating spindle and head cycle for a supported 1541 ROM with a cleaning disk inserted. The routine checks the controller, steps a short distance, returns to the original position, and turns the motor off. It neither reads disk sectors nor enables the write gate. The drive-side routine is exercised in a 6502 simulator. Testing with physical hardware and a cleaning disk is still required.
