#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-build/app.noindex/TimeCraft.app}"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
test "$version" = "$(cat VERSION)"
codesign --verify --strict --deep "$app"
stage=$(mktemp -d)
mnt=""
cleanup() {
  if [ -n "$mnt" ]; then hdiutil detach "$mnt" -quiet || true; fi
  rm -rf "$stage"
}
trap cleanup EXIT
mkdir "$stage/root"
# --noextattr: no Finder info or other attributes, which strict signature checks reject.
ditto --noextattr --noqtn "$app" "$stage/root/TimeCraft.app"
ln -s /Applications "$stage/root/Applications"
cp "USER-GUIDE.md" "$stage/root/Getting Started.txt"
out="build/TimeCraft-$version.dmg"
# hdiutil create copies the folder into a new HFS+ image. (makehybrid, used before 0.9.7,
# added an empty com.apple.FinderInfo to every file, which broke strict signature checks.)
# hdiutil create sometimes fails with "Resource busy" when the disk-image service is still busy;
# it succeeds on a retry, so try up to three times.
for attempt in 1 2 3; do
  if hdiutil create -volname "TimeCraft $version" -srcfolder "$stage/root" -fs HFS+ -format UDZO -ov "$out"; then break; fi
  if [ "$attempt" = 3 ]; then echo "hdiutil create failed 3 times" >&2; exit 1; fi
  sleep 5
done
hdiutil verify "$out"

# Check the app as it will be installed: inside the image, and after copying it out.
mnt=$(mktemp -d "$stage/mnt.XXXX")
hdiutil attach "$out" -readonly -nobrowse -noautoopen -mountpoint "$mnt" -quiet
codesign --verify --strict --deep --verbose=1 "$mnt/TimeCraft.app"
ditto "$mnt/TimeCraft.app" "$stage/copied.app"
codesign --verify --strict --deep --verbose=1 "$stage/copied.app"
hdiutil detach "$mnt" -quiet
mnt=""
echo "Packaged $out (signature verified inside the image and after copying)"
