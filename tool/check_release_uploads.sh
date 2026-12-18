#!/usr/bin/env bash
# No workflow uploads a release with `rsync --partial` (or `-P`, which implies
# it): an interrupted upload then stays under its final name, and the
# downloads box's next rebuild, by any product, lists the cut file (sweep
# 2026-12, ADMW-W2-10). Without it rsync renames only a whole file into place.
# A command split over lines with a trailing `\` is read as one line.
set -euo pipefail
cd "$(dirname "$0")/.."
hits=$(for f in .github/workflows/*.yml .github/scripts/*.sh; do
  awk -v f="$f" '
    { line = (cont ? cont " " : "") $0 }
    /\\[[:space:]]*$/ { sub(/\\[[:space:]]*$/, "", line); cont = line; next }
    { cont = ""; if (line ~ /^[^#]*rsync/ && line ~ /(--partial|[[:space:]]-[A-Za-z]*P)/) print f ": " line }
  ' "$f"
done)
if [[ -n "$hits" ]]; then
  echo "rsync --partial in a release upload (drop it):" >&2
  echo "$hits" >&2
  exit 1
fi
echo "OK: no partial rsync uploads"
