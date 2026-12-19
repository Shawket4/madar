#!/usr/bin/env bash
# Release D live till checks (outbox pump + till-open strip) against a PREBUILT backend binary.
#
#   BIN=/home/apex/work/d/bin/madar-rust-<rev> MADAR_RUST=/path/to/MadarRust-checkout \
#     tool/till_live_checks.sh
#
# Uses a throwaway database on whichever local TEST Postgres is free (never :5432/:5433),
# via /home/apex/work/sweep/pg-any.sh; creates its own database, drops it after.
# TESTS="network_budget offline_replay" picks other backend test targets (default outbox_pump_backend).
# Never builds MadarRust. Needs CARGO_TARGET_DIR etc. in the environment (see the brief).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
: "${BIN:?prebuilt madar-rust binary}"
: "${MADAR_RUST:?MadarRust checkout (for its migrations)}"
exec /home/apex/work/sweep/pg-any.sh bash "$ROOT/tool/till_live_inner.sh"
