#!/usr/bin/env bash
# Build the edition's till app.
#
#   tool/edition/build.sh --api https://api.example.com [--brand DIR] [--out DIR] macos|android|ios ...
#
# --brand  a folder like tool/edition/brand (the placeholder, the default)
# --out    where the build tree and the apps go (default: .edition beside this repo's checkout)
#
# Android is signed with android/key.properties when the build tree has one, else with the debug key.
# iOS and macOS are not signed for a store here.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
brand="$here/brand" out="$repo/../edition-build" api="" targets=()
while [ $# -gt 0 ]; do
  case "$1" in
    --brand) brand="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --api) api="$2"; shift 2 ;;
    macos | android | ios) targets+=("$1"); shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$api" ] && [ ${#targets[@]} -gt 0 ] || { sed -n '2,11p' "$0" >&2; exit 2; }
mkdir -p "$out" && out="$(cd "$out" && pwd)"
stage="$out/stage"
python3 "$here/stage.py" "$brand" "$stage"
set -a; . "$brand/brand.env"; set +a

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
# The compiler's list of what is in the app, for check.py.
build() {
  mkdir -p "$out/symbols/$1"
  flutter build "$@" --release --no-pub --obfuscate "--split-debug-info=$out/symbols/$1" "${defines[@]}" \
    "--extra-gen-snapshot-options=--print-instructions-sizes-to=$out/symbols/$1/sizes.json,--save-obfuscation-map=$out/symbols/$1/names.json"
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
  case "$t" in
    macos)
      build macos
      cp -R build/macos/Build/Products/Release/*.app "$out/macos/"
      bare "$out/macos"
      codesign --force --sign - --entitlements macos/Runner/Release.entitlements "$out"/macos/*.app
      ;;
    ios)
      build ios --no-codesign
      cp -R build/ios/iphoneos/*.app "$out/ios/"
      bare "$out/ios"
      ;;
    android)
      build apk --target-platform "${ANDROID_TARGETS:-android-arm64}"
      cp build/app/outputs/flutter-apk/app-release.apk "$out/android/"
      ;;
  esac
done
python3 "$here/check.py" "$out"
