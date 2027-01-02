# DisplayManagerModoki

A compact macOS menu bar utility for managing multiple displays, from the Modoki series. Built with native SwiftUI and AppKit. No external dependencies.

## Install

macOS 13 Ventura or later, Apple silicon (arm64).

```sh
brew tap nyushi/tap
brew install --cask displaymanagermodoki
```

Alternatively, download the ZIP from [Releases](https://github.com/nyushi/displaymanagermodoki/releases), extract it, and move `DisplayManagerModoki.app` to Applications. The release is signed by the maintainer, but is not notarized. macOS may require explicit approval in System Settings → Privacy & Security. Do not disable Gatekeeper.

## Use

Open the monochrome dual-display icon in the menu bar.

- **On / Off** temporarily removes or restores a display in the macOS display configuration. It does not change physical power or input. The last active display cannot be turned off. If a disabled display does not reappear, log out and back in.
- **Resolution** shows desktop resolutions and refresh rates provided by macOS. HiDPI uses logical dimensions. Changes apply to the current session.
- **Brightness** adjusts hardware brightness when supported. **Dimming** uses a translucent black overlay. Set it to 100% or quit to remove the overlay. No DDC/CI backlight control is included.
- **Launch at Login** uses the standard macOS Login Items service. Move the app to its permanent location before enabling it.

Display switching and hardware brightness use private system APIs, so availability depends on the OS version and hardware. A display previously turned off before quitting may remain off until log out. Resolution and display lists can be refreshed with the arrow button. Screen-change notification bursts are coalesced, resolution lists are queried only while the panel is open (or by the list command), and dimming windows are closed when no longer needed.

This project generalizes the display switching logic from [27M2V Display Switch](https://github.com/nyushi/27m2v-display-switch).

## Build from source

Install Xcode command line tools and use a valid Apple Development or Developer ID Application signing certificate. Set the SHA-1 fingerprint of your own signing identity in the ignored local file `.local/signing-identity` (use `security find-identity -v -p codesigning` to find it).

```sh
mkdir -p .local
# Put your signing certificate fingerprint in .local/signing-identity first.
./build.sh
open dist/DisplayManagerModoki.app
```

Run `./test.sh` for the coalescing and dimming-state tests (no display changes).

To create and verify the distribution ZIP, use an unused output directory:

```sh
DISPLAYMANAGER_OUT=dist/release ./build.sh --release
```

The app deliberately retains its original bundle identifier when migrating from the old local DisplayManager build. Keep only one copy running. The CLI below lists detected displays without changing their display configuration (the app may remember discovered display names locally):

```sh
dist/DisplayManagerModoki.app/Contents/MacOS/DisplayManager --list
```

The Finder and Dock icon is a custom Modoki-series design. Its editable vector source is Resources/AppIcon.svg, and the packaged macOS asset is Resources/AppIcon.icns. The icon is included before signing.
