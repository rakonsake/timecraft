#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed '/^swift build/,$d' build.sh | grep -v '^cd ' > "$tmp/sdk.sh"
source "$tmp/sdk.sh"
swiftc -parse-as-library -target "$(uname -m)-apple-macos14.0" -sdk "${SDKROOT:-$(xcrun --show-sdk-path)}" $(find Sources/TimeCraft -name '*.swift' ! -name TimeCraftApp.swift) tests/Regression.swift tests/TeamRegression.swift tests/TeamSpaceRegression.swift -o "$tmp/test"
TIMECRAFT_SUPPORT_DIR="$tmp/tc-fixture" "$tmp/test"
TIMECRAFT_SUPPORT_DIR="$tmp/tc-fixture-broken" "$tmp/test" broken
