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
chmod +x kde
chmod +x kde
for d in /opt/homebrew/bin /usr/local/bin "$HOME/.local/bin"; do
    mkdir -p "$d" 2>/dev/null || true
    if [ -w "$d" ]; then ln -sf "$PWD/kde" "$d/kde"; BIN_DIR="$d"; break; fi
done
echo
echo "Built. The kde command is linked in $BIN_DIR (make sure that folder is on your PATH)."
echo "Next:"
echo "    kde permissions    # grant the macOS permissions, one at a time"
echo "    kde                # start the panel"
