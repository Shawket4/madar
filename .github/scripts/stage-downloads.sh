#!/usr/bin/env bash
# Stage a release's files for https://downloads.madar-pos.cloud, and describe
# them for the box's puller (tool/downloads/madar-downloads-pull).
#
#   .github/scripts/stage-downloads.sh <product> <base-name> <version> <artifacts-dir> [ota-dir]
#
# Env: TAG (the release tag), VERDICT (the Windows update gate's verdict, when
# this release has a signed Windows update in <ota-dir>).
#
# Writes two trees under $RUNNER_TEMP:
#   dl/<product>/<version>/   the files under their downloads names, each with
#                             its .sha256 sidecar, plus the signed Windows
#                             update when the gate let it through: the working
#                             copy that the sizes and SHA-256s are read from.
#   dl-release/               what goes on the GitHub release beside its own
#                             files: the signed update (only when the gate let
#                             it through) and downloads.json, which names every
#                             release asset, its downloads name, size and
#                             SHA-256, and the gate's verdict. attach-downloads.sh
#                             uploads it LAST: the box takes a release only
#                             once downloads.json is there, so it never sees a
#                             release whose files are still uploading.
#
# <ota-dir> holds <base>-<version>-windows.zip.release.json + .sig, signed by
# tool/ota/make_release.py. It goes out only when VERDICT is `passed` or
# `skipped-pre-ota` (tool/ota/gate.ps1) AND it names this zip's bytes: the
# same rule the push path always had. The box never signs anything.
set -euo pipefail
P="$1"; BASE="$2"; V="$3"; ART="$4"; OTA="${5:-}"
TAG="${TAG:?TAG is the release tag}"
VERDICT="${VERDICT:-}"
out="$RUNNER_TEMP/dl/$P/$V"; rel="$RUNNER_TEMP/dl-release"
rm -rf "$out" "$rel"; mkdir -p "$out" "$rel"
entries="$rel/files.jsonl"; : > "$entries"
while IFS= read -r f; do
  b=$(basename "$f")
  case "$b" in
    *arm64-v8a*.apk) s=android-arm64.apk ;;
    *armeabi-v7a*.apk) s=android-armv7.apk ;;
    *.apk) s=android.apk ;;
    *.aab) s=android.aab ;;
    *.ipa) s=ios-unsigned.ipa ;;
    *macOS*.zip) s=macos.zip ;;
    *Windows*.zip) s=windows.zip ;;
    *.AppImage) s=linux-x86_64.AppImage ;;
    *) echo "::warning::not published to downloads (no name rule): $b"; continue ;;
  esac
  n="$BASE-$V-$s"
  if [ -e "$out/$n" ]; then
    echo "::error::two artifacts map to the downloads name $n"; exit 1
  fi
  cp "$f" "$out/$n"
  (cd "$out" && sha256sum "$n" > "$n.sha256")
  jq -cn --arg asset "$b" --arg name "$n" --argjson size "$(stat -c %s "$out/$n")" \
    --arg sha256 "$(cut -d' ' -f1 "$out/$n.sha256")" \
    '{asset: $asset, name: $name, size: $size, sha256: $sha256}' >> "$entries"
done < <(find "$ART" -type f | sort)
if [ ! -s "$entries" ]; then
  echo "::error::no file in $ART has a downloads name rule"; exit 1
fi

# The signed Windows update, when there is one and the gate let it through.
zip="$BASE-$V-windows.zip"
ota='null'
if [ -n "$VERDICT" ] || [ -f "$OTA/$zip.release.json" ]; then
  ota=$(jq -cn --arg v "${VERDICT:-none}" '{verdict: $v}')
fi
if [ -n "$OTA" ] && [ -f "$OTA/$zip.release.json" ] && [ -f "$OTA/$zip.release.json.sig" ]; then
  if [ "$VERDICT" != passed ] && [ "$VERDICT" != skipped-pre-ota ]; then
    echo "::warning::the update gate said '${VERDICT:-nothing}': the Windows update for $P $V is not published."
  elif [ -f "$out/$zip" ] && grep -q "\"sha256\":\"$(cut -d' ' -f1 "$out/$zip.sha256")\"" "$OTA/$zip.release.json"; then
    for x in "$zip.release.json" "$zip.release.json.sig"; do
      cp "$OTA/$x" "$out/$x"
      cp "$OTA/$x" "$rel/$x"
    done
    ota=$(jq -cn --arg v "$VERDICT" --arg zip "$zip" \
      --arg r "$zip.release.json" --argjson rs "$(stat -c %s "$rel/$zip.release.json")" \
      --arg rh "$(sha256sum "$rel/$zip.release.json" | cut -d' ' -f1)" \
      --arg g "$zip.release.json.sig" --argjson gs "$(stat -c %s "$rel/$zip.release.json.sig")" \
      --arg gh "$(sha256sum "$rel/$zip.release.json.sig" | cut -d' ' -f1)" \
      '{verdict: $v, zip: $zip,
        release: {asset: $r, size: $rs, sha256: $rh},
        signature: {asset: $g, size: $gs, sha256: $gh}}')
    echo "Windows update for $P $V goes out with its signature (gate: $VERDICT)."
  else
    echo "::error::the signed update does not name this Windows zip's bytes: the update is not published."
  fi
fi

jq -n --arg product "$P" --arg base "$BASE" --arg version "$V" --arg tag "$TAG" \
  --arg run_id "${GITHUB_RUN_ID:-}" --arg run_number "${GITHUB_RUN_NUMBER:-}" --arg sha "${GITHUB_SHA:-}" \
  --slurpfile files "$entries" --argjson ota "$ota" \
  '{schema: 1, product: $product, base: $base, version: $version, tag: $tag,
    run: {id: $run_id, number: $run_number, sha: $sha},
    files: $files, ota: $ota}' > "$rel/downloads.json"
rm -f "$entries"
ls -l "$out" "$rel"
cat "$rel/downloads.json"
