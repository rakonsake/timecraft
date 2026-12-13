#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-build/app.noindex/TimeCraft.app}"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
test "$version" = "$(cat VERSION)"
codesign --verify --strict --deep "$app"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/TimeCraft.app"
ln -s /Applications "$stage/Applications"
cp "USER-GUIDE.md" "$stage/Getting Started.txt"
out="build/TimeCraft-$version.dmg"
hdiutil makehybrid -hfs -hfs-volume-name "TimeCraft $version" -o "$stage.dmg" "$stage"
trap 'rm -rf "$stage" "$stage.dmg"' EXIT
hdiutil convert "$stage.dmg" -format UDZO -o "$out"
hdiutil verify "$out"
