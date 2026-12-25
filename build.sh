#!/bin/bash
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
app="$tmp/Usagi.app"
mkdir -p "$app/Contents/MacOS" "$tmp/Usagi.iconset"
cp Info.plist "$app/Contents/"
mkdir "$app/Contents/Resources"
cp Resources/*.svg Resources/*.txt "$app/Contents/Resources/"
for n in 16 32 128 256 512; do
 for scale in 1 2; do
  suffix=""
  if [ "$scale" = 2 ]; then suffix="@2x"; fi
  sips -z "$((n*scale))" "$((n*scale))" Resources/Usagi.png --out "$tmp/Usagi.iconset/icon_${n}x${n}${suffix}.png" >/dev/null
 done
done
iconutil -c icns "$tmp/Usagi.iconset" -o "$app/Contents/Resources/Usagi.icns"
swiftc -O -whole-module-optimization -target "$(uname -m)-apple-macos26.0" Sources/*.swift -o "$app/Contents/MacOS/Usagi"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [ -e Usagi.app ]; then
 test "$(defaults read "$PWD/Usagi.app/Contents/Info" CFBundleIdentifier)" = local.phuc.Usagi
 mv Usagi.app "$tmp/old.app"
fi
mv "$app" .
