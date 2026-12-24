#!/usr/bin/env bash
# Attach downloads.json to a release from its CI run, by hand: for a release made
# before the box pulled (2026-12-19), or one whose "Attach downloads.json" step
# failed. The box (madar-downloads-pull) then takes it within 5 minutes.
#
#   tool/downloads/attach-from-run.sh <run-id>            # stage, check, attach
#   tool/downloads/attach-from-run.sh <run-id> --dry-run  # stage and show, attach nothing
#
# It does what the release job does, with the same stage-downloads.sh (names,
# SHA-256) and attach-downloads.sh, over the release's OWN assets: exactly the
# bytes the box will download and check. From the run it takes only the signed
# Windows update (the `ota-release` artifact, a few KB, signed by CI) and the
# gate's verdict: the update goes out only when the gate job printed "gate
# verdict: passed" or "skipped-pre-ota" (tool/ota/gate.ps1), exactly as in CI,
# and only when it names the release's zip. Nothing is signed here. Needs gh
# (contents: write on the repo) and jq. Artifacts expire after the repo's
# retention (90 days); without the ota-release artifact no update goes out.
set -euo pipefail
RUN="${1:?usage: attach-from-run.sh <run-id> [--dry-run]}"; DRY="${2:-}"
R="${GITHUB_REPOSITORY:-Shawket4/madar}"
HERE="$(cd "$(dirname "$0")" && pwd)"; SCRIPTS="$HERE/../../.github/scripts"

info=$(gh run view "$RUN" -R "$R" --json headBranch,headSha,number,conclusion,jobs)
TAG=$(jq -r .headBranch <<< "$info")
case "$TAG" in
  dash-v*) P=dashboard; BASE=Madar-Dashboard; V="${TAG#dash-v}" ;;
  staff-v*) P=dawam; BASE=Dawam; V="${TAG#staff-v}" ;;
  kitchen-v*) P=kitchen; BASE=Madar-Kitchen; V="${TAG#kitchen-v}" ;;
  tayar-v*) P=tayar; BASE=Tayar; V="${TAG#tayar-v}" ;;
  v*) P=pos; BASE=Madar-POS; V="${TAG#v}" ;;
  *) echo "run $RUN is not a release tag run (ref $TAG)" >&2; exit 1 ;;
esac
gh release view "$TAG" -R "$R" --json tagName > /dev/null || { echo "no GitHub release $TAG" >&2; exit 1; }

# The gate's verdict, from its job log (the job output is not kept by the API).
VERDICT=""
gate=$(jq -r '.jobs[] | select(.name | startswith("Gate")) | .databaseId' <<< "$info" | head -1)
if [ -n "$gate" ]; then
  VERDICT=$(gh run view "$RUN" -R "$R" --job "$gate" --log 2>/dev/null | grep -oE 'gate verdict: [a-z-]+' | tail -1 | cut -d' ' -f3 || true)
  echo "gate job $gate: verdict '${VERDICT:-none}'"
fi

export RUNNER_TEMP; RUNNER_TEMP=$(mktemp -d)
trap 'rm -rf "$RUNNER_TEMP"' EXIT
# The release's own files (not downloads.json or a signed update put there before).
mkdir -p "$RUNNER_TEMP/artifacts" "$RUNNER_TEMP/ota"
mapfile -t names < <(gh release view "$TAG" -R "$R" --json assets --jq '.assets[].name' |
  grep -vxF downloads.json | grep -vE '[.]release[.]json([.]sig)?$')
for n in "${names[@]}"; do
  gh release download "$TAG" -R "$R" -p "$n" -D "$RUNNER_TEMP/artifacts"
done
if [ -n "$VERDICT" ]; then
  gh run download "$RUN" -R "$R" -n ota-release -D "$RUNNER_TEMP/ota" ||
    echo "no ota-release artifact on run $RUN: no Windows update goes out"
fi
TAG="$TAG" VERDICT="$VERDICT" GITHUB_RUN_ID="$RUN" GITHUB_RUN_NUMBER=$(jq -r .number <<< "$info") \
  GITHUB_SHA=$(jq -r .headSha <<< "$info") \
  "$SCRIPTS/stage-downloads.sh" "$P" "$BASE" "$V" "$RUNNER_TEMP/artifacts" "$RUNNER_TEMP/ota"
if [ "$DRY" = --dry-run ]; then
  echo "dry run: nothing attached"; exit 0
fi
GITHUB_REPOSITORY="$R" "$SCRIPTS/attach-downloads.sh" "$TAG" "$RUNNER_TEMP/dl-release"
