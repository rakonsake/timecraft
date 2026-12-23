#!/bin/bash
# Builds TimeCraft.app into ./build/app.noindex (the .noindex folder keeps Spotlight and
# Launchpad from listing build copies next to the installed app). Needs Xcode or the Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

# With only the Command Line Tools (no Xcode), newer SDKs declare SwiftUI's @State as a
# macro whose plugin (SwiftUIMacros) ships only with Xcode. In that case use the newest
# installed SDK whose SwiftUI does not need that plugin.
if [ -z "${SDKROOT:-}" ] && [[ "$(xcode-select -p)" == *CommandLineTools* ]]; then
  for sdk in $(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX[0-9]*.sdk 2>/dev/null | sort -V -r); do
    if ! grep -rqs "StateMacro" "$sdk/System/Library/Frameworks/SwiftUICore.framework/Modules/"; then
      export SDKROOT="$sdk"
      echo "Using SDK: $SDKROOT"
      break
    fi
  done
fi

swift build -c release
BIN="$(swift build -c release --show-bin-path)/TimeCraft"

APP="build/app.noindex/TimeCraft.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TimeCraft"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Version comes from the VERSION file; build number = number of builds made from this folder.
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD_FILE=".build/build-number"
BUILD=$(( $(cat "$BUILD_FILE" 2>/dev/null || echo 0) + 1 ))
echo "$BUILD" > "$BUILD_FILE"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
echo "Version $VERSION (build $BUILD)"
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/"; fi
cp -R Resources/Sounds "$APP/Contents/Resources/Sounds"

# No Finder info or other extended attributes inside the bundle: strict signature checks reject them.
xattr -cr "$APP"
# Ad-hoc signature so macOS will run it locally.
codesign --force --deep --sign - "$APP"
echo "Built $APP"
echo "To install: cp -R \"$APP\" /Applications/"
