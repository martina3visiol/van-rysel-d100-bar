#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

bash build.sh
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
dmg="build/D100Bar-${version}-macOS-universal.dmg"
stage=$(mktemp -d "$PWD/build/dmg-stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT

ditto "build/D100 Bar.app" "$stage/D100 Bar.app"
cp LICENSE "$stage/LICENSE"

ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -format UDZO -volname "D100 Bar" -srcfolder "$stage" "$dmg"
hdiutil verify -quiet "$dmg"
shasum -a 256 "$dmg"
