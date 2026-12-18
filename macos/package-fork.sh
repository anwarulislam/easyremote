#!/bin/bash
# GitHub fork builds have no Developer ID or notarization credentials.
set -euo pipefail
cd "$(dirname "$0")"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Packaging/Info.plist)
base="$PWD/dist/TailRemote-$version-arm64"
app="$PWD/.build/TailRemote.app"
mkdir -p dist
../tailrtc/scripts/build_mbedtls_min.sh
SIGN_IDENTITY=- TAILREMOTE_UI_TEST=0 ./build.sh --release
codesign --verify --deep --strict "$app"
lipo "$app/Contents/MacOS/TailRemote" -verify_arch arm64
ditto -c -k --norsrc --noextattr --keepParent "$app" "$base.zip"
COPYFILE_DISABLE=1 tar -C .build -cf - TailRemote.app | xz -9e > "$base.tar.xz"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/TailRemote.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname TailRemote -srcfolder "$stage" -fs HFS+ -layout NONE -ov -format ULMO "$base.dmg"
hdiutil verify "$base.dmg"
