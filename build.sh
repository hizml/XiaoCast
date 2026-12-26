#!/bin/bash
set -eu
cd "$(dirname "$0")"
a=build/小爱投音.app
mkdir -p "$a/Contents/MacOS" "$a/Contents/Resources"
cp Info.plist "$a/Contents/"
cp server.py check.py "$a/Contents/Resources/"
clang -fobjc-arc -O2 -mmacosx-version-min=14.2 -framework CoreAudio -framework Cocoa main.m -o "$a/Contents/MacOS/XiaoCast"
codesign --force -s - "$a"
codesign --verify --strict "$a"
