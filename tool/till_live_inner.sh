#!/usr/bin/env bash
# Inner half of till_live_checks.sh: runs with DATABASE_URL set by pg-any.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PORT_PG="$(printf '%s' "$DATABASE_URL" | sed -E 's#.*:([0-9]+)/.*#\1#')"
case "$PORT_PG" in 5435|5436) ;; *) echo "refusing Postgres :$PORT_PG" >&2; exit 2 ;; esac
PSQL=(psql -h localhost -p "$PORT_PG" -U apex)
NAME="till_live_$$"
DB="postgres://apex@localhost:$PORT_PG/$NAME"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
LOG="$(mktemp -t till_live_backend.XXXXXX)"
PID=""
SEED_PG="${TILL_LIVE_SEED:-postgres://apex@localhost:5436/d_walk}"
cleanup() {
  local st=$?
  if [[ -n "$PID" ]]; then kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; fi
  "${PSQL[@]}" -d postgres -qc "DROP DATABASE IF EXISTS \"$NAME\" WITH (FORCE)" >/dev/null 2>&1 || true
  if [[ $st -ne 0 ]]; then echo "backend log: $LOG" >&2; else rm -f "$LOG"; fi
  exit $st
}
trap cleanup EXIT INT TERM
"${PSQL[@]}" -d postgres -qc "CREATE DATABASE \"$NAME\" TEMPLATE template0"
# A seeded dev database (an org, a branch that can sell, a menu) is dumped READ-ONLY into the
# throwaway one; the backend then migrates it forward. $SEED_PG is a local test cluster.
echo "==> seeding $NAME from $SEED_PG"
pg_dump --no-owner "$SEED_PG" | "${PSQL[@]}" -d "$NAME" -q -v ON_ERROR_STOP=0 >/dev/null 2>&1 || true
echo "==> starting $BIN on :$PORT (db $NAME on :$PORT_PG)"
( cd "$MADAR_RUST" && \
  ASSET_URL_SECRET="$(openssl rand -hex 32)" JWT_SECRET="$(openssl rand -hex 32)" \
  MADAR_PIN_FINGERPRINT_KEY="$(openssl rand -hex 32)" MADAR_AUTHZ_SIGNING_KEY="$(openssl rand -hex 32)" \
  DATABASE_URL="$DB" BIND_ADDR="127.0.0.1:$PORT" MADAR_DISABLE_AUTO_TRANSLATION=1 \
  exec "$BIN" >"$LOG" 2>&1 ) &
PID=$!
for _ in $(seq 1 120); do
  curl -fs -o /dev/null "http://127.0.0.1:$PORT/health" && break
  kill -0 "$PID" 2>/dev/null || { echo "backend exited" >&2; tail -20 "$LOG" >&2; exit 1; }
  sleep 1
done
curl -fs -o /dev/null "http://127.0.0.1:$PORT/health"
q() { "${PSQL[@]}" -d "$NAME" -Atc "$1"; }
BRANCH="$(q "
  SELECT b.id FROM branches b JOIN organizations o ON o.id = b.org_id
   WHERE b.deleted_at IS NULL AND b.is_active AND o.is_active
     AND EXISTS (SELECT 1 FROM org_payment_methods m WHERE m.org_id = o.id AND m.is_active AND m.is_cash)
     AND EXISTS (SELECT 1 FROM menu_items i WHERE i.org_id = o.id AND i.is_active AND i.deleted_at IS NULL AND i.base_price > 0)
   ORDER BY b.created_at LIMIT 1")"
[[ -n "$BRANCH" ]] || { echo "the seed database has no branch that can sell" >&2; exit 1; }
echo "==> branch $BRANCH"
cd "$ROOT/rust-core"
export MADAR_OB_BASE="http://127.0.0.1:$PORT" MADAR_OB_DB="$DB" MADAR_OB_BRANCH="$BRANCH"
cargo test -p madar-core --features backend-tests --test outbox_pump_backend -- --ignored --nocapture --test-threads=1
echo "==> all passed"
