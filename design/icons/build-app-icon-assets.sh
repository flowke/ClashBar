#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MASTERS="$ROOT/design/icons/peek-cat"
ASSETS="$ROOT/Sources/ClashBar/Resources/Assets.xcassets"
ICONSET="$ROOT/design/icons/ClashBar.iconset"
SOURCE="$ASSETS/BrandAppIcon.imageset/app-icon.png"

# Rasterize at the intrinsic SVG dimensions before downsampling.
sips -s format png "$MASTERS/app.svg" --out "$SOURCE" >/dev/null
sips -z 512 512 "$SOURCE" --out "$ASSETS/BrandLogo.imageset/logo.png" >/dev/null
mkdir -p "$ICONSET"

for size in 16 32 128 256 512; do
  for scale in 1 2; do
    pixels=$((size * scale))
    suffix=""
    if [ "$scale" = 2 ]; then suffix="@2x"; fi
    filename="icon_${size}x${size}${suffix}.png"
    if [ "$pixels" = 1024 ]; then
      cp "$SOURCE" "$ICONSET/$filename"
    else
      sips -z "$pixels" "$pixels" "$SOURCE" --out "$ICONSET/$filename" >/dev/null
    fi
    cp "$ICONSET/$filename" "$ASSETS/AppIcon.appiconset/$filename"
  done
done

iconutil --convert icns "$ICONSET" --output "$ROOT/design/icons/ClashBar.icns"

for state in Run Sleep Tun Warning; do
  name=$(echo "$state" | tr '[:upper:]' '[:lower:]')
  sips -s format png "$MASTERS/$name.svg" --out "$ASSETS/Brand$state.imageset/icon-$name.png" >/dev/null
done
swift "$ROOT/design/icons/build-header-assets.swift"
echo "Prepared app, menu bar and panel icons from $MASTERS"
