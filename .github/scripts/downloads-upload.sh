#!/usr/bin/env bash
# Upload a prepared staging tree to https://downloads.madar-pos.cloud and have the
# box rebuild its manifest, retrying, and FAILING the step when it never works.
#
#   .github/scripts/downloads-upload.sh <staging-dir> <label>
#
# <staging-dir> is the tree to mirror (<product>/<version>/<files + .sha256>).
# Env: DOWNLOADS_SSH_KEY, DOWNLOADS_HOST, DOWNLOADS_KNOWN_HOSTS (secrets).
#
# Resume = re-run rsync. It skips every file already complete under its final
# name (-t keeps mtimes, --ignore-existing never replaces published bytes), and
# an attempt cut short leaves only rsync's hidden temp file, never a half file
# under a real name: NO --partial. The rebuild also lists a file only when its
# .sha256 names its bytes.
#
# 5 attempts, waits of 15, 30, 60, 120 s between them. Per attempt: rsync is
# bounded by `timeout 600` (and --timeout=120 for a stalled connection), the
# rebuild by `timeout 90`. Worst case about 61 minutes (5 x 690 s + 225 s).
set -euo pipefail
STAGE="$1"; LABEL="${2:-downloads}"
KEY="$RUNNER_TEMP/dl_key"; KH="$RUNNER_TEMP/dl_kh"
trap 'rm -f "$KEY" "$KH"' EXIT
install -m 600 /dev/null "$KEY"
printf '%s\n' "$DOWNLOADS_SSH_KEY" > "$KEY"
printf '%s\n' "$DOWNLOADS_KNOWN_HOSTS" > "$KH"
SSH="ssh -i $KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$KH -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"
WAITS=(15 30 60 120)
MAX=5
last=""
for ((i = 1; i <= MAX; i++)); do
  echo "Downloads publish ($LABEL): attempt $i of $MAX"
  # The box's gate takes only this rsync (jailed to its files/ folder) and "rebuild".
  if timeout 600 rsync -rt --ignore-existing --timeout=120 -e "$SSH" "$STAGE/" "madar-deploy@$DOWNLOADS_HOST:"; then
    if timeout 90 $SSH "madar-deploy@$DOWNLOADS_HOST" rebuild; then
      echo "Published $LABEL to https://downloads.madar-pos.cloud/"
      exit 0
    fi
    last="the upload finished but the box's rebuild failed"
  else
    last="rsync failed or timed out (exit $?)"
  fi
  echo "::warning::Downloads publish attempt $i of $MAX failed: $last"
  if ((i < MAX)); then
    w="${WAITS[$((i - 1))]}"
    echo "Retrying in ${w}s (files already uploaded are skipped)."
    sleep "$w"
  fi
done
msg="Could not publish $LABEL to downloads.madar-pos.cloud after $MAX attempts ($last). The GitHub Release exists and is fine. Re-run this workflow run's failed job once the box is reachable (GitHub runner IPs may be blocked at the VPS firewall), or publish by hand: stage the files as <product>/<version>/<name> with .sha256 sidecars, rsync -rt --ignore-existing them as madar-deploy, then run its rebuild."
echo "::error title=Downloads publish failed::$msg"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  { echo "### Downloads publish FAILED"; echo; echo "$msg"; } >> "$GITHUB_STEP_SUMMARY"
fi
exit 1
