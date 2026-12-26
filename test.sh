#!/bin/bash
set -euo pipefail
app=build/小爱投音.app
clang -fobjc-arc -framework Foundation -Ibuild/lame-3.100/include test.m "$app/Contents/Frameworks/libmp3lame.0.dylib" -o build/relay-test
install_name_tool -change @executable_path/../Frameworks/libmp3lame.0.dylib @executable_path/libmp3lame.0.dylib build/relay-test
cp "$app/Contents/Frameworks/libmp3lame.0.dylib" build/
codesign --force --sign - build/relay-test
build/relay-test
codesign --verify --strict --deep "$app"
