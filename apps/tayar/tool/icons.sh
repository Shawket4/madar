#!/usr/bin/env bash
# Resizes build/icon.png (tool/icon_test.dart) over every iOS and Android icon.
set -euo pipefail
cd "$(dirname "$0")/.."
# App Store icons may not carry an alpha channel; a trip through JPEG drops it.
sips -s format jpeg -s formatOptions best build/icon.png --out build/icon.jpg >/dev/null
for f in ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png android/app/src/main/res/mipmap-*/ic_launcher.png; do
  px=$(sips -g pixelWidth "$f" | awk '/pixelWidth/{print $2}')
  sips -s format png -z "$px" "$px" build/icon.jpg --out "$f" >/dev/null
done
