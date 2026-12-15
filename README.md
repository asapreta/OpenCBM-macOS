# OpenCBM for macOS — 0.1 development snapshot
Native SwiftUI front end for USB XUM1541 (including ZoomFloppy) and XU1541. macOS 13+ target. System, Light, Dark and 1541 Classic appearance. Original supplied drive illustration with simulated operation LEDs; not physical LED telemetry.

## Build and test
On a Mac with Xcode command-line tools, run `bash Scripts/build.sh` or use the included GitHub Actions workflow. The resulting app is ad-hoc signed, not notarized. For this development snapshot, install the OpenCBM engine separately (Homebrew `brew install opencbm` and configure the USB plugins as described upstream). The GUI searches the two standard Homebrew executable paths or a bundled bin directory. The final release must bundle the tools, plugin configuration and libusb independently of Homebrew. No Terminal is needed to operate the GUI once the engine is configured.

## Scope
Detect, identify, directory and status via real cbmctrl subprocesses, selectable USB plugin, local folder browser, operation output and theme persistence. No disk writing or formatting implemented yet. No transfer progress percentage: only indeterminate busy status. PETSCII-style directory uses a system monospace font pending font licensing. No simulated hardware results. No timeout/cancellation yet; an unresponsive subprocess can leave the UI busy.

## Validation
Linux: Swift bridge typechecked, SwiftUI source parsed (not typechecked against Apple SDK), parser smoke tests passed, shell syntax checked. macOS compilation, GUI rendering, hardware communication and bundled engine not validated. GitHub workflow supplied but not run. Original image supplied by user; confirm redistribution rights before public release.

References: https://github.com/OpenCBM/OpenCBM ; https://formulae.brew.sh/formula/opencbm ; https://opencbm.trikaliotis.net/opencbm-18.html ; https://lallafa.de/blog/c64-projects/opencbm-on-mac/
