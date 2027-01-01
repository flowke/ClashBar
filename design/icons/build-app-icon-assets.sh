#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MASTERS="$ROOT/design/icons/peek-cat"
ASSETS="$ROOT/Sources/ClashBar/Resources/Assets.xcassets"
ICONSET="$ROOT/design/icons/ClashBar.iconset"
SOURCE="$ASSETS/BrandAppIcon.imageset/app-icon.png"
APP_MASTER="$MASTERS/app.svg"

if [ "$#" -gt 0 ]; then
  APP_MASTER="$MASTERS/palettes/$1.svg"
  if [ "$#" -ne 1 ] || [[ "$1" == *[!a-z-]* ]] || [ ! -f "$APP_MASTER" ]; then
    echo "Usage: $0 [orange|apricot|coral|camellia|mint|sky|wisteria]" >&2
    exit 2
  fi
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/clashbar-icons.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
WORK_ICONSET="$WORK_DIR/ClashBar.iconset"
MASTER_PNG="$WORK_ICONSET/icon_512x512@2x.png"
mkdir "$WORK_ICONSET"

# Rasterize at the intrinsic SVG dimensions before downsampling.
sips -s format png "$APP_MASTER" --out "$MASTER_PNG" >/dev/null

for size in 16 32 128 256 512; do
  for scale in 1 2; do
    pixels=$((size * scale))
    suffix=""
    if [ "$scale" = 2 ]; then suffix="@2x"; fi
    filename="icon_${size}x${size}${suffix}.png"
    if [ "$pixels" != 1024 ]; then
      sips -z "$pixels" "$pixels" "$MASTER_PNG" --out "$WORK_ICONSET/$filename" >/dev/null
    fi
  done
done

iconutil --convert icns "$WORK_ICONSET" --output "$WORK_DIR/ClashBar.icns"

mkdir -p "$ICONSET"
cp "$MASTER_PNG" "$SOURCE"
cp "$WORK_ICONSET/icon_512x512.png" "$ASSETS/BrandLogo.imageset/logo.png"
cp "$WORK_ICONSET/"*.png "$ICONSET/"
cp "$WORK_ICONSET/"*.png "$ASSETS/AppIcon.appiconset/"
cp "$WORK_DIR/ClashBar.icns" "$ROOT/design/icons/ClashBar.icns"

if [ "$#" -eq 1 ]; then
  cp "$APP_MASTER" "$MASTERS/app.svg"
  echo "Applied app icon palette: $1"
  exit 0
fi

for state in Run Sleep Tun Warning; do
  name=$(echo "$state" | tr '[:upper:]' '[:lower:]')
  sips -s format png "$MASTERS/$name.svg" --out "$ASSETS/Brand$state.imageset/icon-$name.png" >/dev/null
done
swift "$ROOT/design/icons/build-header-assets.swift"
echo "Prepared app, menu bar and panel icons from $MASTERS"
