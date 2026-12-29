#!/usr/bin/env bash
# Build the edition's app for kitchen screens (apps/kitchen).
#
#   tool/edition/build-kitchen.sh [--api https://api.example.com] [--brand DIR] [--out DIR] android|ios|linux ...
#
# --brand, --api and --out are build.sh's; the names are KITCHEN_NAME, KITCHEN_NAME_AR and KITCHEN_ID of the brand's
# brand.env (without them: made from the till's).
#
# Android: an APK and the App Bundle, signed as build.sh signs (ANDROID_KEYSTORE and the rest), else with the debug key.
# iOS: the app, not signed for a store. Linux: an AppImage, on the oldest Ubuntu it is to run on.
# BUILD_NUMBER: the build's number, else 1.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
brand="$here/brand" out="$repo/../edition-kitchen-build" api="" targets=()
while [ $# -gt 0 ]; do
  case "$1" in
    --brand) brand="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --api) api="$2"; shift 2 ;;
    android | ios | linux) targets+=("$1"); shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
set -a; . "$brand/brand.env"; set +a
api="${api:-${API:-}}"
[ -n "$api" ] && [ ${#targets[@]} -gt 0 ] || { sed -n '2,12p' "$0" >&2; exit 2; }
mkdir -p "$out" && out="$(cd "$out" && pwd)"
stage="$out/stage"
python3 "$here/stage_kitchen.py" "$brand" "$stage"

app="$stage/apps/kitchen"
module="$app/modules/tapp-kitchen-core"
version="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["expo"]["version"])' "$app/app.json")"
# Read while the app's code and the core are compiled, under the names of the build tree.
export EXPO_PUBLIC_TAPP_API="$api" TAPP_API="$api" TAPP_APP_VERSION="$version"
RUSTUP_TOOLCHAIN="$(cd "$stage/rust-core" && rustup show active-toolchain | cut -d' ' -f1)"
export RUSTUP_TOOLCHAIN
CARGO_ENCODED_RUSTFLAGS="$(python3 "$here/remap.py" "$stage")"
export CARGO_ENCODED_RUSTFLAGS
cd "$app"
npm ci --no-audit --no-fund
for t in "${targets[@]}"; do
  rm -rf "${out:?}/$t" && mkdir -p "$out/$t"
  case "$t" in
    android)
      (cd "$module" && ../../node_modules/.bin/ubrn build android --config ubrn.config.yaml --release --and-generate)
      ./node_modules/.bin/expo prebuild -p android --clean
      if [ -n "${ANDROID_KEYSTORE:-}" ]; then
        trap 'rm -f "$app/android/key.properties"' EXIT
        (umask 077; printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=%s\nkeyPassword=%s\n' "$ANDROID_KEYSTORE" \
          "${ANDROID_KEYSTORE_PASSWORD//\\/\\\\}" "$ANDROID_KEY_ALIAS" "${ANDROID_KEY_PASSWORD//\\/\\\\}" > android/key.properties)
      fi
      (cd android && ./gradlew bundleRelease assembleRelease "-PversionCode=${BUILD_NUMBER:-1}" --no-daemon)
      cp android/app/build/outputs/apk/release/app-release.apk android/app/build/outputs/bundle/release/app-release.aab "$out/android/"
      ;;
    ios)
      (cd "$module" && ../../node_modules/.bin/ubrn build ios --config ubrn.config.yaml --release --and-generate)
      ./node_modules/.bin/expo prebuild -p ios --clean
      workspace="$(ls -d ios/*.xcworkspace)"
      xcodebuild -workspace "$workspace" -scheme "$(basename "$workspace" .xcworkspace)" -configuration Release -sdk iphoneos \
        -derivedDataPath ios/build CODE_SIGNING_ALLOWED=NO "CURRENT_PROJECT_VERSION=${BUILD_NUMBER:-1}" build
      cp -R ios/build/Build/Products/Release-iphoneos/*.app "$out/ios/"
      ;;
    linux)
      npm run desktop:build
      cp src-tauri/target/release/bundle/appimage/*.AppImage "$out/linux/"
      # An AppImage is one compressed file: for check_kitchen.py, our own program and its pages beside it.
      mkdir "$out/linux/bundle"
      cp -R src-tauri/target/release/kitchen-screen dist-desktop "$out/linux/bundle/"
      ;;
  esac
done
python3 "$here/check_kitchen.py" "$out"
