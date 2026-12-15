# OpenCBM for macOS

Native SwiftUI front end for the XUM1541 (including ZoomFloppy) and XU1541 USB adapters. The deployment target is macOS 13. The app offers Light, Dark and 1541 Classic themes, plus a setting that follows the system. The 1541 illustration uses virtual LEDs to indicate detection, activity and errors.

## Development build

Download the `OpenCBM-Universal-2` artifact from the [GitHub Actions run](https://github.com/asapreta/OpenCBM-macOS/actions). Extract the archive and open `OpenCBM.app` in Finder. The bundled build contains the native OpenCBM executable, USB plugins and libusb. It generates its adapter configuration in a private temporary directory for each operation. Homebrew supplies two build tools to CI. Opening and using the bundled app does not require Homebrew or Terminal. GitHub development builds use an ad-hoc signature. A distribution build still needs Developer ID signing and notarization.

Choose the USB adapter, click **Detect**, then select a drive to identify it, read its directory or request drive status. Use **Reset bus** to reset the devices on the selected adapter. In-progress operations can be cancelled and time out after 30 seconds. Use **Up** in the Mac files pane to open the parent folder. The pane lists local files and opens folders. Image mounting, disk image creation, file transfers and formatting are not implemented in this build.

## Build from source

On macOS with the Xcode command-line tools, `bash Scripts/build.sh` builds the Universal 2 UI. For local development it can use an existing OpenCBM installation. The Actions workflow builds the embedded engine on native Intel and Apple Silicon runners, merges both architectures and checks the bundle after moving it to a path with spaces. The bridge tests cover device detection output, subprocess output, timeout and cancellation.

OpenCBM and libusb are separate upstream components. Their exact source archives and licenses are included in the bundled app under `Contents/Resources/EngineSource`. Build and packaging commands are in [Scripts/build-engine.sh](Scripts/build-engine.sh) and [Scripts/build.sh](Scripts/build.sh).

- [OpenCBM upstream](https://github.com/OpenCBM/OpenCBM)
- [libusb upstream](https://github.com/libusb/libusb)
