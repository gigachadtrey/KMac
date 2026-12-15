# KMac

<img src="docs/icon.png" width="128" alt="KMac icon">

A KDE Plasma desktop for macOS: a Plasma-style taskbar and system tray, the Kickoff start menu, applet popups, a Klipper clipboard manager, and a port of Spectacle (screenshots and screen recording). It is written in Swift and AppKit/SwiftUI, and modelled on the real KDE source and appearance. The normal macOS menu bar stays where it is.

> KMac is not affiliated with or endorsed by KDE. It is an unofficial look-alike. KDE plugins cannot be loaded on macOS; everything here is a re-implementation.

## What's in it

- **Taskbar:** pinned and running apps (drag to reorder), window previews on hover, a dot for apps with several windows, Dock badges, and a right-click menu with pin/unpin. It hides while the Lock Screen app is active.
- **System tray:** Wi-Fi, Bluetooth, sound, brightness, battery (green plug when charging, red at 20% or less), notifications, clipboard, tray apps and the clock.
- **Kickoff start menu:** categories, search, favorites, keyboard navigation. Pressing **⌘** alone opens it.
- **Klipper clipboard:** history with stars, search, edit, QR codes, actions, files, videos and images. **⌥V** opens it at the pointer.
- **Spectacle:** **⌘⇧S** opens it. Rectangular region, window and full screen capture, on-screen drawing tools (freehand, highlighter, line, arrow, rectangle, ellipse, pixelate, blur, text, number), a size label and magnifier, and a launcher with Screenshot and Recording tabs.
  - **Recording:** screen recording with a dimmed screen and a dotted outline around the area. It writes H.264/AAC MP4 files that play in QuickTime and on Windows, or GIFs.
  - **Editor window:** shows up in the taskbar and in ⌘Tab while it is open.

## Screenshots

**Taskbar and system tray**

![Taskbar](docs/screenshots/taskbar.png)

**Kickoff start menu**

![Start menu](docs/screenshots/start-menu.png)

| Control Center | Calendar |
| --- | --- |
| ![Control Center](docs/screenshots/control-center.png) | ![Calendar](docs/screenshots/calendar.png) |

**Klipper clipboard** (history, and the in-popup editor)

![Clipboard](docs/screenshots/clipboard.png)

**Spectacle** editor with its annotation tools

![Spectacle editor](docs/screenshots/spectacle-editor.png)

## Requirements

- macOS 15 or later. Developed and tested on an Apple Silicon Mac; Intel is untested.
- The Xcode Command Line Tools (for `swiftc`). Install them with `xcode-select --install` if needed. Full Xcode is not required.

## Install

```sh
git clone https://github.com/gigachadtrey/KMac.git
cd KMac
./install.sh
```

`install.sh` compiles the app, signs it ad hoc and installs **KMac.app** into `/Applications` (or `~/Applications` if that isn't writable), so you can open it from Applications or Launchpad. It also links a `kde` command into `/opt/homebrew/bin`, `/usr/local/bin` or `~/.local/bin`, whichever is writable. Make sure that folder is on your `PATH`.

Then grant the permissions and start it, either by opening **KMac** from Applications or from a terminal:

```sh
kde permissions    # walks through each macOS privacy pane, one at a time
kde                # start the panel
```

### Permissions

macOS asks for these. The panel works without them, but the matching features don't:

| Permission | Used for |
| --- | --- |
| Accessibility | window previews, window counts, keyboard shortcuts |
| Screen Recording | taskbar previews, screenshots and recording |
| Microphone | microphone audio in recordings |
| Location Services | the Wi-Fi network name and signal strength |
| Automation | sleep, restart, dark mode and empty Trash |
| Bluetooth | the Bluetooth applet |

**Rebuilding resets these.** The app is signed ad hoc, so macOS forgets its grants every time you run `./install.sh`. Run `kde permissions` again after rebuilding.

**Settings:** right-click the taskbar and choose **KMac Settings…** (clock, badges, Start menu columns, open at login, Spectacle options and the permission walk-through).

## Commands

```sh
kde                # start the panel
kde stop           # quit it and put the normal Dock back
kde restart
kde permissions
```

The panel takes over the Dock's place at the bottom of the screen. Quitting it (or `kde stop`) puts your normal Dock back.

## Uninstall

```sh
kde stop
rm "$(command -v kde)"
rm -rf /Applications/KMac.app ~/Applications/KMac.app
rm -rf ~/path/to/KMac
```

## Layout

- `Sources/`: the Swift code. `main.swift` is the panel, `Popups.swift` and `Applets.swift` the tray popups and Kickoff, `Klipper.swift` the clipboard, `Spectacle*.swift` the screenshot and recording tool.
- `app/`: the app's `Info.plist` and its resources (Breeze icons).
- `kde`: the launcher script.
- `install.sh`: builds and installs everything.

## Credits and license

KMac is licensed under the GNU GPL v3 or later (see `LICENSE`). The layouts and behaviour follow KDE's Spectacle, Klipper and Kickoff, and the icons in `app/Resources` come from [Breeze Icons](https://invent.kde.org/frameworks/breeze-icons) (LGPL-3.0-or-later). KDE and Plasma are trademarks of KDE e.V.
