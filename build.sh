#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/D100 Bar.app"
icon="build/D100Icon.icns"
iconset="build/D100Icon.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [ ! -f "$icon" ] || [ Assets/D100Icon.png -nt "$icon" ]; then
    mkdir -p "$iconset"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" Assets/D100Icon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z "$double" "$double" Assets/D100Icon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$icon"
fi
for architecture in arm64 x86_64; do
    swiftc -swift-version 5 -O -parse-as-library -target "$architecture-apple-macosx13.0" \
        Sources/FTMS.swift Sources/Trainer.swift Sources/TrainerIcon.swift Sources/D100BarApp.swift \
        Sources/TrainerIdentity.swift Sources/PowerEdit.swift Sources/PowerShortcuts.swift Sources/PowerToast.swift \
        -o "build/D100Bar-$architecture"
done
xcrun lipo -create build/D100Bar-arm64 build/D100Bar-x86_64 -output "$app/Contents/MacOS/D100Bar"
architectures=$(xcrun lipo -archs "$app/Contents/MacOS/D100Bar")
[[ " $architectures " == *" arm64 "* && " $architectures " == *" x86_64 "* ]]
cp Info.plist "$app/Contents/Info.plist"
cp "$icon" "$app/Contents/Resources/D100Icon.icns"
cp LICENSE "$app/Contents/Resources/LICENSE"

codesign --force --sign - --identifier it.traininglife.D100Bar "$app"
codesign --verify --strict "$app"
file "$app/Contents/MacOS/D100Bar"
printf '%s\n' "Built: $app"
