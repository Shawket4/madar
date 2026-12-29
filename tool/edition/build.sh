#!/usr/bin/env bash
# Build the edition's till app.
#
#   tool/edition/build.sh [--api https://api.example.com] [--brand DIR] [--out DIR] macos|android|ios|windows|linux ...
#
# --brand  a folder like tool/edition/brand (the placeholder, the default)
# --api    the server; without it, the API line of the brand's brand.env
# --out    where the build tree and the apps go (default: .edition beside this repo's checkout)
#
# Android: one APK, signed with the debug key. With ANDROID_KEYSTORE (a file), ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS
# and ANDROID_KEY_PASSWORD set: an APK for each kind of tablet and the App Bundle, signed with that key.
# iOS and macOS are not signed for a store here. Windows is built on Windows (Git Bash; RSVG_CONVERT names the program that
# draws the icons), Linux as an AppImage on the oldest Ubuntu it is to run on (tool/linux; APPIMAGE_TOOLS set).
# BUILD_NUMBER: the build's number in every app (3000 more in the signed Android files), else the one in pubspec.yaml.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
brand="$here/brand" out="$repo/../edition-build" api="" targets=()
while [ $# -gt 0 ]; do
  case "$1" in
    --brand) brand="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --api) api="$2"; shift 2 ;;
    macos | android | ios | windows | linux) targets+=("$1"); shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
set -a; . "$brand/brand.env"; set +a
api="${api:-${API:-}}"
[ -n "$api" ] && [ ${#targets[@]} -gt 0 ] || { sed -n '2,14p' "$0" >&2; exit 2; }
mkdir -p "$out" && out="$(cd "$out" && pwd)"
case "$(uname -s)" in
  # Paths as every Windows program reads them; there Python is `python`.
  MINGW* | MSYS*) out="$(cygpath -m "$out")"; python3() { python "$@"; } ;;
esac
stage="$out/stage"
python3 "$here/stage.py" "$brand" "$stage"

cd "$stage" && flutter pub get ${PUB_FLAGS:-}
# The bridge with the functions in added/: the edition's own bindings, never the committed ones.
(cd packages/rust_bridge && flutter_rust_bridge_codegen generate)

# No path of this machine, and no file name of a shared module, in the program. After the
# generator, which reads the code through the same compiler and trips over these.
flags="$(python3 "$here/remap.py" "$stage")"
export CARGO_ENCODED_RUSTFLAGS="$flags"
cd "$stage/apps/tapp"
defines=(--dart-define=EDITION=true "--dart-define=TAPP_API=$api" 
  "--dart-define=APP_NAME=$APP_NAME" "--dart-define=BRAND_INK=$BRAND_INK" "--dart-define=BRAND_PAPER=$BRAND_PAPER")
# build NAME ...: the compiler's list of what is in the app goes to symbols/NAME, for check.py.
build() {
  local to="$out/symbols/$1"; shift
  mkdir -p "$to"
  flutter build "$@" --release --no-pub --obfuscate "--split-debug-info=$to" "${defines[@]}" \
    ${number:+"--build-number=$number"} "--extra-gen-snapshot-options=--print-instructions-sizes-to=$to/sizes.json,--save-obfuscation-map=$to/names.json"
}
# Names of functions and files left in an Apple program: gone, and signed again with no one's key.
bare() {
  find "$1" -type f | while read -r f; do
    if file -b "$f" | grep -q 'Mach-O'; then strip -Sx "$f" 2>/dev/null; fi
  done
  find "$1" -name '*.framework' -prune -exec codesign --force --sign - {} \; 2>/dev/null
}
for t in "${targets[@]}"; do
  rm -rf "${out:?}/$t" && mkdir -p "$out/$t"
  number="${BUILD_NUMBER:-}"
  case "$t" in
    macos)
      build macos macos
      cp -R build/macos/Build/Products/Release/*.app "$out/macos/"
      bare "$out/macos"
      codesign --force --sign - --entitlements macos/Runner/Release.entitlements "$out"/macos/*.app
      ;;
    ios)
      build ios ios --no-codesign
      cp -R build/ios/iphoneos/*.app "$out/ios/"
      # Xcode builds the core in a folder of its own, not here: fetch the words it kept, for check.py.
      for d in ~/Library/Developer/Xcode/DerivedData/Runner-*; do
        [ "$(/usr/libexec/PlistBuddy -c 'Print WorkspacePath' "$d/info.plist" 2>/dev/null)" -ef ios/Runner.xcworkspace ] || continue
        mkdir -p "$out/words/tapp-core-ios/out"
        cp "$(find "$d" -path '*tapp-core*/out/i18n.rs' -print0 | xargs -0 ls -t | head -1)" "$out/words/tapp-core-ios/out/"
      done
      bare "$out/ios"
      ;;
    android)
      if [ -z "${ANDROID_KEYSTORE:-}" ]; then
        build apk apk --target-platform android-arm64
        cp build/app/outputs/flutter-apk/app-release.apk "$out/android/"
        continue
      fi
      trap 'rm -f "$stage/apps/tapp/android/key.properties"' EXIT
      (umask 077; printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=%s\nkeyPassword=%s\n' "$ANDROID_KEYSTORE" \
        "${ANDROID_KEYSTORE_PASSWORD//\\/\\\\}" "$ANDROID_KEY_ALIAS" "${ANDROID_KEY_PASSWORD//\\/\\\\}" > android/key.properties)
      # The APKs and the bundle carry one number, from 3000 up (.github/workflows/deploy.yml says why).
      number=$((${number:-$(sed -n 's/^version:.*+//p' pubspec.yaml)} + 3000))
      # One after the other: each writes a list of its own.
      for abi in arm64 arm; do
        rm -f build/app/outputs/flutter-apk/app-*-release.apk
        build "apk-$abi" apk --split-per-abi -P force-version-code-ignoring-abi=true --target-platform "android-$abi"
        cp build/app/outputs/flutter-apk/app-*-release.apk "$out/android/"
      done
      build aab appbundle --target-platform android-arm64,android-arm
      cp build/app/outputs/bundle/release/app-release.aab "$out/android/"
      # Two compilers wrote this one at once; the APKs' lists say the same.
      rm -r "$out/symbols/aab"
      ;;
    windows)
      build windows windows
      # The whole folder: the program does not start without what lies beside it.
      cp -R build/windows/x64/runner/Release/. "$out/windows/"
      ;;
    linux)
      build linux linux
      strip --strip-unneeded build/linux/x64/release/bundle/lib/lib*_frb.so
      version="$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)"
      bash "$stage/tool/linux/build-appimage.sh" pos "$version" "$out/linux"
      # For check.py: our own files, and what the package says of them. The rest in it is Ubuntu's.
      cp -R build/linux/x64/release/bundle "$out/linux/bundle"
      for part in 'usr/share/applications/*' 'apprun-hooks/*'; do
        (cd "$out/linux" && ./*.AppImage --appimage-extract "$part" > /dev/null)
      done
      ;;
  esac
done
python3 "$here/check.py" "$out"
