#!/bin/sh
set -eu
cd "$(dirname "$0")"
app="build/Shift Input.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp ShiftInput.icns "$app/Contents/Resources/"
swiftc -target "$(uname -m)-apple-macosx13.0" -module-cache-path build/module-cache ShiftInput.swift -o "$app/Contents/MacOS/ShiftInput"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
