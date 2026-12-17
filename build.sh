#!/usr/bin/env bash
# Builds "Second Dock.app" into ./build. Pass --install to copy it to /Applications and launch it.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Second Dock.app"

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/SecondDock" "$APP/Contents/MacOS/SecondDock"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null

echo "Built: $APP"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x SecondDock 2>/dev/null || true
    rm -rf "/Applications/Second Dock.app"
    cp -R "$APP" /Applications/
    open "/Applications/Second Dock.app"
    echo "Installed to /Applications and launched."
fi
