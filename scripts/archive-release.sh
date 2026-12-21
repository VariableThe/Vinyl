#!/usr/bin/env bash
# Builds Vinyl.zip and Vinyl.zip.sha256, then checks the app inside the ZIP.
set -euo pipefail

cd "$(dirname "$0")/.."
version="${1:-}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Usage: $0 X.Y.Z" >&2
  exit 2
fi

rm -rf Vinyl.app Vinyl.zip Vinyl.zip.sha256
make app VERSION="$version"
ditto -c -k --norsrc --keepParent Vinyl.app Vinyl.zip

check="$(mktemp -d)"
trap 'rm -rf "$check"' EXIT
ditto -x -k Vinyl.zip "$check"
app="$check/Vinyl.app"
plist="$app/Contents/Info.plist"
plutil -lint "$plist"
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = com.aditya.Vinyl
test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$version"
test "$(lipo -archs "$app/Contents/MacOS/Vinyl")" = arm64
codesign --verify --deep --strict "$app"
shasum -a 256 Vinyl.zip | tee Vinyl.zip.sha256
