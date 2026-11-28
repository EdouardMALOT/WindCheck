#!/bin/zsh
# Builds WindCheck.app (release) into build/, signs it ad hoc.
# --install copies it to ~/Applications.
set -euo pipefail
cd "${0:A:h}/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/WindCheck"
APP="build/WindCheck.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/WindCheck"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    mkdir -p ~/Applications
    pkill -x WindCheck || true
    pkill -x AlmanarreWind || true            # before the rename
    rm -rf ~/Applications/AlmanarreWind.app
    rm -rf ~/Applications/WindCheck.app
    cp -R "$APP" ~/Applications/
    echo "Installed ~/Applications/WindCheck.app"
fi
