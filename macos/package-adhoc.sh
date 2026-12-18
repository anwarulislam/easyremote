#!/bin/bash
# Standalone testing build. Apple-signed releases use release.sh exclusively.
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -m)" == arm64 ]] || { echo 'Apple Silicon builder required' >&2; exit 1; }
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Packaging/Info.plist)
base="EasyRemote-${version}-arm64"
app="$PWD/.build/EasyRemote.app"
mkdir -p dist
../tailrtc/scripts/build_mbedtls_min.sh
SIGN_IDENTITY=- HARDENED_RUNTIME=0 EASYREMOTE_UI_TEST=0 ./build.sh --release
codesign --verify --deep --strict "$app"
codesign -dv --verbose=2 "$app" 2>&1 | grep '^Signature=adhoc$'
[[ "$(lipo -archs "$app/Contents/MacOS/EasyRemote")" == arm64 ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$version" ]]

staging=$(mktemp -d "$PWD/.build/installer.XXXXXX")
trap 'rm -r -- "$staging"' EXIT
ditto "$app" "$staging/EasyRemote.app"
ln -s /Applications "$staging/Applications"
hdiutil create -ov -volname EasyRemote -srcfolder "$staging" -fs HFS+ -fsargs "-c c=64,a=16,e=16" -layout NONE -format ULMO "dist/$base.dmg"
hdiutil verify "dist/$base.dmg"
ditto -c -k --norsrc --noextattr --keepParent "$app" "dist/$base.zip"
COPYFILE_DISABLE=1 tar -C .build -cJf "dist/$base.tar.xz" EasyRemote.app
echo "EasyRemote $version is ad hoc signed for testing and has no Apple notarization."
