#!/usr/bin/env bash
# Mirror a release's files to https://downloads.madar-pos.cloud (rsync as the
# restricted madar-deploy user, then the box's `rebuild` of its page manifest
# and the update channels). Best effort: a missing secret or an unreachable
# box is a warning, never a failed release.
#
#   .github/scripts/publish-downloads.sh <product> <base-name> <version> <artifacts-dir> [ota-dir]
#
# <ota-dir> holds the signed Windows update (<base>-<version>-windows.zip
# .release.json + .sig, tool/ota/make_release.py), uploaded beside the zip
# only when the release gate let it through. The box promotes it to the
# update channels; nothing else reads it.
#
# --ignore-existing: a published version's bytes never change (immutable
# caching, and the signed SHA-256 names those bytes), so a re-run on the same
# tag adds what is missing and replaces nothing. No --partial: an interrupted
# upload leaves no half file under its final name.
#
# Env: DOWNLOADS_SSH_KEY, DOWNLOADS_HOST, DOWNLOADS_KNOWN_HOSTS (secrets).
set -euo pipefail
P="$1"; BASE="$2"; V="$3"; ART="$4"; OTA="${5:-}"
if [ -z "${DOWNLOADS_SSH_KEY:-}" ] || [ -z "${DOWNLOADS_HOST:-}" ] || [ -z "${DOWNLOADS_KNOWN_HOSTS:-}" ]; then
  echo "::warning::DOWNLOADS_SSH_KEY / DOWNLOADS_HOST / DOWNLOADS_KNOWN_HOSTS not all set: skipping the downloads.madar-pos.cloud upload."
  exit 0
fi
out="$RUNNER_TEMP/dl/$P/$V"; mkdir -p "$out"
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
    *) echo "::warning::not uploaded to downloads (no name rule): $b"; continue ;;
  esac
  n="$BASE-$V-$s"
  cp "$f" "$out/$n"
  (cd "$out" && sha256sum "$n" > "$n.sha256")
done < <(find "$ART" -type f)
zip="$BASE-$V-windows.zip"
if [ -n "$OTA" ] && [ -f "$OTA/$zip.release.json" ] && [ -f "$OTA/$zip.release.json.sig" ]; then
  if [ -f "$out/$zip" ] && grep -q "\"sha256\":\"$(sha256sum "$out/$zip" | cut -d' ' -f1)\"" "$OTA/$zip.release.json"; then
    cp "$OTA/$zip.release.json" "$OTA/$zip.release.json.sig" "$out/"
    echo "Windows update for $P $V goes up with its signature."
  else
    echo "::error::the signed update does not name this Windows zip's bytes: the update is not published."
  fi
fi
ls -l "$out"
install -m 600 /dev/null "$RUNNER_TEMP/dl_key"
printf '%s\n' "$DOWNLOADS_SSH_KEY" > "$RUNNER_TEMP/dl_key"
printf '%s\n' "$DOWNLOADS_KNOWN_HOSTS" > "$RUNNER_TEMP/dl_kh"
SSH="ssh -i $RUNNER_TEMP/dl_key -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$RUNNER_TEMP/dl_kh -o ConnectTimeout=20 -o ServerAliveInterval=30"
# The box's gate takes only this rsync (jailed to its files/ folder) and "rebuild".
if rsync -rt --ignore-existing -e "$SSH" "$RUNNER_TEMP/dl/" "madar-deploy@$DOWNLOADS_HOST:" \
   && $SSH "madar-deploy@$DOWNLOADS_HOST" rebuild; then
  echo "Published $P $V to https://downloads.madar-pos.cloud/"
else
  echo "::warning::downloads.madar-pos.cloud upload failed (box unreachable?). The GitHub release is unaffected."
fi
rm -f "$RUNNER_TEMP/dl_key"
