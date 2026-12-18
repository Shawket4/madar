#!/usr/bin/env bash
# Put what the downloads box pulls on the GitHub release: the signed Windows
# update (when stage-downloads.sh let it through), then downloads.json LAST.
#
#   .github/scripts/attach-downloads.sh <tag> [dl-release-dir]
#
# The box (tool/downloads/madar-downloads-pull, a timer every 5 minutes) takes
# a release only once downloads.json is on it, and checks every file against
# it, so this refuses to upload downloads.json until each asset it names is on
# the release with the size it names. Fails the step when that never holds:
# without downloads.json the release never reaches downloads.madar-pos.cloud.
#
# Env: GH_TOKEN (contents: write), GITHUB_REPOSITORY.
set -euo pipefail
TAG="$1"; REL="${2:-$RUNNER_TEMP/dl-release}"
M="$REL/downloads.json"
[ -f "$M" ] || { echo "::error::no $M (run stage-downloads.sh first)"; exit 1; }
R="${GITHUB_REPOSITORY:?}"

try() {
  local i
  for i in 1 2 3 4 5; do
    "$@" && return 0
    echo "::warning::attempt $i failed: $*"
    sleep $((i * 10))
  done
  return 1
}

# The signed update first: downloads.json names it.
mapfile -t extra < <(jq -r '.ota // {} | .release.asset // empty, .signature.asset // empty' "$M")
for a in "${extra[@]}"; do
  try gh release upload "$TAG" "$REL/$a" --clobber -R "$R"
done

# Every asset downloads.json names must be on the release, whole.
check() {
  local have want missing=""
  have=$(gh release view "$TAG" -R "$R" --json assets --jq '.assets[] | select(.state == "uploaded") | "\(.name) \(.size)"')
  while IFS= read -r want; do
    grep -qxF "$want" <<< "$have" || missing="$missing [$want]"
  done < <(jq -r '.files[], (.ota // {} | .release // empty), (.ota // {} | .signature // empty) | "\(.asset) \(.size)"' "$M")
  if [ -n "$missing" ]; then
    echo "::warning::not on release $TAG yet (name size):$missing"
    return 1
  fi
}
try check || { echo "::error::release $TAG lacks files downloads.json names: the box would never take it."; exit 1; }

try gh release upload "$TAG" "$M" --clobber -R "$R"
echo "Attached downloads.json to $TAG: downloads.madar-pos.cloud picks it up within about 5 minutes."
{
  echo "### Downloads"
  echo
  echo "\`downloads.json\` is on release \`$TAG\`; the box pulls it within about 5 minutes (https://downloads.madar-pos.cloud/)."
  echo "Windows update: $(jq -r 'if .ota == null then "none" elif .ota.release then "published (gate: \(.ota.verdict))" else "NOT published (gate: \(.ota.verdict))" end' "$M")."
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
