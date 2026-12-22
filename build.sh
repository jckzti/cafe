#!/bin/zsh
# Compila o Café e instala em /Applications. Uso: ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Café.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS"

swiftc -O -target arm64-apple-macos14.0 -o "$APP/Contents/MacOS/Cafe" Sources/*.swift
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

pkill -x Cafe 2>/dev/null && sleep 1 || true
rm -rf "/Applications/Café.app"
cp -R "$APP" /Applications/
open "/Applications/Café.app"
echo "Café instalado em /Applications"
