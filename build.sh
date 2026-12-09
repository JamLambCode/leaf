#!/bin/sh
# Builds Leaf.app, installs it to ~/Applications and makes it the default app for .md files.
# Needs only the Xcode Command Line Tools (xcode-select --install). The editor bundle in
# mac/web is prebuilt; run `cd web && npm ci && node build.mjs` only after changing web/.
set -eu
cd "$(dirname "$0")"

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Xcode Command Line Tools missing: run xcode-select --install, then rerun this." >&2
  exit 1
fi

APP=build/Leaf.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling (first run can take a minute or two)..."
swiftc -O -swift-version 5 -module-name Leaf mac/main.swift \
  -framework Cocoa -framework WebKit -framework UniformTypeIdentifiers \
  -o "$APP/Contents/MacOS/Leaf"
cp mac/Info.plist "$APP/Contents/"
cp -R mac/web "$APP/Contents/Resources/web"

if [ -f mac/icon.png ]; then
  ICONSET=build/Leaf.iconset
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s mac/icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) mac/icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Leaf.icns"
fi

echo "Signing and installing..."
codesign --force --sign - "$APP"

DEST="$HOME/Applications"
mkdir -p "$DEST"
pkill -x Leaf 2>/dev/null || true
rm -rf "$DEST/Leaf.app"
cp -R "$APP" "$DEST/"

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/Leaf.app"
"$DEST/Leaf.app/Contents/MacOS/Leaf" --make-default

echo "Installed $DEST/Leaf.app ($(du -sh "$DEST/Leaf.app" | cut -f1))"
