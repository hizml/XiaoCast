#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
a=build/小爱投音.app
l=build/lame-3.100
test -f "$l/libmp3lame/.libs/libmp3lame.0.dylib" || bash lame.sh
mkdir -p "$a/Contents/"{MacOS,Resources,Frameworks}
cp Info.plist "$a/Contents/"
cp "$l/COPYING" "$a/Contents/Resources/LAME-COPYING"
cp "$l/LICENSE" "$a/Contents/Resources/LAME-LICENSE"
cp build/lame.tar.gz "$a/Contents/Resources/lame-3.100.tar.gz"
cp lame.sh "$a/Contents/Resources/"
lib="$a/Contents/Frameworks/libmp3lame.0.dylib"
cp "$l/libmp3lame/.libs/libmp3lame.0.dylib" "$lib"
install_name_tool -id @executable_path/../Frameworks/libmp3lame.0.dylib "$lib"
clang -fobjc-arc -O2 -mmacosx-version-min=14.2 -framework Foundation -I"$l/include" relay.m "$lib" -o "$a/Contents/MacOS/Relay"
clang -fobjc-arc -O2 -mmacosx-version-min=14.2 -framework CoreAudio -framework Cocoa main.m -o "$a/Contents/MacOS/XiaoCast"
for file in "$lib" "$a/Contents/MacOS/Relay" "$a"; do
 codesign --force -s - "$file"
done
codesign --verify --deep --strict "$a"
