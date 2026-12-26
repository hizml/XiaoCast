#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
flavor=adhoc
if [[ "${1:-}" = private ]]; then flavor=private; fi
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/小爱投音.app"
ditto build/小爱投音.app "$app"
image="build/XiaoCast-arm64-$flavor.dmg"
if [[ $flavor = private ]]; then
  identity=$(security find-identity -v -p codesigning | awk '/Developer ID Application:/{print $2;exit}')
  test -n "$identity"
  for part in "$app/Contents/Frameworks/libmp3lame.0.dylib" "$app/Contents/MacOS/Relay" "$app"; do
    codesign --force --sign "$identity" --options runtime --timestamp "$part"
  done
else
  for part in "$app/Contents/Frameworks/libmp3lame.0.dylib" "$app/Contents/MacOS/Relay" "$app"; do
    codesign -dv --verbose=4 "$part" 2>&1 | grep -q 'Signature=adhoc'
  done
fi
codesign --verify --deep --strict "$app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -volname XiaoCast -srcfolder "$stage" -format UDZO "$image"
if [[ $flavor = private ]]; then
  codesign --sign "$identity" --timestamp "$image"
  codesign --verify --strict "$image"
fi
hdiutil verify "$image" >/dev/null
