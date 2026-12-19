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
start_backend() {
  ( cd "$MADAR_RUST" && \
    ASSET_URL_SECRET="$ASSET_S" JWT_SECRET="$JWT_S" MADAR_PIN_FINGERPRINT_KEY="$PIN_S" MADAR_AUTHZ_SIGNING_KEY="$AUTHZ_S" \
    DATABASE_URL="$DB" BIND_ADDR="127.0.0.1:$PORT" MADAR_DISABLE_AUTO_TRANSLATION=1 \
    exec "$BIN" >>"$LOG" 2>&1 ) &
  PID=$!
  for _ in $(seq 1 120); do
    curl -fs -o /dev/null "http://127.0.0.1:$PORT/health" && return 0
    kill -0 "$PID" 2>/dev/null || { echo "backend exited" >&2; tail -20 "$LOG" >&2; exit 1; }
    sleep 1
  done
}
stop_backend() { kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; PID=""; }
ASSET_S="$(openssl rand -hex 32)"; JWT_S="$(openssl rand -hex 32)"; PIN_S="$(openssl rand -hex 32)"; AUTHZ_S="$(openssl rand -hex 32)"
if [[ "${SEED_MODE:-schema}" == "data" ]]; then
  # The backend under test migrates an EMPTY database to ITS OWN schema (so an older backend gets an
  # older schema); then only the DATA of the seed database is copied in, row by row, columns by name
  # (rows of tables a newer schema widened are skipped). Read-only on the seed.
  echo "==> migrating $NAME with $BIN, then loading seed DATA from $SEED_PG"
  start_backend; stop_backend
  # Per table: copy the columns both schemas have (a newer schema's extra columns take their defaults).
  SRC=(psql "$SEED_PG" -Atq); DST=("${PSQL[@]}" -d "$NAME" -Atq)
  FAILED=0; COPIED=0
  for t in $("${DST[@]}" -c "SELECT table_name FROM information_schema.tables WHERE table_schema='public' AND table_type='BASE TABLE' AND table_name <> '_sqlx_migrations' ORDER BY 1"); do
    cols=$(LC_ALL=C comm -12 \
      <("${SRC[@]}" -c "SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name='$t' AND is_generated='NEVER' ORDER BY 1" | LC_ALL=C sort) \
      <("${DST[@]}" -c "SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name='$t' AND is_generated='NEVER' ORDER BY 1" | LC_ALL=C sort) \
      | sed 's/.*/"&"/' | paste -sd,)
    [[ -n "$cols" ]] || continue
    # Reference data the migrations already seeded is not copied again; rows only a newer
    # schema accepts (factory branches, newer org modules) are left out or reduced to the old values.
    sel="$cols"; where=""
    case "$t" in
      authz_grant_events|capabilities|customer_profile_backfill) continue ;;
      organizations) rep="'{pos,dawam}'::text[]"; sel="${cols//\"modules\"/$rep}" ;;
      branches) where="WHERE kind::text <> 'factory'" ;;
    esac
    if "${SRC[@]}" -c "COPY (SELECT $sel FROM public.\"$t\" $where) TO STDOUT" 2>/dev/null \
       | { echo "SET session_replication_role = replica; COPY public.\"$t\" ($cols) FROM STDIN;"; cat; echo '\.'; } \
       | "${DST[@]}" -v ON_ERROR_STOP=1 >/dev/null 2>/tmp/till_live_seed_$$.err; then COPIED=$((COPIED+1)); else FAILED=$((FAILED+1)); echo "    table $t not copied: $(head -c 160 /tmp/till_live_seed_$$.err | tr '\n' ' ')"; fi
  done
  rm -f /tmp/till_live_seed_$$.err
  # Sequences keep counting past the copied rows.
  "${DST[@]}" -c "SELECT setval('sync_changes_seq', COALESCE((SELECT max(seq) FROM sync_changes), 1))" >/dev/null
  echo "    tables copied: $COPIED, not copied: $FAILED"
else
  # A seeded dev database is dumped READ-ONLY into the throwaway one; the backend then migrates it forward.
  echo "==> seeding $NAME from $SEED_PG"
  pg_dump --no-owner "$SEED_PG" | "${PSQL[@]}" -d "$NAME" -q -v ON_ERROR_STOP=0 >/dev/null 2>&1 || true
fi
echo "==> starting $BIN on :$PORT (db $NAME on :$PORT_PG)"
start_backend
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
# offline_replay's fixture copies the org and PIN hash of a seeded 'RTeller' (PIN 1234).
q "INSERT INTO users (org_id, name, role, pin_hash)
   SELECT b.org_id, 'RTeller', 'teller'::public.user_role, crypt('1234', gen_salt('bf', 4))
     FROM branches b WHERE b.id = '$BRANCH'
      AND NOT EXISTS (SELECT 1 FROM users WHERE name = 'RTeller' AND role = 'teller')" >/dev/null
cd "$ROOT/rust-core"
export MADAR_OB_BASE="http://127.0.0.1:$PORT" MADAR_OB_DB="$DB" MADAR_OB_BRANCH="$BRANCH"
# offline_replay reads its own names for the same backend and database.
export MADAR_IT_BASE="$MADAR_OB_BASE" MADAR_IT_DB="$MADAR_OB_DB"
RC=0
for t in ${TESTS:-outbox_pump_backend}; do
  echo "==> $t"
  cargo test -p madar-core --features backend-tests --test "$t" -- ${FILTER:-} --ignored --nocapture --test-threads=1 || RC=1
done
[[ $RC -eq 0 ]] || exit 1
echo "==> all passed"
