#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
product="$(swift build -c release --show-bin-path)/Fieldnotes"
app=".build/Fieldnotes.app"
icons=".build/Fieldnotes.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cp "$product" "$app/Contents/MacOS/Fieldnotes"
cp Packaging/Info.plist "$app/Contents/Info.plist"
swift Packaging/DrawIcon.swift "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/Fieldnotes.icns"
codesign --force --sign - --identifier local.fieldnotes.mac "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app"
