#!/bin/sh
# Builds KDE Dock into ./build/KDEDock.app and links the `kde` command into ~/.local/bin.
set -e
cd "$(dirname "$0")"
command -v swiftc >/dev/null || { echo "swiftc not found. Install the Command Line Tools:  xcode-select --install" >&2; exit 1; }
APP=build/KDEDock.app
rm -rf build && mkdir -p $APP/Contents/MacOS
cp app/Info.plist $APP/Contents/Info.plist
cp -R app/Resources $APP/Contents/Resources
echo "Compiling (about a minute)..."
swiftc -O Sources/*.swift -o $APP/Contents/MacOS/KDEDock
codesign -f -s - $APP
# Install the app itself, so it is also in Applications and Launchpad.
DEST=/Applications
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
pkill -TERM -f "$DEST/KDEDock.app/Contents/MacOS/KDEDock" 2>/dev/null && sleep 1 || true
rm -rf "$DEST/KDEDock.app"
cp -R $APP "$DEST/KDEDock.app"
codesign -f -s - "$DEST/KDEDock.app"
chmod +x kde
for d in /opt/homebrew/bin /usr/local/bin "$HOME/.local/bin"; do
    mkdir -p "$d" 2>/dev/null || true
    if [ -w "$d" ]; then ln -sf "$PWD/kde" "$d/kde"; BIN_DIR="$d"; break; fi
done
echo
echo "Installed $DEST/KDEDock.app and the kde command (in $BIN_DIR; make sure that folder is on your PATH)."
echo "Next, either open KDE Dock from Applications or run:"
echo "    kde permissions    # grant the macOS permissions, one at a time"
echo "    kde                # start the panel"
