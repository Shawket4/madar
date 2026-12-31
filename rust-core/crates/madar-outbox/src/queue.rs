//! The outbox table: its shape, and every read and write of it.
//!
//! Moved out of the core's `store.rs` as it stood: the same statements, each
//! taking the store's one connection the same number of times. What stays with
//! the store: opening the file, `kv_atomic` (which may hold an enqueue back)
//! and telling the screens that a table changed.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, MutexGuard};

use rusqlite::{params, Connection, OptionalExtension};

use crate::{now_iso, now_ms};

/// The table and its first index, as `Store::open` creates them. The words
/// are kept by SQLite in every shop's file: never reword them.
pub const SCHEMA: &str = r#"
CREATE TABLE IF NOT EXISTS outbox (
  seq             INTEGER PRIMARY KEY AUTOINCREMENT,  -- global FIFO order
  id              TEXT NOT NULL UNIQUE,               -- client-minted uuid (dedups enqueue)
  op_type         TEXT NOT NULL,                      -- create_order | void_order | open_till | ...
  idempotency_key TEXT NOT NULL,                      -- in-body exactly-once token (dedups on the server)
  payload         TEXT NOT NULL,                      -- canonical request JSON
  event_at        TEXT NOT NULL,                      -- client real-event time (RFC3339)
  enqueued_at     TEXT NOT NULL,
  status          TEXT NOT NULL DEFAULT 'pending',    -- pending|inflight|acked|dead
  attempts        INTEGER NOT NULL DEFAULT 0,
  last_error      TEXT,
  server_id       TEXT,                               -- set on ack
  depends_on_seq  INTEGER,                            -- gate dependents (e.g. order after its open_till)
  next_attempt_at INTEGER NOT NULL DEFAULT 0,         -- epoch ms backoff gate (0 = ready now)
  synced_at       INTEGER,                            -- epoch ms when acked (recovery-log retention)
  user_id         TEXT,                               -- teller who enqueued (drain scopes to JWT holder)
  clock_offset_ms INTEGER,                            -- device→server skew at enqueue (correct-at-sync)
  shift_id        TEXT                                -- LEGACY (<= v0.6): never written since the tills rework
);
CREATE INDEX IF NOT EXISTS outbox_status_seq ON outbox(status, seq);
"#;

/// Idempotent column adds for stores created before the offline-orchestration
/// columns existed. `CREATE TABLE IF NOT EXISTS` won't alter an existing table,
/// so older DBs get the new columns here (errors on already-present columns are
/// expected and ignored).
pub const MIGRATIONS: &[&str] = &[
    "ALTER TABLE outbox ADD COLUMN next_attempt_at INTEGER NOT NULL DEFAULT 0",
    "ALTER TABLE outbox ADD COLUMN synced_at INTEGER",
    "ALTER TABLE outbox ADD COLUMN user_id TEXT",
    "ALTER TABLE outbox ADD COLUMN clock_offset_ms INTEGER",
    "ALTER TABLE outbox ADD COLUMN shift_id TEXT",
    // ── tills rework (TILLS_CONTRACT §4.3 / §10.3) ──
    "ALTER TABLE outbox ADD COLUMN till_id TEXT",
    "ALTER TABLE outbox ADD COLUMN device_id TEXT",
    "ALTER TABLE outbox ADD COLUMN entity_type TEXT",
    "ALTER TABLE outbox ADD COLUMN entity_id TEXT",
    // ── clearable refusals (DEFERRED_FEATURES_STATUS stream 11, part 2) ──
    // The capability a 403 refused this op for, so the till can list it under
    // "needs a manager" and re-send it with an approval. NULL for every other
    // dead-lettering (validation, 404, exhausted retries).
    "ALTER TABLE outbox ADD COLUMN refused_cap TEXT",
    // ── a Dawam punch the server keeps failing (staff review r2 S2) ──
    // Epoch ms of the first counted transient failure (a 5xx, or the server
    // dropping the connection while it answers /health). A punch is never
    // dropped for those; after an hour of them the person is told, and later
    // punches of another shift stop waiting behind it.
    "ALTER TABLE outbox ADD COLUMN failing_since INTEGER",
    // ── the clocks at enqueue (sweep T10, SYNC-U1) ──
    // The wall clock (epoch ms) and the boot clock (ms since the device
    // started, sleep included) when the op was queued. `wall − boot` moving
    // between enqueue and the drain is the wall clock having been changed,
    // which the skew re-base alone cannot see. NULL on older rows.
    "ALTER TABLE outbox ADD COLUMN enq_wall_ms INTEGER",
    "ALTER TABLE outbox ADD COLUMN enq_boot_ms INTEGER",
];

/// The backoff-gate index. After [`MIGRATIONS`]: it names `next_attempt_at`.
pub const DUE_INDEX: &str =
    "CREATE INDEX IF NOT EXISTS outbox_due ON outbox(status, next_attempt_at, seq)";

/// The indexes created after the column migrations (they name the new columns).
pub const POST_MIGRATION_SCHEMA: &str = r#"
CREATE INDEX IF NOT EXISTS outbox_till_seq ON outbox(till_id, status, seq);
CREATE INDEX IF NOT EXISTS outbox_entity ON outbox(entity_type, entity_id, status);
CREATE INDEX IF NOT EXISTS outbox_dep ON outbox(depends_on_seq);
"#;

/// How long a Dawam op may keep failing at the server before the person is
/// told and later shifts stop waiting behind it (staff review r2 S2).
pub const DAWAM_STUCK_MS: i64 = 60 * 60 * 1000;

/// And how many counted server failures it needs by then (review r3 N4): one
/// 502 followed by an hour offline, or a clock moved forward, is not "stuck".
pub const DAWAM_STUCK_ATTEMPTS: i64 = 4;

/// A live Dawam op of `alias` that has kept failing at the server since
/// before `before_ms` (the SQL both the queue rule and the notice read).
fn dawam_stuck_sql(alias: &str, before_ms: i64) -> String {
    format!(
        "{alias}.status IN ('pending','inflight') AND {alias}.failing_since IS NOT NULL \
         AND {alias}.failing_since <= {before_ms} AND {alias}.attempts >= {DAWAM_STUCK_ATTEMPTS}"
    )
}

/// An op to enqueue. `id` is the client uuid (re-enqueue with the same `id` is a
/// no-op, so retries/replays don't duplicate).
#[derive(Debug, Clone, Default, serde::Serialize, serde::Deserialize)]
pub struct NewOutboxOp {
    pub id: String,
    pub op_type: String,
    pub idempotency_key: String,
    pub payload: String,
    pub event_at: String,
    /// Gate: this op won't send until the op at this seq is acked.
    pub depends_on_seq: Option<i64>,
    /// The teller who enqueued it (the drain only sends the JWT holder's ops).
    pub user_id: Option<String>,
    /// Device→server clock skew (ms) captured at enqueue, for correct-at-sync.
    pub clock_offset_ms: Option<i64>,
    /// The till this op belongs to (per-till FIFO + close gating; None = till-less).
    pub till_id: Option<String>,
    /// The device that queued it (sent on the replay envelope).
    pub device_id: Option<String>,
    /// The synced entity this op changes, so a pull never clobbers it (§10.3 A3).
    pub entity_type: Option<String>,
    pub entity_id: Option<String>,
}

/// A queued outbox row.
#[derive(Debug, Clone, Default)]
pub struct OutboxItem {
    pub seq: i64,
    pub id: String,
    pub op_type: String,
    pub idempotency_key: String,
    pub payload: String,
    pub event_at: String,
    pub status: String,
    pub attempts: i64,
    pub last_error: Option<String>,
    pub server_id: Option<String>,
    pub depends_on_seq: Option<i64>,
    pub next_attempt_at: i64,
    pub user_id: Option<String>,
    pub clock_offset_ms: Option<i64>,
    pub till_id: Option<String>,
    pub device_id: Option<String>,
    pub entity_type: Option<String>,
    pub entity_id: Option<String>,
    /// The wall clock (epoch ms) when it was queued; None on older rows.
    pub enq_wall_ms: Option<i64>,
    /// The boot clock (`dawam::boot_ms`) when it was queued; None on older rows.
    pub enq_boot_ms: Option<i64>,
}

/// The store the outbox lives in: one SQLite file behind one lock.
pub trait Db {
    /// The store's only connection.
    fn lock(&self) -> MutexGuard<'_, Connection>;
}

/// The outbox of one store.
pub struct Outbox<'a>(pub &'a dyn Db);

impl Outbox<'_> {
    fn lock(&self) -> MutexGuard<'_, Connection> {
        self.0.lock()
    }

    /// [`enqueue_on`] the store's own connection.
    pub fn enqueue(&self, op: &NewOutboxOp) -> rusqlite::Result<i64> {
        enqueue_on(&self.lock(), op)
    }

    /// Upsert a state-TOGGLING LAN-mirror backup (kitchen bump/unbump on one line),
    /// keyed line-scoped so the LATEST tap wins: a repeated tap after an opposite
    /// one must OVERWRITE the backup, else the mirror replays a STALE direction if
    /// the originating device dies before its own primary op reaches the cloud.
    ///
    /// A still-re-sendable (pending/dead) row is replaced in place and re-armed. A
    /// row already sent (`acked`) or being sent (`inflight`) is replaced by a fresh
    /// row with a new seq, in one transaction: updating it in place left the newer
    /// tap unrecorded (sweep CORE-U7), and the drain's ack of the old seq now finds
    /// nothing to mark, so the newer tap is sent after it. Nothing depends on a
    /// mirror row's seq.
    pub fn upsert_mirror(&self, op: &NewOutboxOp) -> rusqlite::Result<()> {
        let conn = self.lock();
        let tx = conn.unchecked_transaction()?;
        tx.execute(
            "DELETE FROM outbox WHERE id=?1 AND status IN ('acked','inflight')",
            params![op.id],
        )?;
        tx.execute(
            "INSERT INTO outbox(id, op_type, idempotency_key, payload, event_at, enqueued_at,
                                depends_on_seq, user_id, clock_offset_ms, till_id,
                                device_id, entity_type, entity_id, enq_wall_ms, enq_boot_ms)
             VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15)
             ON CONFLICT(id) DO UPDATE SET
                payload=excluded.payload, op_type=excluded.op_type,
                idempotency_key=excluded.idempotency_key, event_at=excluded.event_at,
                status='pending', attempts=0, next_attempt_at=0, last_error=NULL, failing_since=NULL
             WHERE outbox.status IN ('pending','dead')",
            params![
                op.id,
                op.op_type,
                op.idempotency_key,
                op.payload,
                op.event_at,
                now_iso(),
                op.depends_on_seq,
                op.user_id,
                op.clock_offset_ms,
                op.till_id,
                op.device_id,
                op.entity_type,
                op.entity_id,
                now_ms(),
                crate::boot_ms()
            ],
        )?;
        tx.commit()?;
        Ok(())
    }

    /// Items ready to send NOW for the drain — `pending` AND past their backoff
    /// gate (`next_attempt_at <= now_ms`), in FIFO order. Scoped to `user_id`
    /// when given (a different teller's queued ops must sync under THEIR token,
    /// not the current holder's — legacy NULL-user rows are always included).
    pub fn due_for_sync(
        &self,
        now_ms: i64,
        user_id: Option<&str>,
    ) -> rusqlite::Result<Vec<OutboxItem>> {
        let conn = self.lock();
        let (sql, mapper): (String, _) = if let Some(uid) = user_id {
            (
                format!(
                    "SELECT {COLS} FROM outbox WHERE status='pending' AND next_attempt_at<=?1 \
                         AND (user_id IS NULL OR user_id=?2) ORDER BY seq ASC"
                ),
                Some(uid),
            )
        } else {
            (
                format!("SELECT {COLS} FROM outbox WHERE status='pending' AND next_attempt_at<=?1 ORDER BY seq ASC"),
                None,
            )
        };
        let mut stmt = conn.prepare(&sql)?;
        let rows: Vec<OutboxItem> = match mapper {
            Some(uid) => stmt
                .query_map(params![now_ms, uid], map_item)?
                .collect::<Result<Vec<_>, _>>()?,
            None => stmt
                .query_map(params![now_ms], map_item)?
                .collect::<Result<Vec<_>, _>>()?,
        };
        Ok(rows)
    }

    /// Drainable items (pending/inflight) in FIFO order — counts + the
    /// queued-orders projection. (Not backoff-gated; that's `due_for_sync`.)
    pub fn pending(&self) -> rusqlite::Result<Vec<OutboxItem>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(&format!(
            "SELECT {COLS} FROM outbox WHERE status IN ('pending','inflight') ORDER BY seq ASC"
        ))?;
        let rows: Vec<OutboxItem> = stmt
            .query_map([], map_item)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    pub fn pending_count(&self) -> rusqlite::Result<u32> {
        let n: i64 = self.lock().query_row(
            "SELECT COUNT(*) FROM outbox WHERE status IN ('pending','inflight')",
            [],
            |r| r.get(0),
        )?;
        Ok(n as u32)
    }

    /// Count of dead (exhausted/rejected) outbox rows — the "needs attention"
    /// signal for the sync chip. Acked rows are gone, so this is only the stuck set.
    pub fn dead_count(&self) -> rusqlite::Result<u32> {
        let n: i64 = self.lock().query_row(
            "SELECT COUNT(*) FROM outbox WHERE status = 'dead'",
            [],
            |r| r.get(0),
        )?;
        Ok(n as u32)
    }

    /// Every un-acked outbox row (pending/inflight/dead) in FIFO order — the
    /// sync-center read. Acked rows are hidden (nothing to act on).
    pub fn list_active(&self) -> rusqlite::Result<Vec<OutboxItem>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(
            &format!("SELECT {COLS} FROM outbox WHERE status IN ('pending','inflight','dead') ORDER BY seq ASC"))?;
        let rows: Vec<OutboxItem> = stmt
            .query_map([], map_item)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// The rows queued after `seq`, sent or not, oldest first: for a reader that
    /// follows the queue.
    pub fn queued_after(&self, seq: i64, limit: i64) -> rusqlite::Result<Vec<OutboxItem>> {
        let conn = self.lock();
        let mut stmt = conn.prepare_cached(&format!(
            "SELECT {COLS} FROM outbox WHERE seq > ?1 ORDER BY seq ASC LIMIT ?2"
        ))?;
        let rows = stmt.query_map([seq, limit], map_item)?;
        rows.collect()
    }

    /// Where a follower starts: before the oldest row not sent yet, else after
    /// the newest.
    pub fn follow_from(&self) -> rusqlite::Result<i64> {
        self.lock().query_row(
            "SELECT COALESCE( \
               (SELECT MIN(seq) - 1 FROM outbox WHERE status IN ('pending','inflight','dead')), \
               (SELECT MAX(seq) FROM outbox), 0)",
            [],
            |r| r.get(0),
        )
    }

    /// The same rows [`list_active`](Self::list_active) returns, narrowed to the
    /// given op types by SQL rather than by the caller.
    ///
    /// Every caller of `list_active` immediately discards all but one or two op
    /// types — but `payload` holds an entire cart for every queued sale, so on a
    /// till carrying a day of offline orders, looking for the handful of
    /// `cash_movement` or `void_order` rows was materializing every one of those
    /// carts into Rust strings and dropping them again. Pushing the predicate
    /// down means only the rows actually wanted are ever built.
    pub fn list_active_of_types(&self, op_types: &[&str]) -> rusqlite::Result<Vec<OutboxItem>> {
        if op_types.is_empty() {
            return Ok(Vec::new());
        }
        let conn = self.lock();
        let placeholders = vec!["?"; op_types.len()].join(",");
        let mut stmt = conn.prepare(&format!(
            "SELECT {COLS} FROM outbox \
             WHERE status IN ('pending','inflight','dead') AND op_type IN ({placeholders}) \
             ORDER BY seq ASC"
        ))?;
        let rows: Vec<OutboxItem> = stmt
            .query_map(rusqlite::params_from_iter(op_types.iter()), map_item)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// This device's fires and rounds, whatever became of them (a sent one is
    /// kept a while).
    pub fn fires(&self) -> rusqlite::Result<Vec<OutboxItem>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(&format!(
            "SELECT {COLS} FROM outbox WHERE op_type IN ('open_ticket','ticket_add_round') ORDER BY seq ASC"
        ))?;
        let rows = stmt
            .query_map([], map_item)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// Dead ops the server never gave an answer to: it kept failing until they
    /// were given up, so what they say happened stands (a refusal clears
    /// `failing_since`).
    pub fn dead_unanswered(&self) -> rusqlite::Result<Vec<OutboxItem>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(&format!(
            "SELECT {COLS} FROM outbox WHERE status='dead' AND failing_since IS NOT NULL"
        ))?;
        let rows = stmt
            .query_map([], map_item)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// The status of one row by seq (`None` if discarded).
    pub fn status_of_seq(&self, seq: i64) -> rusqlite::Result<Option<String>> {
        self.lock()
            .query_row("SELECT status FROM outbox WHERE seq=?1", [seq], |r| {
                r.get(0)
            })
            .optional()
    }

    /// The seq of the live (non-acked) op with this client `id`, for wiring a
    /// dependency at enqueue (e.g. an order onto its still-queued open_till).
    /// `None` when no such row exists or it's already acked (no gate needed).
    pub fn live_seq_of(&self, id: &str) -> rusqlite::Result<Option<i64>> {
        self.lock()
            .query_row(
                "SELECT seq FROM outbox WHERE id=?1 AND status IN ('pending','inflight','dead')",
                [id],
                |r| r.get(0),
            )
            .optional()
    }

    /// Reset every dead command back to `pending` (clearing its error + backoff)
    /// so the next drain retries it. Returns how many were requeued.
    pub fn requeue_dead(&self) -> rusqlite::Result<u32> {
        let n = self.lock().execute(
            "UPDATE outbox SET status='pending', last_error=NULL, attempts=0, next_attempt_at=0, failing_since=NULL WHERE status='dead'", [])?;
        Ok(n as u32)
    }

    /// [`Self::requeue_dead`] for these rows only: one bill sent again, and
    /// nothing else that waits for a person.
    pub fn requeue_dead_ids(&self, ids: &[String]) -> rusqlite::Result<u32> {
        let conn = self.lock();
        let mut n = 0;
        for id in ids {
            n += conn.execute(
                "UPDATE outbox SET status='pending', last_error=NULL, attempts=0, next_attempt_at=0, \
                 failing_since=NULL WHERE status='dead' AND id=?1",
                [id],
            )?;
        }
        Ok(n as u32)
    }

    /// Discard a single DEAD command by client id (the teller gives up on it).
    /// Only dead rows can be discarded — a pending/inflight op might still land.
    pub fn discard_dead(&self, id: &str) -> rusqlite::Result<bool> {
        let n = self.lock().execute(
            "DELETE FROM outbox WHERE id=?1 AND status='dead'",
            params![id],
        )?;
        Ok(n > 0)
    }

    /// Every op held behind a DEAD root — queued, never sent, and not lost.
    /// Returns `(client id, op_type)` oldest first.
    ///
    /// Two shapes of block, matching [`Self::must_wait`] exactly:
    /// * an op it needs dead-lettered ([`HELD`]);
    /// * a dead `open_till`/`open_shift` sits EARLIER in its till's FIFO, which
    ///   holds every later op of that till — `close_till` included.
    ///
    /// This used to count `create_order` only, so a wedged drawer close, a void,
    /// a cash movement or a ticket was blocked and INVISIBLE: the till showed a
    /// clean queue that never drained, and the close it was waiting on never
    /// came. Any op that can be blocked is now reported.
    pub fn blocked_by_dead_root(&self) -> rusqlite::Result<Vec<(String, String)>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(&format!(
            "{HELD} SELECT o.id, o.op_type FROM outbox o \
             WHERE o.status IN ('pending','inflight') AND ( \
                 o.seq IN (SELECT seq FROM held) \
              OR EXISTS (SELECT 1 FROM outbox e \
                          WHERE e.till_id=o.till_id AND e.seq<o.seq AND e.status='dead' \
                            AND e.op_type IN ('open_till','open_shift')) ) \
             ORDER BY o.seq ASC"
        ))?;
        let rows = stmt
            .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// G3 (TILLS_CONTRACT §4.4): true while a LOWER-seq order/void/cash/refund/settle
    /// for `till_id` is still pending or inflight (excluding `exclude_seq`, the close
    /// itself). A `dead` op, or one held behind it, does NOT hold the close: it
    /// surfaces in the stuck list and a late replay onto the closed till is accepted server-side (the server
    /// recomputes cash and reconciliation), so closing never deadlocks on it.
    pub fn has_live_till_writes(&self, till_id: &str, exclude_seq: i64) -> rusqlite::Result<bool> {
        let n: i64 = self.lock().query_row(
            &format!(
                "{HELD} SELECT COUNT(*) FROM outbox \
                 WHERE status IN ('pending','inflight') AND till_id=?1 AND seq<>?2 \
                   AND (?2 < 0 OR seq < ?2) AND seq NOT IN (SELECT seq FROM held) \
                   AND op_type NOT IN ('open_till','open_shift','close_till','close_shift','force_close_till')"
            ),
            params![till_id, exclude_seq],
            |r| r.get(0),
        )?;
        Ok(n > 0)
    }

    /// Requeue (dead → pending, clearing error + backoff) every dead op for one
    /// till — the retry for a dead `open_till` and everything waiting on it.
    pub fn requeue_dead_for_till(&self, till_id: &str) -> rusqlite::Result<u32> {
        let n = self.lock().execute(
            "UPDATE outbox SET status='pending', last_error=NULL, attempts=0, next_attempt_at=0, \
             failing_since=NULL WHERE status='dead' AND till_id=?1",
            params![till_id],
        )?;
        Ok(n as u32)
    }

    /// Every un-acked op of one till, FIFO.
    pub fn list_active_for_till(&self, till_id: &str) -> rusqlite::Result<Vec<OutboxItem>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(&format!(
            "SELECT {COLS} FROM outbox \
             WHERE status IN ('pending','inflight','dead') AND till_id=?1 ORDER BY seq ASC"
        ))?;
        let rows: Vec<OutboxItem> = stmt
            .query_map([till_id], map_item)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// Dead-letter counts per till (till-less ops under `""`), for the sync center.
    pub fn dead_count_by_till(&self) -> rusqlite::Result<Vec<(String, u32)>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(
            "SELECT COALESCE(till_id,''), COUNT(*) FROM outbox WHERE status='dead' \
             GROUP BY COALESCE(till_id,'') ORDER BY 1",
        )?;
        let rows = stmt
            .query_map([], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)? as u32))
            })?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// G1/G2 gating for one due op: `true` when it must wait this pass. The one
    /// rule: the drain asks nothing else about dependencies.
    /// - its explicit dependency is pending or in flight;
    /// - an op it needs was refused ([`HELD`]; it waits, it never cascades dead);
    /// - an EARLIER op of the same till is still pending/inflight (per-till FIFO;
    ///   a dead earlier op isolates itself, and what is held behind it, and does
    ///   not hold the till's queue, except a dead `open_till`, which holds every
    ///   op of its till);
    /// - it has no till, and an earlier tap on the same dish, table, booking,
    ///   transfer or cart has not landed yet: the last tap must land last;
    /// - it is a close and the till still has live writes (G3);
    /// - it is a settle and an earlier round or line void of the SAME bill is
    ///   still pending or in flight (SYNC-5). Not a dead one: a round that
    ///   died after the settle was queued must not hold the paid bill — and,
    ///   through the per-till FIFO, every later sale, movement and the close —
    ///   until someone discards it. The settle then lands and the server books
    ///   what the till took and flags the gap.
    pub fn must_wait(&self, item: &OutboxItem) -> rusqlite::Result<bool> {
        // The row's own dependency, not the copy's: a choice changed while the
        // pass was running may wait for something else now.
        let waits: bool = self.lock().query_row(
            &format!(
                "{HELD} SELECT EXISTS(SELECT 1 FROM held WHERE seq=?1) OR EXISTS( \
                   SELECT 1 FROM outbox WHERE status IN ('pending','inflight') \
                      AND seq=(SELECT depends_on_seq FROM outbox WHERE seq=?1))"
            ),
            [item.seq],
            |r| r.get(0),
        )?;
        if waits {
            return Ok(true);
        }
        if item.op_type == "settle_open_ticket" && self.bill_edit_in_flight(item)? {
            return Ok(true);
        }
        if self.bill_backup_in_flight(item)? {
            return Ok(true);
        }
        if self.named_in_flight(item)? {
            return Ok(true);
        }
        let Some(till) = item.till_id.as_deref() else {
            return self.earlier_tap_in_flight(item);
        };
        if till.starts_with("dawam:") {
            return self.dawam_must_wait(till, item.seq, now_ms() - DAWAM_STUCK_MS);
        }
        let conn = self.lock();
        // An earlier op that itself waits for this one (a sale charged again
        // after a refusal, `enqueue_on`) does not hold it.
        let blocking: i64 = conn.query_row(
            &format!(
                "{HELD} SELECT COUNT(*) FROM outbox WHERE till_id=?1 AND seq < ?2 AND ( \
                     (status IN ('pending','inflight') AND depends_on_seq IS NOT ?2 \
                      AND seq NOT IN (SELECT seq FROM held)) \
                     OR (status='dead' AND op_type IN ('open_till','open_shift')) )"
            ),
            params![till, item.seq],
            |r| r.get(0),
        )?;
        Ok(blocking > 0)
    }

    /// An earlier tap on something `item` touches too, pending or in flight.
    /// Per thing and not one line for all of them: one failing tap must not
    /// stop the whole floor and kitchen.
    fn earlier_tap_in_flight(&self, item: &OutboxItem) -> rusqlite::Result<bool> {
        if !TAPS.contains(&item.op_type.as_str()) {
            return Ok(false);
        }
        let mine = tapped(&item.payload);
        let conn = self.lock();
        let mut stmt = conn.prepare(&format!(
            "SELECT payload FROM outbox WHERE seq < ?1 AND status IN ('pending','inflight') \
               AND op_type IN ('{}')",
            TAPS.join("','")
        ))?;
        let earlier = stmt
            .query_map([item.seq], |r| r.get::<_, String>(0))?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(earlier
            .iter()
            .any(|p| tapped(p).iter().any(|t| mine.contains(t))))
    }

    /// One person's Dawam queue (staff review r2 S2, r3 S1): FIFO, so a
    /// check-out never overtakes its check-in, with two ways past an op the
    /// server has kept failing since before `stuck_before_ms`:
    /// - a stuck PING holds nothing (a location is never worth a punch);
    /// - a later SHIFT goes, all of it: every op carries its shift's key (the
    ///   id of the check-in or cover that opened it, `shift_key` in the
    ///   payload), and an earlier op of ANOTHER shift holds this one only
    ///   while its own shift has no stuck op. The held shift's ops still wait
    ///   for it, in order. Ops from before the key existed share one key, so
    ///   they keep plain FIFO.
    ///
    /// The server places each punch by its own time, so a later shift sent
    /// first changes nothing about the held one when it lands.
    fn dawam_must_wait(
        &self,
        till: &str,
        seq: i64,
        stuck_before_ms: i64,
    ) -> rusqlite::Result<bool> {
        let conn = self.lock();
        let key = |a: &str| format!("COALESCE(json_extract({a}.payload, '$.shift_key'), '')");
        let (ke, ks, km) = (key("e"), key("s"), key("m"));
        let (stuck_e, stuck_s) = (
            dawam_stuck_sql("e", stuck_before_ms),
            dawam_stuck_sql("s", stuck_before_ms),
        );
        let blocking: i64 = conn.query_row(
            &format!(
                "SELECT COUNT(*) FROM outbox e, (SELECT {km} AS k FROM outbox m WHERE m.seq = ?2) mine \
                  WHERE e.till_id = ?1 AND e.seq < ?2 AND e.status IN ('pending','inflight') \
                    AND NOT (e.op_type = 'dawam_ping' AND {stuck_e}) \
                    AND ({ke} = mine.k \
                         OR NOT EXISTS (SELECT 1 FROM outbox s WHERE s.till_id = ?1 AND s.seq <= e.seq \
                                          AND {ks} = {ke} AND {stuck_s}))"
            ),
            params![till, seq],
            |r| r.get(0),
        )?;
        Ok(blocking > 0)
    }

    /// An op on a bill (a round, a settle, a bill or line void) whose bill this
    /// device knows only from a peer's LAN copy waits, at drain time, while its
    /// backup of that peer's fire is on its way, so it never reaches the server
    /// before the bill (kitchen review rounds 2 and 3). Decided here and not by
    /// the op's one `depends_on_seq`: that may name the till's open or a new
    /// customer instead, and the backup can arrive after the op was queued. A
    /// dead backup holds nothing.
    fn bill_backup_in_flight(&self, item: &OutboxItem) -> rusqlite::Result<bool> {
        if !matches!(
            item.op_type.as_str(),
            "ticket_add_round" | "settle_open_ticket" | "void_ticket" | "void_ticket_line"
        ) {
            return Ok(false);
        }
        let Some(bill) = serde_json::from_str::<serde_json::Value>(&item.payload)
            .ok()
            .and_then(|v| {
                v.get("ticket_id")
                    .and_then(|t| t.as_str())
                    .map(str::to_string)
            })
        else {
            return Ok(false);
        };
        Ok(self
            .lock()
            .query_row(
                "SELECT 1 FROM outbox WHERE id=?1 AND status IN ('pending','inflight')",
                [format!("lanmirror:fire_open_ticket:{bill}")],
                |_| Ok(()),
            )
            .optional()?
            .is_some())
    }

    /// The bill, the sale or the new customer `item` names is still on its way
    /// from here. Asked at drain time and not only by `depends_on_seq`: that
    /// names one op, the last queued, and the ones before it need not have gone
    /// first (a fire waits for a customer put on its bill). A refused one holds
    /// nothing here.
    fn named_in_flight(&self, item: &OutboxItem) -> rusqlite::Result<bool> {
        let payload: serde_json::Value = serde_json::from_str(&item.payload).unwrap_or_default();
        let at = |p: &str| payload.pointer(p).and_then(|v| v.as_str());
        let (sale, customer) = match item.op_type.as_str() {
            "create_order" | "open_ticket" | "settle_open_ticket" => {
                (None, at("/request/customer_id"))
            }
            "award_loyalty_points" => (at("/request/order_key"), at("/request/customer_id")),
            "attach_customer" => (at("/order_id"), at("/customer_id")),
            "set_ticket_customer" => (at("/ticket_id"), at("/customer_id")),
            _ => return Ok(false),
        };
        // A bill's customer goes before its settle; the other two are about the
        // sale the settle makes.
        let settle = sale.filter(|_| item.op_type != "set_ticket_customer");
        self.lock().query_row(
            "SELECT EXISTS(SELECT 1 FROM outbox WHERE status IN ('pending','inflight') \
                AND id IN (?1, ?2 || ':settle', 'customer:' || ?3, \
                           'lanmirror:create_customer:' || ?3))",
            params![sale, settle, customer],
            |r| r.get(0),
        )
    }

    /// The fire, a round or a line void of `settle`'s bill queued before it and
    /// still pending or in flight.
    fn bill_edit_in_flight(&self, settle: &OutboxItem) -> rusqlite::Result<bool> {
        let ticket = |payload: &str| {
            serde_json::from_str::<serde_json::Value>(payload)
                .ok()
                .and_then(|v| {
                    v.get("ticket_id")
                        .and_then(|t| t.as_str())
                        .map(str::to_string)
                })
        };
        let Some(bill) = ticket(&settle.payload) else {
            return Ok(false);
        };
        // One bill, two ids: this device's own until the feed brings it, the
        // server's after.
        let server_id = |id: String| -> rusqlite::Result<String> {
            Ok(self.id_map_get("open_ticket", &id)?.unwrap_or(id))
        };
        let bill = server_id(bill)?;
        let conn = self.lock();
        let mut stmt = conn.prepare_cached(
            "SELECT payload FROM outbox WHERE seq < ?1 AND status IN ('pending','inflight') \
               AND op_type IN ('open_ticket','ticket_add_round','void_ticket_line')",
        )?;
        let payloads = stmt
            .query_map(params![settle.seq], |r| r.get::<_, String>(0))?
            .collect::<Result<Vec<_>, _>>()?;
        drop(stmt);
        drop(conn); // `id_map_get` takes it
        for id in payloads.iter().filter_map(|p| ticket(p)) {
            if server_id(id)? == bill {
                return Ok(true);
            }
        }
        Ok(false)
    }

    /// Mark an op inflight (about to hit the network) and answer it as it stands
    /// now, or `None` when it is not waiting any more: a pass listed it some
    /// time ago, and it may have been changed or taken away since. Crash
    /// recovery (`recover_inflight`) returns it to pending if we die before the
    /// ack.
    pub fn mark_inflight(&self, seq: i64) -> rusqlite::Result<Option<OutboxItem>> {
        self.lock()
            .query_row(
                &format!(
                    "UPDATE outbox SET status='inflight' WHERE seq=?1 AND status='pending' \
                     RETURNING {COLS}"
                ),
                params![seq],
                map_item,
            )
            .optional()
    }

    /// Crash recovery: any row stranded `inflight` (killed mid-request) goes back
    /// to `pending` so the drain retries it (idempotency makes the retry safe).
    pub fn recover_inflight(&self) -> rusqlite::Result<u32> {
        let n = self.lock().execute(
            "UPDATE outbox SET status='pending' WHERE status='inflight'",
            [],
        )?;
        Ok(n as u32)
    }

    pub fn mark_acked(&self, seq: i64, server_id: Option<&str>) -> rusqlite::Result<()> {
        self.lock().execute(
            "UPDATE outbox SET status='acked', server_id=?2, synced_at=?3 WHERE seq=?1",
            params![seq, server_id, now_ms()],
        )?;
        Ok(())
    }

    pub fn mark_dead(&self, seq: i64, error: &str) -> rusqlite::Result<()> {
        self.lock().execute(
            "UPDATE outbox SET status='dead', last_error=?2, refused_cap=NULL WHERE seq=?1",
            params![seq, error],
        )?;
        Ok(())
    }

    /// Dead-lettered because the server refused it for a permission (403), with
    /// the capability it wanted. Separate from [`Self::mark_dead`] so the till's
    /// "needs a manager" list can tell a refusal apart from a bad payload.
    pub fn mark_dead_refused(
        &self,
        seq: i64,
        error: &str,
        capability: &str,
    ) -> rusqlite::Result<()> {
        self.lock().execute(
            "UPDATE outbox SET status='dead', last_error=?2, refused_cap=?3 WHERE seq=?1",
            params![seq, error, capability],
        )?;
        Ok(())
    }

    /// Every op the server refused for a permission, oldest first, with that
    /// capability. Still in the queue — nothing was dropped.
    pub fn refused_ops(&self) -> rusqlite::Result<Vec<(OutboxItem, String)>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(&format!(
            "SELECT {COLS},refused_cap FROM outbox              WHERE status='dead' AND refused_cap IS NOT NULL ORDER BY seq ASC"
        ))?;
        let rows = stmt
            .query_map([], |r| Ok((map_item(r)?, r.get::<_, String>(20)?)))?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// Put a refused op back in the queue with an approval written into its
    /// payload. The retry budget starts over and the refusal mark is cleared.
    pub fn requeue_refused(&self, seq: i64, payload: &str) -> rusqlite::Result<()> {
        self.lock().execute(
            "UPDATE outbox SET status='pending', attempts=0, next_attempt_at=0,                     last_error=NULL, refused_cap=NULL, payload=?2, failing_since=NULL               WHERE seq=?1 AND status='dead'",
            params![seq, payload],
        )?;
        Ok(())
    }

    /// Rewrite a queued op's payload in place (a refused expense-advance tag
    /// dropped from a pay-out, D10). Its place in the queue is kept.
    pub fn set_payload(&self, seq: i64, payload: &str) -> rusqlite::Result<()> {
        self.lock().execute(
            "UPDATE outbox SET payload=?2 WHERE seq=?1",
            params![seq, payload],
        )?;
        Ok(())
    }

    /// Counted retry: bump attempts, set the next backoff gate, record the error.
    pub fn mark_retry(&self, seq: i64, error: &str, next_attempt_at: i64) -> rusqlite::Result<()> {
        self.lock().execute(
            "UPDATE outbox SET status='pending', attempts=attempts+1, last_error=?2, next_attempt_at=?3 WHERE seq=?1",
            params![seq, error, next_attempt_at])?;
        Ok(())
    }

    /// When an op first failed at the server (a counted transient failure):
    /// set once, kept until the op leaves the queue (staff review r2 S2).
    pub fn note_failing(&self, seq: i64, at_ms: i64) -> rusqlite::Result<()> {
        self.lock().execute(
            "UPDATE outbox SET failing_since = COALESCE(failing_since, ?2) WHERE seq = ?1",
            params![seq, at_ms],
        )?;
        Ok(())
    }

    /// [`Self::note_failing`], answering when the op first failed at the
    /// server (this failure's `at_ms` if it is the first).
    pub fn failing_since(&self, seq: i64, at_ms: i64) -> rusqlite::Result<i64> {
        Ok(self
            .lock()
            .query_row(
                "UPDATE outbox SET failing_since = COALESCE(failing_since, ?2) WHERE seq = ?1 \
             RETURNING failing_since",
                params![seq, at_ms],
                |r| r.get::<_, Option<i64>>(0),
            )?
            .unwrap_or(at_ms))
    }

    /// An attempt failed for a reason that is not the server (the network
    /// down, a session park, the server pacing us): the op is no longer
    /// "failing at the server" (review r3 N4).
    pub fn clear_failing(&self, seq: i64) -> rusqlite::Result<()> {
        self.lock().execute(
            "UPDATE outbox SET failing_since = NULL WHERE seq = ?1",
            params![seq],
        )?;
        Ok(())
    }

    /// The person's Dawam ops (pending or in flight) that have kept failing
    /// at the server since before `before_ms`: `(op_type, event_at)`, oldest
    /// first (staff review r2 S2).
    pub fn dawam_failing(
        &self,
        till_id: &str,
        before_ms: i64,
    ) -> rusqlite::Result<Vec<(String, String)>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(&format!(
            "SELECT o.op_type, o.event_at FROM outbox o WHERE o.till_id = ?1 AND {} ORDER BY o.seq",
            dawam_stuck_sql("o", before_ms)
        ))?;
        let rows = stmt
            .query_map(params![till_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
            })?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// Uncounted reschedule: a connectivity blip or a 401-park must never push an
    /// op toward `dead`, so it sets the next gate WITHOUT bumping attempts.
    pub fn mark_retry_no_count(&self, seq: i64, next_attempt_at: i64) -> rusqlite::Result<()> {
        self.lock().execute(
            "UPDATE outbox SET status='pending', next_attempt_at=?2 WHERE seq=?1",
            params![seq, next_attempt_at],
        )?;
        Ok(())
    }

    /// Clear the connectivity (no-count) backoff gate so a freshly-confirmed
    /// reconnect drains its backlog NOW instead of waiting out the ~15s network
    /// retry window. Only touches items rescheduled purely for connectivity
    /// (`attempts=0`, a positive gate) — a counted server-error backoff
    /// (`attempts>0`) keeps its exponential gate. Returns rows un-gated.
    pub fn clear_network_backoff(&self) -> rusqlite::Result<u32> {
        let n = self.lock().execute(
            "UPDATE outbox SET next_attempt_at=0 \
             WHERE status='pending' AND attempts=0 AND next_attempt_at>0",
            [],
        )?;
        Ok(n as u32)
    }

    /// The earliest `next_attempt_at` of a pending op that was NOT yet due at
    /// `after_ms` (the moment a drain pass took its list): when the outbox
    /// pump must look again. An op due at `after_ms` was in that pass's list;
    /// it went, or it waits on something no clock moves (a dependency, a dead
    /// root, its author signing in), and a timer for it would only spin.
    pub fn next_attempt_after(&self, after_ms: i64) -> rusqlite::Result<Option<i64>> {
        self.lock().query_row(
            "SELECT MIN(next_attempt_at) FROM outbox WHERE status='pending' AND next_attempt_at>?1",
            [after_ms],
            |r| r.get::<_, Option<i64>>(0),
        )
    }

    /// Drop acked recovery-log rows older than `cutoff_ms` (kept ~48h so a crash
    /// between server ack and local writes never loses the record).
    pub fn purge_acked_older_than(&self, cutoff_ms: i64) -> rusqlite::Result<u32> {
        let n = self.lock().execute(
            "DELETE FROM outbox WHERE status='acked' AND synced_at IS NOT NULL AND synced_at < ?1",
            params![cutoff_ms],
        )?;
        Ok(n as u32)
    }

    /// Drop the dead rows left by the five held-order ops that could only ever
    /// dead-letter (a parked draft is device-local; the backend has no
    /// held-order endpoints). Returns how many went.
    ///
    /// A one-time sweep for anyone who has been running v0.2.0, where every
    /// park wrote a permanent stuck row into the sync screen's list. Scoped to
    /// exactly those five op types: dead rows of any other kind are real
    /// failures someone may still need to see.
    pub fn purge_dead_held_ops(&self) -> rusqlite::Result<u32> {
        let n = self.lock().execute(
            "DELETE FROM outbox WHERE status='dead' AND op_type IN \
             ('park_held_order','claim_held_order','release_held_order', \
              'discard_held_order','complete_held_order')",
            [],
        )?;
        Ok(n as u32)
    }

    /// Drop every queued command. Only for an explicit destructive sign-out —
    /// offline shifts are real sales, so the default logout preserves them.
    pub fn wipe_outbox(&self) -> rusqlite::Result<()> {
        self.lock().execute("DELETE FROM outbox", [])?;
        Ok(())
    }

    pub fn id_map_get(
        &self,
        entity: &str,
        client_temp_id: &str,
    ) -> rusqlite::Result<Option<String>> {
        self.lock()
            .query_row(
                "SELECT server_id FROM id_map WHERE entity_type=?1 AND client_temp_id=?2",
                params![entity, client_temp_id],
                |r| r.get(0),
            )
            .optional()
    }
}

/// Insert one outbox op on `conn` (a plain connection or an open transaction),
/// idempotent on `id`; returns the row's `seq`. The caller emits the change.
/// Wake the outbox pump after every commit that changed an `outbox` row.
///
/// ONE notify for every path that queues, re-arms or removes an op: this
/// device's actions (`Store::enqueue`, `enqueue_on` inside a transaction, a
/// `kv_atomic` batch), a LAN peer's backup (`upsert_mirror`), a retry or a
/// requeue, a discarded root that frees its dependants. It is the connection's
/// own hook, so a new path cannot forget it (owner 2026-12-19: an edit queued
/// on the till sat "1 queued" because nothing woke a drain for it).
///
/// The update hook marks the transaction; the commit hook rings once it
/// commits, a rollback forgets it. The pump reads the store through this same
/// connection's lock, which the committing writer still holds, so it always
/// sees the committed row. The pump's OWN pass is not a wake: it decides for
/// itself whether to go round again (`pump.rs`).
pub fn install_outbox_hooks(conn: &mut Connection) -> rusqlite::Result<Arc<tokio::sync::Notify>> {
    let wake = Arc::new(tokio::sync::Notify::new());
    let dirty = Arc::new(AtomicBool::new(false));
    let marked = dirty.clone();
    conn.update_hook(Some(
        move |_: rusqlite::hooks::Action, _: &str, table: &str, _: i64| {
            if table == "outbox" && !crate::pump::in_pass() {
                marked.store(true, Ordering::Relaxed);
            }
        },
    ))?;
    let committed = dirty.clone();
    let ring = wake.clone();
    conn.commit_hook(Some(move || {
        if committed.swap(false, Ordering::Relaxed) {
            ring.notify_one();
        }
        false
    }))?;
    conn.rollback_hook(Some(move || dirty.store(false, Ordering::Relaxed)))?;
    Ok(wake)
}

/// Queue `op`; one already queued or done under the same id is left as it is.
///
/// Doing a thing again after the server refused it (a void with the right
/// manager, a booking at another table) is a new op: the refused one goes, and
/// what waited for it waits for the new one. A refused backup of a peer's op
/// stays refused: the peer's frames repeat by themselves.
pub fn enqueue_on(conn: &Connection, op: &NewOutboxOp) -> rusqlite::Result<i64> {
    let refused: Option<i64> = conn
        .query_row(
            "DELETE FROM outbox WHERE id=?1 AND status='dead' AND op_type<>'lan_mirror' \
             RETURNING seq",
            [&op.id],
            |r| r.get(0),
        )
        .optional()?;
    conn.execute(
        "INSERT INTO outbox(id, op_type, idempotency_key, payload, event_at, enqueued_at,
                            depends_on_seq, user_id, clock_offset_ms, till_id,
                            device_id, entity_type, entity_id, enq_wall_ms, enq_boot_ms)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15)
         ON CONFLICT(id) DO NOTHING",
        params![
            op.id,
            op.op_type,
            op.idempotency_key,
            op.payload,
            op.event_at,
            now_iso(),
            op.depends_on_seq,
            op.user_id,
            op.clock_offset_ms,
            op.till_id,
            op.device_id,
            op.entity_type,
            op.entity_id,
            now_ms(),
            crate::boot_ms()
        ],
    )?;
    let seq = conn.query_row("SELECT seq FROM outbox WHERE id=?1", [&op.id], |r| r.get(0))?;
    if let Some(refused) = refused {
        conn.execute(
            "UPDATE outbox SET depends_on_seq=?2 WHERE depends_on_seq=?1",
            params![refused, seq],
        )?;
    }
    Ok(seq)
}

/// Mark an op acked on `conn` (inside the fold transaction).
pub fn mark_acked_on(conn: &Connection, seq: i64, server_id: Option<&str>) -> rusqlite::Result<()> {
    conn.execute(
        "UPDATE outbox SET status='acked', server_id=?2, synced_at=?3 WHERE seq=?1",
        params![seq, server_id, now_ms()],
    )?;
    Ok(())
}

/// The column list every `OutboxItem` SELECT shares (kept in sync with `map_item`).
const COLS: &str = "seq,id,op_type,idempotency_key,payload,event_at,status,attempts,last_error,\
                    server_id,depends_on_seq,next_attempt_at,user_id,clock_offset_ms,till_id,\
                    device_id,entity_type,entity_id,enq_wall_ms,enq_boot_ms";

pub const OUTBOX_COLS: &str = COLS;

/// The queued ops that cannot go because one they need was refused, down the
/// whole chain, as `held(seq)`; a query follows it. An op needs the one it
/// depends on, and a payment its bill's fire. Two refusals hold less:
/// - a peer's op this device only backs up holds nothing (kitchen review round
///   3): nobody here made it, so nobody here would clear it, and the op gets
///   the server's own answer instead;
/// - a new customer holds what is about them (an edit, an attach), never a
///   sale, an order or a payment: the server books those without the customer.
///
/// Asked for every queued op of every pass: `+` keeps each step on the index of
/// `depends_on_seq`, or a till's refused open with a day's sales behind it is
/// read whole once for each of them.
pub const HELD: &str = "WITH RECURSIVE held(seq) AS ( \
       SELECT o.seq FROM outbox d CROSS JOIN outbox o \
        WHERE d.status='dead' AND d.op_type<>'lan_mirror' \
          AND o.depends_on_seq=d.seq AND +o.status IN ('pending','inflight') \
          AND NOT (d.op_type='create_customer' \
                   AND o.op_type IN ('create_order','open_ticket','settle_open_ticket')) \
       UNION ALL \
       SELECT o.seq FROM outbox d CROSS JOIN outbox o \
        WHERE d.status='dead' AND d.op_type='open_ticket' AND o.entity_id=d.id \
          AND o.op_type='settle_open_ticket' AND o.status IN ('pending','inflight') \
       UNION \
       SELECT o.seq FROM held h CROSS JOIN outbox o \
        WHERE o.depends_on_seq=h.seq AND +o.status IN ('pending','inflight'))";

/// Ops that say how one thing stands now, so two on the same thing must land
/// in the order they were tapped. None of them belongs to a till.
const TAPS: [&str; 15] = [
    "bump_kitchen",
    "unbump_kitchen",
    "send_cart_to_kitchen",
    "hold_table",
    "release_table",
    "set_table_stay",
    "clear_table",
    "swap_tables",
    "seat_booking",
    "booking_arrived",
    "unseat_booking",
    "no_show_booking",
    "create_table_transfer",
    "fulfill_table_transfer",
    "cancel_table_transfer",
];

/// The ids of what a tap touches: its dish, cart, booking or transfer, and
/// every table it names.
fn tapped(payload: &str) -> Vec<String> {
    let v: serde_json::Value = serde_json::from_str(payload).unwrap_or_default();
    [
        "/item_id",
        "/cart_key",
        "/booking_id",
        "/transfer_id",
        "/table_id",
        "/request/table_id",
        "/request/table_ids/0",
        "/freed/0",
        "/freed/1",
        "/request/table_a",
        "/request/table_b",
    ]
    .iter()
    .filter_map(|p| v.pointer(p)?.as_str().map(str::to_string))
    .collect()
}

/// [`map_item`] for other modules (the ledger backfill).
pub fn map_outbox_item(r: &rusqlite::Row<'_>) -> rusqlite::Result<OutboxItem> {
    map_item(r)
}

/// Map a row selected with `COLS` into an `OutboxItem`.
pub fn map_item(r: &rusqlite::Row<'_>) -> rusqlite::Result<OutboxItem> {
    Ok(OutboxItem {
        seq: r.get(0)?,
        id: r.get(1)?,
        op_type: r.get(2)?,
        idempotency_key: r.get(3)?,
        payload: r.get(4)?,
        event_at: r.get(5)?,
        status: r.get(6)?,
        attempts: r.get(7)?,
        last_error: r.get(8)?,
        server_id: r.get(9)?,
        depends_on_seq: r.get(10)?,
        next_attempt_at: r.get(11)?,
        user_id: r.get(12)?,
        clock_offset_ms: r.get(13)?,
        till_id: r.get(14)?,
        device_id: r.get(15)?,
        entity_type: r.get(16)?,
        entity_id: r.get(17)?,
        enq_wall_ms: r.get(18)?,
        enq_boot_ms: r.get(19)?,
    })
}
