#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-build/TimeCraft.app}"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
test "$version" = "$(cat VERSION)"
codesign --verify --strict --deep "$app"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/TimeCraft.app"
ln -s /Applications "$stage/Applications"
cp "TIMECRAFT-0.8.md" "$stage/Getting Started.txt"
out="build/TimeCraft-$version.dmg"
hdiutil create -volname "TimeCraft $version" -srcfolder "$stage" -format UDZO "$out"
hdiutil verify "$out"
