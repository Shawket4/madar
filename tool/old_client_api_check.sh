#!/usr/bin/env bash
# Old-client API compatibility check (the old-till gate: tills are never forced
# to update, so every deploy must keep every released POS build working).
#
# POS v0.5.0, v0.5.1, v0.6.0 and v0.6.1 are checked against the shifts-era
# goldens. v0.13.0, v0.14.0 and v0.17.1 are checked against the three-track and
# gift loyalty responses in tool/old_client_api_check/loyalty_tracks/
# (tests/loyalty_tracks_parse.rs) instead of the till goldens.
#
# The FIELD releases (v0.19.0 to v0.31.0, every build in the field) are checked
# one per distinct pair of generated models (madar-api) and pinned madar-shared
# tag, by the patch named below; the other patches share its models:
#   v0.19.1  covers v0.19.0           (madar-api 6396166b, shared v0.16.0)
#   v0.20.1  covers v0.20.0           (madar-api 7589d5c5, shared v0.18.0)
#   v0.20.3  covers v0.20.2           (madar-api 7589d5c5, shared v0.19.3)
#   v0.21.7  covers v0.21.0 - v0.21.6 (madar-api 01129c25, shared v0.20.1/v0.20.2:
#                                      madar-catalog and madar-sync identical)
#   v0.22.1  covers v0.22.0           (madar-api 01129c25, shared v0.21.0)
#   v0.23.0                           (madar-api 5fcd122d, shared v0.22.0)
#   v0.24.1  covers v0.24.0           (madar-api 76b1b910, shared v0.24.0; no
#                                      envelope-building change between the two)
#   v0.25.0                           (madar-api b804a001, shared v0.25.0)
#   v0.26.0                           (madar-api b804a001, shared v0.26.0)
#   v0.27.0                           (madar-api 24473b52, shared v0.27.0)
#   v0.28.0                           (madar-api e505d431, shared v0.28.0)
#   v0.30.0  covers v0.29.0           (madar-api cc006305, shared v0.29.0)
#   v0.31.0                           (madar-api 4b31f5ae, shared v0.30.0)
# A new POS tag gets its own line here when its madar-api tree or its
# madar-shared tag is new (`git rev-parse <tag>:rust-core/crates/madar-api`).
#
# This checks out each release into a temp git worktree, builds a tiny harness
# against its madar-api crate (and, for a field release, the madar-catalog of
# the madar-shared tag its core pins), and:
#   1. (always) deserializes every golden backend response listed for that
#      release in the manifests of MadarRust/tests/fixtures/legacy_till_api/
#      and MadarRust/tests/fixtures/field_till_api/ into that release's models
#      (tests/golden_parse.rs, driven by each manifest's `clients` lists);
#   2. (--regen-envelopes) regenerates the /sync/replay envelopes that release's
#      core produces into MadarRust/tests/fixtures/legacy_replay/<release>/:
#      v0.5/v0.6 from src/bin/gen_envelopes.rs (that release's models, its
#      core's field assignments); a field release by running ITS OWN core's
#      `replay_fixture` test (one envelope per op it can queue, written by its
#      real `replay_envelope`), split one file per op.
#
# Usage:
#   tool/old_client_api_check.sh                      # check every release
#   tool/old_client_api_check.sh v0.23.0 v0.6.0       # some releases
#   tool/old_client_api_check.sh --field              # the field releases only
#   tool/old_client_api_check.sh --regen-envelopes    # also rewrite envelope fixtures
#   MADAR_RUST=/path/to/MadarRust GOLDEN_DIR=/dir FIELD_GOLDEN_DIR=/dir2 tool/old_client_api_check.sh
#   CLEAN_TARGET=1 ...   # empty CARGO_TARGET_DIR after each release (tight disks)
#   REQUIRE_FIELD=1 ...  # fail (not skip) a field release when MadarRust has no field goldens
#
# A failure means an old tablet would fail to decode a response (or a field
# release's prices would drop a menu row): fix the backend, never the golden.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MADAR_RUST="${MADAR_RUST:-$(cd "$ROOT/../MadarRust" && pwd)}"
GOLDEN_DIR="${GOLDEN_DIR:-$MADAR_RUST/tests/fixtures/legacy_till_api}"
FIELD_GOLDEN_DIR="${FIELD_GOLDEN_DIR:-$MADAR_RUST/tests/fixtures/field_till_api}"
TARGET="${CARGO_TARGET_DIR:-${TMPDIR:-/tmp}/old_client_api_check_target}"
SHARED_GIT="https://github.com/Shawket4/madar-shared"

# release label -> git ref : cargo feature
# v0.5.0 is checked against the goldens listed for v0.5.1 (a patch release on
# the same endpoints), with its own feature for where its models differ.
declare -a RELEASES=("v0.5.0:v0.5.0:v050" "v0.5.1:v0.5.1:v051" "v0.6.0:97c4a29:v060" "v0.6.1:v0.6.1:v061"
                     "v0.13.0:v0.13.0:v0130" "v0.14.0:v0.14.0:v0140" "v0.17.1:v0.17.1:v0171"
                     "v0.19.1:v0.19.1:v0191" "v0.20.1:v0.20.1:v0201" "v0.20.3:v0.20.3:v0203"
                     "v0.21.7:v0.21.7:v0217" "v0.22.1:v0.22.1:v0221" "v0.23.0:v0.23.0:v0230"
                     "v0.24.1:v0.24.1:v0241" "v0.25.0:v0.25.0:v0250"
                     "v0.26.0:v0.26.0:v0260" "v0.27.0:v0.27.0:v0270" "v0.28.0:v0.28.0:v0280"
                     "v0.30.0:v0.30.0:v0300" "v0.31.0:v0.31.0:v0310")
FIELD_FEATURES=" v0191 v0201 v0203 v0217 v0221 v0230 v0241 v0250 v0260 v0270 v0280 v0300 v0310 "

REGEN=0
ONLY=()
FIELD_ONLY=0
for a in "$@"; do
  case "$a" in
    --regen-envelopes) REGEN=1 ;;
    --field) FIELD_ONLY=1 ;;
    v[0-9]*.*)
      known=0
      for spec in "${RELEASES[@]}"; do [ "${spec%%:*}" = "$a" ] && known=1; done
      [ "$known" = 1 ] || { echo "unknown release $a" >&2; exit 2; }
      ONLY+=("$a") ;;
    -h|--help) sed -n 2,45p "$0"; exit 0 ;;
    *) echo "unknown arg $a" >&2; exit 2 ;;
  esac
done

TMP="$(mktemp -d "${TMPDIR:-/tmp}/old_client_api_check.XXXXXX")"
cleanup() {
  for d in "$TMP"/wt-*; do
    [ -d "$d" ] && git -C "$ROOT" worktree remove --force "$d" >/dev/null 2>&1 || true
  done
  git -C "$ROOT" worktree prune >/dev/null 2>&1 || true
  rm -rf "$TMP"
}
trap cleanup EXIT

wanted() {
  local label="$1" feat="$2"
  if [ "$FIELD_ONLY" = 1 ] && [[ "$FIELD_FEATURES" != *" $feat "* ]]; then return 1; fi
  [ "${#ONLY[@]}" = 0 ] && return 0
  local o
  for o in "${ONLY[@]}"; do [ "$o" = "$label" ] && return 0; done
  return 1
}

# How a release's madar-core pins madar-shared (its madar-catalog line): its
# `tag = "…"`, or the `rev = "…"` of one cut before the tag was.
shared_pin() {
  grep -m1 -oE 'madar-catalog = \{[^}]*(tag|rev) = "[^"]+"' "$1/rust-core/crates/madar-core/Cargo.toml" \
    | grep -oE '(tag|rev) = "[^"]+"'
}

# A field release's own envelopes: its core's `replay_fixture` test writes
# them (MADAR_WRITE_REPLAY_FIXTURE) into $MADAR_SHARED_DIR; split per op.
regen_field_envelopes() {
  local label="$1" wt="$2" out="$MADAR_RUST/tests/fixtures/legacy_replay/$1"
  local shared="$TMP/shared-$label"
  mkdir -p "$shared/crates/madar-sync/vectors"
  (cd "$wt/rust-core" && MADAR_WRITE_REPLAY_FIXTURE=1 MADAR_SHARED_DIR="$shared" CARGO_TARGET_DIR="$TARGET" \
     cargo test -q -p madar-core --lib replay_fixture) || return 1
  local written="$shared/crates/madar-sync/vectors/replay_current.json"
  [ -s "$written" ] || { echo "FAIL: $label's core wrote no envelopes" >&2; return 1; }
  rm -rf "$out"
  mkdir -p "$out"
  python3 - "$written" "$out" "$label" "$(git -C "$wt" rev-parse --short HEAD)" <<'PY'
import json, sys
src, out, label, sha = sys.argv[1:5]
doc = json.load(open(src))
seen = {}
for env in doc["envelopes"]:
    op = env["op"]
    n = seen.get(op, 0)
    seen[op] = n + 1
    name = op if n == 0 else f"{op}_{n + 1}"
    with open(f"{out}/{name}.json", "w") as f:
        json.dump(env, f, indent=2, sort_keys=True, ensure_ascii=False)
        f.write("\n")
with open(f"{out}/SOURCE.txt", "w") as f:
    f.write(f"POS {label} ({sha}): its madar-core `replay_fixture` test, run with\n"
            f"MADAR_WRITE_REPLAY_FIXTURE=1 by madar tool/old_client_api_check.sh --regen-envelopes.\n"
            f"{len(doc['envelopes'])} envelopes, one per op its outbox can queue.\n")
print(f"wrote {len(doc['envelopes'])} envelopes to {out}")
PY
}

status=0
for spec in "${RELEASES[@]}"; do
  IFS=: read -r label ref feat <<<"$spec"
  wanted "$label" "$feat" || continue
  echo "==> $label ($ref)"
  wt="$TMP/wt-$label"
  git -C "$ROOT" worktree add --detach "$wt" "$ref" >/dev/null
  h="$TMP/harness-$label"
  cp -R "$ROOT/tool/old_client_api_check" "$h"
  if [[ "$FIELD_FEATURES" == *" $feat "* ]] && [ ! -f "$FIELD_GOLDEN_DIR/manifest.json" ] && [ "$REGEN" = 0 ]; then
    # A MadarRust checkout from before the field goldens (fix/sweep-oldtill).
    if [ "${REQUIRE_FIELD:-0}" = 1 ]; then
      echo "FAIL: $label: $FIELD_GOLDEN_DIR has no manifest.json" >&2; status=1
    else
      echo "SKIP: $label: $FIELD_GOLDEN_DIR has no manifest.json (MadarRust predates the field goldens; REQUIRE_FIELD=1 fails instead)" >&2
    fi
    git -C "$ROOT" worktree remove --force "$wt" >/dev/null 2>&1 || true
    continue
  fi
  if [[ "$FIELD_FEATURES" == *" $feat "* ]]; then
    pin="$(shared_pin "$wt")"
    [ -n "$pin" ] || { echo "FAIL: $label pins no madar-shared" >&2; status=1; continue; }
    echo "    madar-shared $pin"
    sed -e "s#@MADAR_API@#$wt/rust-core/crates/madar-api#" -e "s#@SHARED_PIN@#$pin#" \
      "$h/Cargo.toml.in" >"$h/Cargo.toml"
    dirs="$GOLDEN_DIR:$FIELD_GOLDEN_DIR"
  else
    sed -e "s#@MADAR_API@#$wt/rust-core/crates/madar-api#" -e '/# field-only$/d' \
      "$h/Cargo.toml.in" >"$h/Cargo.toml"
    dirs="$GOLDEN_DIR"
  fi
  # Pin dependency versions to what that release actually shipped with.
  cp "$wt/rust-core/Cargo.lock" "$h/Cargo.lock"
  case "$feat" in
    v0130|v0140|v0171)
      if ! (cd "$h" && CARGO_TARGET_DIR="$TARGET" \
            cargo test -q --features "$feat" --test loyalty_tracks_parse -- --nocapture); then
        echo "FAIL: $label cannot decode the three-track loyalty responses" >&2
        status=1
      fi
      [ "${CLEAN_TARGET:-0}" = 1 ] && rm -rf "$TARGET"
      git -C "$ROOT" worktree remove --force "$wt" >/dev/null 2>&1 || true
      continue ;;
  esac
  if [ "$REGEN" = 1 ]; then
    if [[ "$FIELD_FEATURES" == *" $feat "* ]]; then
      regen_field_envelopes "$label" "$wt" || status=1
    else
      out="$MADAR_RUST/tests/fixtures/legacy_replay/$label"
      rm -rf "$out"
      (cd "$h" && CARGO_TARGET_DIR="$TARGET" cargo run -q --features "$feat" --bin gen_envelopes -- "$out")
    fi
  fi
  if ! (cd "$h" && GOLDEN_DIRS="$dirs" CARGO_TARGET_DIR="$TARGET" \
        cargo test -q --features "$feat" --test golden_parse -- --nocapture); then
    echo "FAIL: $label cannot decode the golden responses" >&2
    status=1
  fi
  [ "${CLEAN_TARGET:-0}" = 1 ] && rm -rf "$TARGET"
  git -C "$ROOT" worktree remove --force "$wt" >/dev/null 2>&1 || true
done
exit $status
