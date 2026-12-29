//! Local store — embedded SQLite (PLAN §8). The source of truth the UI reads
//! from, online or offline:
//!   - `kv`          : read-through mirror (canonical wire JSON per key),
//!   - `outbox`      : the durable, append-only command queue (global FIFO `seq`),
//!   - `id_map`      : the client-temp-id ↔ server-id bridge for reconciliation,
//!   - `sync_cursors`: per-stream high-water mark for days-offline catch-up,
//!   - `sentry_outbox`: the durable crash/error-report queue (see `crate::obs`).
//!
//! A single writer behind a `Mutex` (FFI calls serialize here); WAL gives
//! snapshot-consistent reads. `db_path == ""` opens in-memory (tests / first boot).

use madar_time::ext::*;
use std::collections::{BTreeMap, HashMap};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::ThreadId;
use std::time::Duration;

use rusqlite::{params, Connection, OptionalExtension};

use crate::error::CoreResult;

const SCHEMA: &str = r#"
CREATE TABLE IF NOT EXISTS kv (
  k          TEXT PRIMARY KEY,
  v          TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

-- Binary cache (e.g. the org logo PNG for receipt printing). Separate from `kv`
-- because that column is TEXT; this one is a real BLOB.
CREATE TABLE IF NOT EXISTS blob (
  k          TEXT PRIMARY KEY,
  v          BLOB NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS id_map (
  entity_type    TEXT NOT NULL,
  client_temp_id TEXT NOT NULL,
  server_id      TEXT NOT NULL,
  PRIMARY KEY (entity_type, client_temp_id)
);
CREATE INDEX IF NOT EXISTS id_map_server ON id_map(entity_type, server_id);

CREATE TABLE IF NOT EXISTS sync_cursors (
  stream          TEXT PRIMARY KEY,
  last_server_seq INTEGER NOT NULL DEFAULT 0
);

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

-- The Sentry envelope queue. A POS terminal's NORMAL state is offline, and
-- sentry-rust has no persistence of its own: an in-memory transport would lose
-- every crash report a terminal produced between one uplink and the next (i.e.
-- exactly the reports we care about). So error reports get the same treatment as
-- money: written to disk first, drained later. Deliberately a SEPARATE table from
-- `outbox` — telemetry must never share a FIFO, a retry budget or a dependency
-- gate with sales commands, and must never be able to block them.
CREATE TABLE IF NOT EXISTS sentry_outbox (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,  -- FIFO (oldest = smallest)
  envelope        BLOB NOT NULL,                      -- the serialized Sentry envelope
  created_at      INTEGER NOT NULL,                   -- epoch ms (age cap)
  attempts        INTEGER NOT NULL DEFAULT 0,
  next_attempt_at INTEGER NOT NULL DEFAULT 0          -- epoch ms backoff gate
);
CREATE INDEX IF NOT EXISTS sentry_outbox_due ON sentry_outbox(next_attempt_at, id);
"#;

/// Idempotent column adds for stores created before the offline-orchestration
/// columns existed. `CREATE TABLE IF NOT EXISTS` won't alter an existing table,
/// so older DBs get the new columns here (errors on already-present columns are
/// expected and ignored).
const MIGRATIONS: &[&str] = &[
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

/// How long a Dawam op may keep failing at the server before the person is
/// told and later shifts stop waiting behind it (staff review r2 S2).
pub(crate) const DAWAM_STUCK_MS: i64 = 60 * 60 * 1000;
/// The same idempotent column adds for tables [`POST_MIGRATION_SCHEMA`]
/// creates (they run after it).
const POST_MIGRATIONS: &[&str] = &[
    // ── LAN catch-up (kitchen review round 2, B2) ──
    // The cloud's version of a row while a peer's newer, unconfirmed one is
    // shown: the purge after a pull puts it back when the feed never confirms
    // the peer's. NULL on every row the cloud wrote last.
    "ALTER TABLE sync_rows ADD COLUMN srv_seq INTEGER",
    "ALTER TABLE sync_rows ADD COLUMN srv_data TEXT",
];

/// And how many counted server failures it needs by then (review r3 N4): one
/// 502 followed by an hour offline, or a clock moved forward, is not "stuck".
pub(crate) const DAWAM_STUCK_ATTEMPTS: i64 = 4;

/// A live Dawam op of `alias` that has kept failing at the server since
/// before `before_ms` (the SQL both the queue rule and the notice read).
fn dawam_stuck_sql(alias: &str, before_ms: i64) -> String {
    format!(
        "{alias}.status IN ('pending','inflight') AND {alias}.failing_since IS NOT NULL \
         AND {alias}.failing_since <= {before_ms} AND {alias}.attempts >= {DAWAM_STUCK_ATTEMPTS}"
    )
}

/// Tables + indexes created AFTER the column migrations (they reference them).
const POST_MIGRATION_SCHEMA: &str = r#"
CREATE INDEX IF NOT EXISTS outbox_till_seq ON outbox(till_id, status, seq);
CREATE INDEX IF NOT EXISTS outbox_entity ON outbox(entity_type, entity_id, status);
CREATE INDEX IF NOT EXISTS outbox_dep ON outbox(depends_on_seq);
-- One changefeed mirror for every POS-synced type (`sync_pull.rs`).
CREATE TABLE IF NOT EXISTS sync_rows (
  type      TEXT NOT NULL,
  id        TEXT NOT NULL,
  branch_id TEXT NOT NULL,
  seq       INTEGER NOT NULL,
  data      TEXT NOT NULL,
  PRIMARY KEY (branch_id, type, id)
);
CREATE INDEX IF NOT EXISTS sync_rows_type ON sync_rows(branch_id, type);
-- Content-addressed asset files on disk (`assets.rs`).
CREATE TABLE IF NOT EXISTS asset_files (
  hash        TEXT PRIMARY KEY,
  ext         TEXT NOT NULL,
  bytes       INTEGER NOT NULL,
  verified_at TEXT NOT NULL
);
"#;

/// kv guard for the one-shot tills data migration.
pub(crate) const MIGR_TILLS_V1: &str = "migr:tills_v1";

/// An op to enqueue. `id` is the client uuid (re-enqueue with the same `id` is a
/// no-op, so retries/replays don't duplicate).
#[derive(Debug, Clone, Default)]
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
#[derive(Debug, Clone)]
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

/// One queued Sentry envelope awaiting upload (see `crate::obs`).
#[derive(Debug, Clone)]
pub struct SentryEnvelopeRow {
    pub id: i64,
    /// Failed upload attempts so far — the exponent of the retry backoff.
    pub attempts: i64,
    /// The serialized envelope, uploaded verbatim.
    pub envelope: Vec<u8>,
}

pub struct Store {
    conn: Mutex<Connection>,
    /// Logical-table change notifications, sent after a write commits.
    changes: crate::changes::TableChanges,
    /// The outbox pump's wake (`pump.rs`): raised by the connection's own
    /// SQLite hooks after every commit that changed an `outbox` row, so no
    /// enqueue path can forget it (see [`install_outbox_hooks`]).
    outbox_wake: Arc<tokio::sync::Notify>,
    /// The file was written by a newer build: the connection is `query_only`
    /// (every write fails), and the sync applier does not run.
    future_schema: bool,
    /// Injected SQLite faults (the simulation harness and fault tests).
    faults: Mutex<FaultState>,
    /// The writes a [`Store::kv_atomic`] is holding back, by the thread that
    /// runs it: committed together when it returns `Ok`, dropped on `Err`.
    batches: Mutex<HashMap<ThreadId, KvBatch>>,
}

/// What one [`Store::kv_atomic`] has written so far: the kv rows (`None` =
/// deleted) and the outbox ops, in the order they were queued.
#[derive(Default)]
struct KvBatch {
    kv: BTreeMap<String, Option<String>>,
    ops: Vec<NewOutboxOp>,
}

/// A real SQLite failure to inject.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FaultKind {
    /// The statement running ~`steps` VM step batches in is interrupted
    /// (`SQLITE_INTERRUPT`): a crash in the middle of a statement or transaction.
    Interrupt { steps: u32 },
    /// The database may not grow any more (`SQLITE_FULL`): disk full.
    DiskFull,
    /// Every write from here on fails (reads still work): the process died
    /// at this point, as far as what reaches the disk goes.
    WritesFail,
}

#[derive(Default)]
struct FaultState {
    /// Store accesses left before the fault arms.
    countdown: Option<u32>,
    kind: Option<FaultKind>,
    armed: bool,
    fired: bool,
}

impl Store {
    /// Open (or create) the store and run migrations. Empty path → in-memory.
    pub fn open(db_path: &str) -> CoreResult<Store> {
        let conn = if db_path.is_empty() {
            Connection::open_in_memory()?
        } else {
            Connection::open(db_path)?
        };
        // The apply path runs every snapshot row through a handful of cached
        // statements; room for them beside everything else the core prepares.
        conn.set_prepared_statement_cache_capacity(64);
        // Best-effort pragmas (in-memory ignores WAL).
        let _ = conn.pragma_update(None, "journal_mode", "WAL");
        // FULL: a commit is on the disk before it returns, so the power going
        // right after a sale does not take the sale. A lone kv write skips the
        // wait (`Store::kv_exec`).
        let _ = conn.pragma_update(None, "synchronous", "FULL");
        let _ = conn.pragma_update(None, "foreign_keys", "ON");
        // Give freed pages back to the filesystem instead of holding the file at
        // its high-water mark forever. Without this, deleting a year of cached
        // shift history (or draining a huge offline backlog) frees space INSIDE
        // the file and the device never sees a byte of it back. INCREMENTAL
        // rather than FULL so the reclaim is a bounded step we run after the
        // retention sweep, not a stall on every commit.
        //
        // On a database that already has tables this pragma only takes effect
        // after a VACUUM, which `reclaim_free_pages` performs once.
        let _ = conn.pragma_update(None, "auto_vacuum", "INCREMENTAL");
        // Cap the WAL. It is truncated back to this on checkpoint, so one large
        // burst (a day of offline sales draining at once) cannot leave a
        // permanently inflated -wal sidecar next to the database.
        let _ = conn.pragma_update(None, "journal_size_limit", 4 * 1024 * 1024);
        conn.busy_timeout(Duration::from_secs(5))?;
        // A file written by a NEWER build (design §8 "App upgrade"): open it in
        // read-only safe mode. No DDL, no migration, no write of any kind — this
        // build does not know the shape it would be writing — so the queue a
        // newer build left stays exactly as that build wrote it, reads still
        // work, and the host is told (freshness reason `newer_build`).
        if crate::schema::user_version(&conn)? > crate::schema::latest() {
            conn.pragma_update(None, "query_only", "ON")?;
            let mut conn = conn;
            let outbox_wake = install_outbox_hooks(&mut conn)?;
            return Ok(Store {
                conn: Mutex::new(conn),
                changes: crate::changes::TableChanges::new(),
                outbox_wake,
                future_schema: true,
                faults: Mutex::new(FaultState::default()),
                batches: Mutex::new(HashMap::new()),
            });
        }
        conn.execute_batch(SCHEMA)?;
        // Bring older stores up to the current outbox shape (no-op on fresh DBs).
        // MUST run before any index that references the new columns — on an
        // upgraded DB the columns don't exist until these ALTERs add them.
        for stmt in MIGRATIONS {
            let _ = conn.execute(stmt, []); // "duplicate column" is expected + fine
        }
        // The backoff-gate index references `next_attempt_at`, so it's created
        // only AFTER the migrations guarantee that column exists.
        let _ = conn.execute(
            "CREATE INDEX IF NOT EXISTS outbox_due ON outbox(status, next_attempt_at, seq)",
            [],
        );
        conn.execute_batch(POST_MIGRATION_SCHEMA)?;
        // The base of a protected feed row (`customer_sync.rs`): a new table,
        // so `IF NOT EXISTS` on every open is the whole migration.
        conn.execute_batch(crate::customer_sync::SCHEMA)?;
        for stmt in POST_MIGRATIONS {
            let _ = conn.execute(stmt, []); // "duplicate column" is expected + fine
        }
        migrate_tills_v1(&conn)?;
        let mut conn = conn;
        let migrated = crate::schema::migrate(&mut conn)?;
        // After the migrations: only the outbox writes of a running till wake
        // the pump, never the ones a schema upgrade makes.
        let outbox_wake = install_outbox_hooks(&mut conn)?;
        Ok(Store {
            conn: Mutex::new(conn),
            changes: crate::changes::TableChanges::new(),
            outbox_wake,
            future_schema: migrated.future_schema,
            faults: Mutex::new(FaultState::default()),
            batches: Mutex::new(HashMap::new()),
        })
    }

    /// Arm a real SQLite fault after `after` more store accesses (0: the next
    /// one). It stays in force until [`Self::clear_faults`].
    pub fn inject_fault(&self, after: u32, kind: FaultKind) {
        let mut f = self.faults.lock().unwrap_or_else(|e| e.into_inner());
        *f = FaultState {
            countdown: Some(after),
            kind: Some(kind),
            armed: false,
            fired: false,
        };
    }

    /// Remove an injected fault (and undo its effect on the connection).
    pub fn clear_faults(&self) {
        let mut f = self.faults.lock().unwrap_or_else(|e| e.into_inner());
        let was = f.kind.filter(|_| f.armed);
        *f = FaultState::default();
        drop(f);
        // rusqlite 0.41: setting the progress handler takes the connection mutably.
        let mut conn = self.conn.lock().unwrap_or_else(|e| e.into_inner());
        match was {
            Some(FaultKind::Interrupt { .. }) => {
                let _ = conn.progress_handler(0, None::<fn() -> bool>);
            }
            Some(FaultKind::DiskFull) => {
                let _ = conn.pragma_update(None, "max_page_count", 1_073_741_823i64);
            }
            // A store from a newer build stays read-only (see `open`).
            Some(FaultKind::WritesFail) if !self.future_schema => {
                let _ = conn.pragma_update(None, "query_only", "OFF");
            }
            Some(FaultKind::WritesFail) => {}
            None => {}
        }
    }

    /// Whether an injected fault has armed.
    pub fn fault_armed(&self) -> bool {
        self.faults.lock().unwrap_or_else(|e| e.into_inner()).armed
    }

    /// The store was written by a newer build than this one.
    pub fn future_schema(&self) -> bool {
        self.future_schema
    }

    /// The outbox pump's wake: notified after every commit that changed an
    /// `outbox` row outside the pump's own pass (`pump.rs`).
    pub(crate) fn outbox_wake(&self) -> Arc<tokio::sync::Notify> {
        self.outbox_wake.clone()
    }

    /// Subscribe to logical-table change notifications (see `changes.rs`).
    pub fn subscribe_changes(&self) -> crate::changes::TableChangeSubscription {
        self.changes.subscribe()
    }

    /// Announce that `tables` changed (call AFTER the write committed).
    pub fn emit_changes<'a>(&self, tables: impl IntoIterator<Item = &'a str>) {
        self.changes.emit(tables);
    }

    /// Run `f` with the store's only connection held, so nothing is written
    /// while it runs (the diagnostics copy of the live files).
    pub(crate) fn while_quiet<T>(&self, f: impl FnOnce() -> T) -> T {
        let _held = self.lock();
        f()
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Connection> {
        // Poisoning only happens if a holder panicked mid-write; recover the
        // guard rather than cascading the panic across the FFI.
        let mut guard = self.conn.lock().unwrap_or_else(|e| e.into_inner());
        self.maybe_arm_fault(&mut guard);
        guard
    }

    fn maybe_arm_fault(&self, conn: &mut Connection) {
        let mut f = self.faults.lock().unwrap_or_else(|e| e.into_inner());
        let Some(n) = f.countdown else { return };
        if f.armed {
            return;
        }
        if n > 0 {
            f.countdown = Some(n - 1);
            return;
        }
        f.armed = true;
        f.fired = true;
        match f.kind {
            Some(FaultKind::Interrupt { steps }) => {
                let calls = std::sync::atomic::AtomicU32::new(0);
                let _ = conn.progress_handler(
                    64,
                    Some(move || calls.fetch_add(1, std::sync::atomic::Ordering::Relaxed) >= steps),
                );
            }
            Some(FaultKind::DiskFull) => {
                let pages: i64 = conn
                    .pragma_query_value(None, "page_count", |r| r.get(0))
                    .unwrap_or(1);
                let _ = conn.pragma_update(None, "max_page_count", pages);
            }
            Some(FaultKind::WritesFail) => {
                let _ = conn.pragma_update(None, "query_only", "ON");
            }
            None => {}
        }
    }

    // ── atomic kv writes ────────────────────────────────────────

    /// Run `f` with every kv write and outbox op it makes ON THIS THREAD held
    /// back, then commit them in ONE SQLite transaction: all land or none do.
    ///
    /// Several local acts are a handful of separate kv writes — resuming a
    /// parked order claims it, fills the cart, names the order in the cart's
    /// meta, records its owner; parking writes the order and empties the cart.
    /// A kill or a power cut between two of them left a state no screen
    /// could resolve: an order claimed by no cart (which the next boot
    /// discarded), or one both parked and still in the cart (rung twice).
    /// Inside `f`, reads on this thread see its own writes first; other
    /// threads see nothing until the commit. An `Err` (or a panic) drops them
    /// all, so a refusal half-way leaves the store as it was.
    ///
    /// Nested calls join the outer one; an inner `Err` takes back only the
    /// inner call's writes. Inside, [`Store::enqueue`] answers `0` for the
    /// seq (the row does not exist until the commit), so nothing that needs a
    /// seq may run in one. Writes made through [`Store::with_tx`] /
    /// [`Store::with_conn`] are NOT held back.
    pub(crate) fn kv_atomic<R>(&self, f: impl FnOnce() -> CoreResult<R>) -> CoreResult<R> {
        let me = std::thread::current().id();
        let outer = {
            let mut all = self.batches.lock().unwrap_or_else(|e| e.into_inner());
            match all.get(&me) {
                Some(b) => Some((b.kv.clone(), b.ops.len())),
                None => {
                    all.insert(me, KvBatch::default());
                    None
                }
            }
        };
        if let Some((kv, ops)) = outer {
            let out = f();
            if out.is_err() {
                let mut all = self.batches.lock().unwrap_or_else(|e| e.into_inner());
                if let Some(b) = all.get_mut(&me) {
                    b.kv = kv;
                    b.ops.truncate(ops);
                }
            }
            return out;
        }
        // A panic in `f` must not leave this thread writing into a batch
        // nobody will ever commit.
        struct Release<'a>(&'a Store, ThreadId);
        impl Drop for Release<'_> {
            fn drop(&mut self) {
                self.0
                    .batches
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .remove(&self.1);
            }
        }
        let release = Release(self, me);
        let out = f();
        let batch = self
            .batches
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(&me)
            .unwrap_or_default();
        drop(release);
        let value = out?;
        if batch.kv.is_empty() && batch.ops.is_empty() {
            return Ok(value);
        }
        self.with_tx(|tx| {
            let now = now_iso();
            for (k, v) in &batch.kv {
                match v {
                    Some(v) => {
                        tx.execute(
                            "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                             ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                            params![k, v, now],
                        )?;
                    }
                    None => {
                        tx.execute("DELETE FROM kv WHERE k=?1", [k])?;
                    }
                }
            }
            for op in &batch.ops {
                enqueue_on(tx, op)?;
            }
            Ok(())
        })?;
        for op in &batch.ops {
            self.changes
                .emit(crate::changes::tables_for_op(&op.op_type));
        }
        Ok(value)
    }

    /// Run `f` with THIS thread's kv writes to THIS store held back (the same
    /// batch [`Self::kv_atomic`] uses: reads inside see them) and hand them
    /// over UNWRITTEN, for the caller to write inside its own transaction
    /// with [`apply_kv_writes`]. How a sale's emptied cart commits with the
    /// sale (TILL-U1) without a second copy of what clearing a cart writes.
    /// Refused inside another batch. The batch is dropped however `f` ends.
    pub(crate) fn kv_capture<R>(
        &self,
        f: impl FnOnce() -> CoreResult<R>,
    ) -> CoreResult<(R, KvWrites)> {
        let me = std::thread::current().id();
        {
            let mut all = self.batches.lock().unwrap_or_else(|e| e.into_inner());
            if all.contains_key(&me) {
                return Err(crate::error::CoreError::Internal {
                    detail: "nested kv capture".into(),
                });
            }
            all.insert(me, KvBatch::default());
        }
        struct Release<'a>(&'a Store, ThreadId);
        impl Drop for Release<'_> {
            fn drop(&mut self) {
                self.0
                    .batches
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .remove(&self.1);
            }
        }
        let release = Release(self, me);
        let out = f();
        let batch = self
            .batches
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(&me)
            .unwrap_or_default();
        drop(release);
        // An op enqueued inside would never be written: refuse, never lose it.
        if !batch.ops.is_empty() {
            return Err(crate::error::CoreError::Internal {
                detail: "outbox op inside a kv capture".into(),
            });
        }
        Ok((out?, KvWrites(batch.kv)))
    }

    /// Hold a kv write back when this thread is inside a [`Store::kv_atomic`].
    /// `true` when it was held (the caller writes nothing).
    fn hold_kv(&self, key: &str, value: Option<&str>) -> bool {
        let mut all = self.batches.lock().unwrap_or_else(|e| e.into_inner());
        match all.get_mut(&std::thread::current().id()) {
            Some(b) => {
                b.kv.insert(key.to_string(), value.map(str::to_string));
                true
            }
            None => false,
        }
    }

    /// This thread's held-back value for `key`: `Some(None)` = deleted,
    /// `None` = not held (read the store).
    fn held_kv(&self, key: &str) -> Option<Option<String>> {
        let all = self.batches.lock().unwrap_or_else(|e| e.into_inner());
        all.get(&std::thread::current().id())?.kv.get(key).cloned()
    }

    /// One kv write on its own (a cart tap, a setting) does not wait for the
    /// disk: there are many, and a slow tablet would feel each. The next commit
    /// that does wait takes them along; a power cut before it can only lose the
    /// last few.
    fn kv_exec(&self, sql: &str, params: impl rusqlite::Params) -> CoreResult<()> {
        let conn = self.lock();
        let _ = conn.pragma_update(None, "synchronous", "NORMAL");
        let done = conn.execute(sql, params);
        let _ = conn.pragma_update(None, "synchronous", "FULL");
        done?;
        Ok(())
    }

    // ── read-through mirror ─────────────────────────────────────
    pub fn kv_put(&self, key: &str, json: &str) -> CoreResult<()> {
        if self.hold_kv(key, Some(json)) {
            return Ok(());
        }
        self.kv_exec(
            "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
             ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
            params![key, json, now_iso()],
        )
    }
    /// Write several kv rows in ONE transaction: all land or none do (a crash
    /// can never leave half a catalog).
    pub fn kv_put_many(&self, rows: &[(&str, &str)]) -> CoreResult<()> {
        if self
            .batches
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .contains_key(&std::thread::current().id())
        {
            for (k, v) in rows {
                self.hold_kv(k, Some(v));
            }
            return Ok(());
        }
        self.with_tx(|tx| {
            let now = now_iso();
            for (k, v) in rows {
                tx.execute(
                    "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                     ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                    params![k, v, now],
                )?;
            }
            Ok(())
        })
    }
    pub fn kv_delete(&self, key: &str) -> CoreResult<()> {
        if self.hold_kv(key, None) {
            return Ok(());
        }
        self.kv_exec("DELETE FROM kv WHERE k=?1", [key])
    }
    pub fn kv_get(&self, key: &str) -> CoreResult<Option<String>> {
        if let Some(held) = self.held_kv(key) {
            return Ok(held);
        }
        Ok(self
            .lock()
            .query_row("SELECT v FROM kv WHERE k=?1", [key], |r| {
                r.get::<_, String>(0)
            })
            .optional()?)
    }

    /// Upsert raw bytes (e.g. the org logo PNG) into the binary cache.
    pub fn blob_put(&self, key: &str, bytes: &[u8]) -> CoreResult<()> {
        self.lock().execute(
            "INSERT INTO blob(k, v, updated_at) VALUES(?1, ?2, ?3)
             ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
            params![key, bytes, now_iso()],
        )?;
        Ok(())
    }
    /// Delete a blob row (no-op when absent).
    pub fn blob_delete(&self, key: &str) -> CoreResult<()> {
        self.lock()
            .execute("DELETE FROM blob WHERE k = ?1", [key])?;
        Ok(())
    }

    pub fn blob_get(&self, key: &str) -> CoreResult<Option<Vec<u8>>> {
        Ok(self
            .lock()
            .query_row("SELECT v FROM blob WHERE k=?1", [key], |r| {
                r.get::<_, Vec<u8>>(0)
            })
            .optional()?)
    }

    // ── id_map (temp-id ↔ server-id) ────────────────────────────
    pub fn id_map_put(
        &self,
        entity: &str,
        client_temp_id: &str,
        server_id: &str,
    ) -> CoreResult<()> {
        self.lock().execute(
            "INSERT INTO id_map(entity_type, client_temp_id, server_id) VALUES(?1,?2,?3)
             ON CONFLICT(entity_type, client_temp_id) DO UPDATE SET server_id=excluded.server_id",
            params![entity, client_temp_id, server_id],
        )?;
        Ok(())
    }
    pub fn id_map_get(&self, entity: &str, client_temp_id: &str) -> CoreResult<Option<String>> {
        Ok(self
            .lock()
            .query_row(
                "SELECT server_id FROM id_map WHERE entity_type=?1 AND client_temp_id=?2",
                params![entity, client_temp_id],
                |r| r.get(0),
            )
            .optional()?)
    }

    /// The id this device gave what the server knows as `server_id`.
    pub(crate) fn id_map_client(
        &self,
        entity: &str,
        server_id: &str,
    ) -> CoreResult<Option<String>> {
        client_id_on(&self.lock(), entity, server_id)
    }

    // ── per-stream sync cursors ─────────────────────────────────
    pub fn cursor_get(&self, stream: &str) -> CoreResult<i64> {
        Ok(self
            .lock()
            .query_row(
                "SELECT last_server_seq FROM sync_cursors WHERE stream=?1",
                [stream],
                |r| r.get(0),
            )
            .optional()?
            .unwrap_or(0))
    }
    pub fn cursor_set(&self, stream: &str, seq: i64) -> CoreResult<()> {
        self.lock().execute(
            "INSERT INTO sync_cursors(stream, last_server_seq) VALUES(?1,?2)
             ON CONFLICT(stream) DO UPDATE SET last_server_seq=excluded.last_server_seq",
            params![stream, seq],
        )?;
        Ok(())
    }

    // ── durable outbox ──────────────────────────────────────────
    /// Enqueue an op. Idempotent on `id`: re-enqueuing the same id is a no-op
    /// and returns the existing `seq` (so a double-tap or a re-run never dups),
    /// unless the server refused that op: then the new one takes its place
    /// ([`enqueue_on`]).
    pub fn enqueue(&self, op: &NewOutboxOp) -> CoreResult<i64> {
        // Inside a `kv_atomic`: queued with its writes, in the same commit.
        {
            let mut all = self.batches.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(b) = all.get_mut(&std::thread::current().id()) {
                b.ops.push(op.clone());
                return Ok(0);
            }
        }
        let seq = enqueue_on(&self.lock(), op)?;
        self.changes
            .emit(crate::changes::tables_for_op(&op.op_type));
        Ok(seq)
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
    pub fn upsert_mirror(&self, op: &NewOutboxOp) -> CoreResult<()> {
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
                crate::dawam::boot_ms()
            ],
        )?;
        tx.commit()?;
        Ok(())
    }

    /// Items ready to send NOW for the drain — `pending` AND past their backoff
    /// gate (`next_attempt_at <= now_ms`), in FIFO order. Scoped to `user_id`
    /// when given (a different teller's queued ops must sync under THEIR token,
    /// not the current holder's — legacy NULL-user rows are always included).
    pub fn due_for_sync(&self, now_ms: i64, user_id: Option<&str>) -> CoreResult<Vec<OutboxItem>> {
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
    pub fn pending(&self) -> CoreResult<Vec<OutboxItem>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(&format!(
            "SELECT {COLS} FROM outbox WHERE status IN ('pending','inflight') ORDER BY seq ASC"
        ))?;
        let rows: Vec<OutboxItem> = stmt
            .query_map([], map_item)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    pub fn pending_count(&self) -> CoreResult<u32> {
        let n: i64 = self.lock().query_row(
            "SELECT COUNT(*) FROM outbox WHERE status IN ('pending','inflight')",
            [],
            |r| r.get(0),
        )?;
        Ok(n as u32)
    }

    /// Count of dead (exhausted/rejected) outbox rows — the "needs attention"
    /// signal for the sync chip. Acked rows are gone, so this is only the stuck set.
    pub fn dead_count(&self) -> CoreResult<u32> {
        let n: i64 = self.lock().query_row(
            "SELECT COUNT(*) FROM outbox WHERE status = 'dead'",
            [],
            |r| r.get(0),
        )?;
        Ok(n as u32)
    }

    /// Every un-acked outbox row (pending/inflight/dead) in FIFO order — the
    /// sync-center read. Acked rows are hidden (nothing to act on).
    pub fn list_active(&self) -> CoreResult<Vec<OutboxItem>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(
            &format!("SELECT {COLS} FROM outbox WHERE status IN ('pending','inflight','dead') ORDER BY seq ASC"))?;
        let rows: Vec<OutboxItem> = stmt
            .query_map([], map_item)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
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
    pub fn list_active_of_types(&self, op_types: &[&str]) -> CoreResult<Vec<OutboxItem>> {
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
    pub(crate) fn fires(&self) -> CoreResult<Vec<OutboxItem>> {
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
    pub(crate) fn dead_unanswered(&self) -> CoreResult<Vec<OutboxItem>> {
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
    pub fn status_of_seq(&self, seq: i64) -> CoreResult<Option<String>> {
        Ok(self
            .lock()
            .query_row("SELECT status FROM outbox WHERE seq=?1", [seq], |r| {
                r.get(0)
            })
            .optional()?)
    }

    /// The seq of the live (non-acked) op with this client `id`, for wiring a
    /// dependency at enqueue (e.g. an order onto its still-queued open_till).
    /// `None` when no such row exists or it's already acked (no gate needed).
    pub fn live_seq_of(&self, id: &str) -> CoreResult<Option<i64>> {
        Ok(self
            .lock()
            .query_row(
                "SELECT seq FROM outbox WHERE id=?1 AND status IN ('pending','inflight','dead')",
                [id],
                |r| r.get(0),
            )
            .optional()?)
    }

    /// Reset every dead command back to `pending` (clearing its error + backoff)
    /// so the next drain retries it. Returns how many were requeued.
    pub fn requeue_dead(&self) -> CoreResult<u32> {
        let n = self.lock().execute(
            "UPDATE outbox SET status='pending', last_error=NULL, attempts=0, next_attempt_at=0, failing_since=NULL WHERE status='dead'", [])?;
        Ok(n as u32)
    }

    /// Discard a single DEAD command by client id (the teller gives up on it).
    /// Only dead rows can be discarded — a pending/inflight op might still land.
    pub fn discard_dead(&self, id: &str) -> CoreResult<bool> {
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
    pub fn blocked_by_dead_root(&self) -> CoreResult<Vec<(String, String)>> {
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
    pub fn has_live_till_writes(&self, till_id: &str, exclude_seq: i64) -> CoreResult<bool> {
        let n: i64 = self.lock().query_row(
            &format!(
                "{HELD} SELECT COUNT(*) FROM outbox \
                 WHERE status IN ('pending','inflight') AND till_id=?1 AND seq<>?2 \
                   AND (?2 < 0 OR seq < ?2) AND seq NOT IN (SELECT seq FROM held) \
                   AND op_type NOT IN ('open_till','open_shift','close_till','close_shift')"
            ),
            params![till_id, exclude_seq],
            |r| r.get(0),
        )?;
        Ok(n > 0)
    }

    /// Requeue (dead → pending, clearing error + backoff) every dead op for one
    /// till — the retry for a dead `open_till` and everything waiting on it.
    pub fn requeue_dead_for_till(&self, till_id: &str) -> CoreResult<u32> {
        let n = self.lock().execute(
            "UPDATE outbox SET status='pending', last_error=NULL, attempts=0, next_attempt_at=0, \
             failing_since=NULL WHERE status='dead' AND till_id=?1",
            params![till_id],
        )?;
        Ok(n as u32)
    }

    /// Every un-acked op of one till, FIFO.
    pub fn list_active_for_till(&self, till_id: &str) -> CoreResult<Vec<OutboxItem>> {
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
    pub fn dead_count_by_till(&self) -> CoreResult<Vec<(String, u32)>> {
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
    pub fn must_wait(&self, item: &OutboxItem) -> CoreResult<bool> {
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
    fn earlier_tap_in_flight(&self, item: &OutboxItem) -> CoreResult<bool> {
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
    fn dawam_must_wait(&self, till: &str, seq: i64, stuck_before_ms: i64) -> CoreResult<bool> {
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
    fn bill_backup_in_flight(&self, item: &OutboxItem) -> CoreResult<bool> {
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
    fn named_in_flight(&self, item: &OutboxItem) -> CoreResult<bool> {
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
        Ok(self.lock().query_row(
            "SELECT EXISTS(SELECT 1 FROM outbox WHERE status IN ('pending','inflight') \
                AND id IN (?1, ?2 || ':settle', 'customer:' || ?3, \
                           'lanmirror:create_customer:' || ?3))",
            params![sale, settle, customer],
            |r| r.get(0),
        )?)
    }

    /// The fire, a round or a line void of `settle`'s bill queued before it and
    /// still pending or in flight.
    fn bill_edit_in_flight(&self, settle: &OutboxItem) -> CoreResult<bool> {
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
        let server_id = |id: String| -> CoreResult<String> {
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

    /// Run `f` inside ONE SQLite transaction (commit on Ok, roll back on Err).
    pub(crate) fn with_tx<R>(
        &self,
        f: impl FnOnce(&rusqlite::Transaction<'_>) -> CoreResult<R>,
    ) -> CoreResult<R> {
        let mut conn = self.lock();
        let tx = conn.transaction()?;
        let out = f(&tx)?;
        tx.commit()?;
        Ok(out)
    }

    /// [`Self::with_tx`] that also broadcasts the logical tables `f` names in
    /// `touched` — after, and only after, the commit.
    pub(crate) fn with_tx_touch<R>(
        &self,
        f: impl FnOnce(&rusqlite::Transaction<'_>, &mut Vec<&'static str>) -> CoreResult<R>,
    ) -> CoreResult<R> {
        let mut touched: Vec<&'static str> = Vec::new();
        let out = self.with_tx(|tx| f(tx, &mut touched))?;
        self.changes.emit(touched.iter().copied());
        Ok(out)
    }

    /// Read-only access to the connection for multi-statement reads.
    pub(crate) fn with_conn<R>(
        &self,
        f: impl FnOnce(&Connection) -> CoreResult<R>,
    ) -> CoreResult<R> {
        let conn = self.lock();
        f(&conn)
    }

    /// Every kv row under `prefix` (literal prefix match), key order.
    pub fn kv_list_prefix(&self, prefix: &str) -> CoreResult<Vec<(String, String)>> {
        let rows = {
            let conn = self.lock();
            let mut stmt =
                conn.prepare("SELECT k, v FROM kv WHERE substr(k, 1, length(?1)) = ?1 ORDER BY k")?;
            let rows = stmt
                .query_map([prefix], |r| {
                    Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                })?
                .collect::<Result<Vec<_>, _>>()?;
            rows
        };
        // Inside a `kv_atomic`, this thread's own held-back writes count.
        let all = self.batches.lock().unwrap_or_else(|e| e.into_inner());
        let Some(b) = all.get(&std::thread::current().id()) else {
            return Ok(rows);
        };
        let mut merged: BTreeMap<String, String> = rows.into_iter().collect();
        for (k, v) in
            b.kv.range(prefix.to_string()..)
                .take_while(|(k, _)| k.starts_with(prefix))
        {
            match v {
                Some(v) => merged.insert(k.clone(), v.clone()),
                None => merged.remove(k),
            };
        }
        Ok(merged.into_iter().collect())
    }

    /// Mark an op inflight (about to hit the network) and answer it as it stands
    /// now, or `None` when it is not waiting any more: a pass listed it some
    /// time ago, and it may have been changed or taken away since. Crash
    /// recovery (`recover_inflight`) returns it to pending if we die before the
    /// ack.
    pub fn mark_inflight(&self, seq: i64) -> CoreResult<Option<OutboxItem>> {
        Ok(self
            .lock()
            .query_row(
                &format!(
                    "UPDATE outbox SET status='inflight' WHERE seq=?1 AND status='pending' \
                     RETURNING {COLS}"
                ),
                params![seq],
                map_item,
            )
            .optional()?)
    }

    /// Crash recovery: any row stranded `inflight` (killed mid-request) goes back
    /// to `pending` so the drain retries it (idempotency makes the retry safe).
    pub fn recover_inflight(&self) -> CoreResult<u32> {
        let n = self.lock().execute(
            "UPDATE outbox SET status='pending' WHERE status='inflight'",
            [],
        )?;
        Ok(n as u32)
    }

    pub fn mark_acked(&self, seq: i64, server_id: Option<&str>) -> CoreResult<()> {
        self.lock().execute(
            "UPDATE outbox SET status='acked', server_id=?2, synced_at=?3 WHERE seq=?1",
            params![seq, server_id, now_ms()],
        )?;
        self.changes.emit([crate::changes::OUTBOX]);
        Ok(())
    }

    pub fn mark_dead(&self, seq: i64, error: &str) -> CoreResult<()> {
        self.lock().execute(
            "UPDATE outbox SET status='dead', last_error=?2, refused_cap=NULL WHERE seq=?1",
            params![seq, error],
        )?;
        self.changes.emit([crate::changes::OUTBOX]);
        Ok(())
    }

    /// Dead-lettered because the server refused it for a permission (403), with
    /// the capability it wanted. Separate from [`Self::mark_dead`] so the till's
    /// "needs a manager" list can tell a refusal apart from a bad payload.
    pub fn mark_dead_refused(&self, seq: i64, error: &str, capability: &str) -> CoreResult<()> {
        self.lock().execute(
            "UPDATE outbox SET status='dead', last_error=?2, refused_cap=?3 WHERE seq=?1",
            params![seq, error, capability],
        )?;
        self.changes.emit([crate::changes::OUTBOX]);
        Ok(())
    }

    /// Every op the server refused for a permission, oldest first, with that
    /// capability. Still in the queue — nothing was dropped.
    pub fn refused_ops(&self) -> CoreResult<Vec<(OutboxItem, String)>> {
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
    pub fn requeue_refused(&self, seq: i64, payload: &str) -> CoreResult<()> {
        self.lock().execute(
            "UPDATE outbox SET status='pending', attempts=0, next_attempt_at=0,                     last_error=NULL, refused_cap=NULL, payload=?2, failing_since=NULL               WHERE seq=?1 AND status='dead'",
            params![seq, payload],
        )?;
        self.changes.emit([crate::changes::OUTBOX]);
        Ok(())
    }

    /// Rewrite a queued op's payload in place (a refused expense-advance tag
    /// dropped from a pay-out, D10). Its place in the queue is kept.
    pub fn set_payload(&self, seq: i64, payload: &str) -> CoreResult<()> {
        self.lock().execute(
            "UPDATE outbox SET payload=?2 WHERE seq=?1",
            params![seq, payload],
        )?;
        Ok(())
    }

    /// Counted retry: bump attempts, set the next backoff gate, record the error.
    pub fn mark_retry(&self, seq: i64, error: &str, next_attempt_at: i64) -> CoreResult<()> {
        self.lock().execute(
            "UPDATE outbox SET status='pending', attempts=attempts+1, last_error=?2, next_attempt_at=?3 WHERE seq=?1",
            params![seq, error, next_attempt_at])?;
        Ok(())
    }

    /// When an op first failed at the server (a counted transient failure):
    /// set once, kept until the op leaves the queue (staff review r2 S2).
    pub fn note_failing(&self, seq: i64, at_ms: i64) -> CoreResult<()> {
        self.lock().execute(
            "UPDATE outbox SET failing_since = COALESCE(failing_since, ?2) WHERE seq = ?1",
            params![seq, at_ms],
        )?;
        Ok(())
    }

    /// [`Self::note_failing`], answering when the op first failed at the
    /// server (this failure's `at_ms` if it is the first).
    pub(crate) fn failing_since(&self, seq: i64, at_ms: i64) -> CoreResult<i64> {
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
    pub fn clear_failing(&self, seq: i64) -> CoreResult<()> {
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
    ) -> CoreResult<Vec<(String, String)>> {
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
    pub fn mark_retry_no_count(&self, seq: i64, next_attempt_at: i64) -> CoreResult<()> {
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
    pub fn clear_network_backoff(&self) -> CoreResult<u32> {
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
    pub(crate) fn next_attempt_after(&self, after_ms: i64) -> CoreResult<Option<i64>> {
        Ok(self.lock().query_row(
            "SELECT MIN(next_attempt_at) FROM outbox WHERE status='pending' AND next_attempt_at>?1",
            [after_ms],
            |r| r.get::<_, Option<i64>>(0),
        )?)
    }

    /// Drop acked recovery-log rows older than `cutoff_ms` (kept ~48h so a crash
    /// between server ack and local writes never loses the record).
    pub fn purge_acked_older_than(&self, cutoff_ms: i64) -> CoreResult<u32> {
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
    pub fn purge_dead_held_ops(&self) -> CoreResult<u32> {
        let n = self.lock().execute(
            "DELETE FROM outbox WHERE status='dead' AND op_type IN \
             ('park_held_order','claim_held_order','release_held_order', \
              'discard_held_order','complete_held_order')",
            [],
        )?;
        Ok(n as u32)
    }

    /// Return free pages to the filesystem after a delete-heavy pass.
    ///
    /// Deleting rows only frees pages INSIDE the database file; the file itself
    /// never shrinks on its own. This runs a bounded `incremental_vacuum`, and
    /// on a store created before `auto_vacuum` was set it first performs the
    /// one-time full `VACUUM` that switches the mode on (recorded in `kv`, so it
    /// happens once per device rather than on every launch).
    ///
    /// Best effort throughout: a busy database just keeps its free pages until
    /// the next sweep.
    pub fn reclaim_free_pages(&self) -> CoreResult<()> {
        const MIGRATED_KEY: &str = "store:auto_vacuum_migrated";
        let already = self.kv_get(MIGRATED_KEY)?.is_some();
        {
            let conn = self.lock();
            let mode: i64 = conn
                .pragma_query_value(None, "auto_vacuum", |r| r.get(0))
                .unwrap_or(0);
            // 0 = NONE: an existing file created before the pragma. VACUUM is the
            // only way to switch it, and it rewrites the whole database — so do
            // it once, ever.
            if mode == 0 && !already {
                let _ = conn.execute_batch("PRAGMA auto_vacuum=INCREMENTAL; VACUUM;");
            }
            // Bounded: reclaim up to 256 pages (~1 MB at the 4 KiB default) per
            // sweep so this never becomes a long stall on the drain path.
            let _ = conn.execute_batch("PRAGMA incremental_vacuum(256);");
        }
        if !already {
            self.kv_put(MIGRATED_KEY, "1")?;
        }
        Ok(())
    }

    /// The reconfigure wipe (`reconfigure.rs`): empty EVERY table of the store in
    /// ONE transaction — kv mirrors, sync rows, ledger, outbox, cursors, the LAN
    /// log, the session and the offline bundle — then write `seed` into kv. The
    /// schema (and `user_version`) stays, and so do the one-shot migration guards,
    /// so the next boot never re-runs a migration over the empty tables. A crash
    /// rolls the whole thing back: the store is either untouched or empty.
    pub(crate) fn wipe_all(&self, seed: &[(&str, &str)]) -> CoreResult<()> {
        let tables = self.with_tx(|tx| {
            let tables: Vec<String> = tx
                .prepare("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")?
                .query_map([], |r| r.get(0))?
                .collect::<Result<_, _>>()?;
            let guards: Vec<(String, String)> = tx
                .prepare("SELECT k, v FROM kv WHERE k LIKE 'migr:%' OR k = 'store:auto_vacuum_migrated'")?
                .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
                .collect::<Result<_, _>>()?;
            for t in &tables {
                tx.execute(&format!("DELETE FROM \"{}\"", t.replace('"', "\"\"")), [])?;
            }
            let has_seq: bool = tx
                .query_row("SELECT COUNT(*) FROM sqlite_master WHERE name='sqlite_sequence'", [], |r| r.get::<_, i64>(0))
                .map(|n| n > 0)?;
            if has_seq {
                tx.execute("DELETE FROM sqlite_sequence", [])?;
            }
            let now = now_iso();
            for (k, v) in guards.iter().map(|(k, v)| (k.as_str(), v.as_str())).chain(seed.iter().copied()) {
                tx.execute("INSERT OR REPLACE INTO kv (k, v, updated_at) VALUES (?1, ?2, ?3)", params![k, v, now])?;
            }
            Ok(tables)
        })?;
        self.emit_changes(tables.iter().map(String::as_str));
        Ok(())
    }

    /// Drop every queued command. Only for an explicit destructive sign-out —
    /// offline shifts are real sales, so the default logout preserves them.
    pub fn wipe_outbox(&self) -> CoreResult<()> {
        self.lock().execute("DELETE FROM outbox", [])?;
        Ok(())
    }

    // ── durable Sentry envelope queue (crate::obs) ──────────────
    //
    // Same shape as the command outbox above (FIFO id, attempts, `next_attempt_at`
    // backoff gate), deliberately in its own table. Telemetry is strictly
    // second-class: it is capped by BOTH count and age so a terminal that stays
    // offline for a week cannot grow the DB unbounded, and every method here is
    // fallible-but-ignorable — a failure to record an error report must never
    // surface to a teller or abort a sale.

    /// Persist one serialized envelope. Ready to send immediately.
    pub fn sentry_enqueue(&self, envelope: &[u8], now_ms: i64) -> CoreResult<i64> {
        let conn = self.lock();
        conn.execute(
            "INSERT INTO sentry_outbox(envelope, created_at) VALUES(?1, ?2)",
            params![envelope, now_ms],
        )?;
        Ok(conn.last_insert_rowid())
    }

    /// Envelopes ready to send NOW (past their backoff gate), oldest first, as
    /// `(id, attempts, envelope)` — `attempts` drives the per-row exponential
    /// backoff, exactly like the command outbox's.
    pub fn sentry_due(&self, now_ms: i64, limit: u32) -> CoreResult<Vec<SentryEnvelopeRow>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(
            "SELECT id, attempts, envelope FROM sentry_outbox WHERE next_attempt_at <= ?1 \
             ORDER BY id ASC LIMIT ?2",
        )?;
        let rows = stmt
            .query_map(params![now_ms, limit], |r| {
                Ok(SentryEnvelopeRow {
                    id: r.get(0)?,
                    attempts: r.get(1)?,
                    envelope: r.get(2)?,
                })
            })?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(rows)
    }

    /// Delete one envelope — it was accepted, or permanently rejected (a 4xx
    /// that will never succeed; retrying it forever would just burn battery).
    pub fn sentry_drop(&self, id: i64) -> CoreResult<()> {
        self.lock()
            .execute("DELETE FROM sentry_outbox WHERE id = ?1", params![id])?;
        Ok(())
    }

    /// Re-gate one envelope for a later attempt (network down, 5xx, rate limit).
    pub fn sentry_defer(&self, id: i64, next_attempt_at: i64) -> CoreResult<()> {
        self.lock().execute(
            "UPDATE sentry_outbox SET attempts = attempts + 1, next_attempt_at = ?2 \
             WHERE id = ?1",
            params![id, next_attempt_at],
        )?;
        Ok(())
    }

    /// Re-gate EVERY queued envelope (a 429 with a `Retry-After` applies to the
    /// whole project, not one report).
    pub fn sentry_defer_all(&self, next_attempt_at: i64) -> CoreResult<()> {
        self.lock().execute(
            "UPDATE sentry_outbox SET next_attempt_at = ?1 WHERE next_attempt_at < ?1",
            params![next_attempt_at],
        )?;
        Ok(())
    }

    /// Enforce the queue caps: drop anything older than `cutoff_ms`, then trim to
    /// the newest `max_rows`. Returns how many rows were discarded. This is the
    /// unbounded-growth guard — a terminal offline for days keeps only the most
    /// recent slice of its error history, which is the useful part anyway.
    pub fn sentry_prune(&self, cutoff_ms: i64, max_rows: u32) -> CoreResult<u32> {
        let conn = self.lock();
        let mut n = conn.execute(
            "DELETE FROM sentry_outbox WHERE created_at < ?1",
            params![cutoff_ms],
        )?;
        n += conn.execute(
            "DELETE FROM sentry_outbox WHERE id NOT IN \
             (SELECT id FROM sentry_outbox ORDER BY id DESC LIMIT ?1)",
            params![max_rows],
        )?;
        Ok(n as u32)
    }

    /// How many envelopes are still waiting to reach Sentry (drives `flush`).
    pub fn sentry_pending_count(&self) -> CoreResult<u32> {
        Ok(self
            .lock()
            .query_row("SELECT COUNT(*) FROM sentry_outbox", [], |r| {
                r.get::<_, i64>(0)
            })? as u32)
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
fn install_outbox_hooks(conn: &mut Connection) -> CoreResult<Arc<tokio::sync::Notify>> {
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
pub(crate) fn client_id_on(
    conn: &Connection,
    entity: &str,
    server_id: &str,
) -> CoreResult<Option<String>> {
    Ok(conn
        .prepare_cached(
            "SELECT client_temp_id FROM id_map WHERE entity_type=?1 AND server_id=?2 LIMIT 1",
        )?
        .query_row([entity, server_id], |r| r.get(0))
        .optional()?)
}

pub(crate) fn enqueue_on(conn: &Connection, op: &NewOutboxOp) -> CoreResult<i64> {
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
            crate::dawam::boot_ms()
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

/// kv writes held back by [`Store::kv_capture`] (`None` = a delete).
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub(crate) struct KvWrites(BTreeMap<String, Option<String>>);

impl KvWrites {
    /// Tests only: production code applies whatever was captured.
    #[cfg(test)]
    pub(crate) fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
}

/// Write captured kv rows on `conn` (a caller's open transaction).
pub(crate) fn apply_kv_writes(conn: &Connection, writes: &KvWrites) -> CoreResult<()> {
    let now = now_iso();
    for (k, v) in &writes.0 {
        match v {
            Some(v) => conn.execute(
                "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                 ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                params![k, v, now],
            )?,
            None => conn.execute("DELETE FROM kv WHERE k=?1", [k])?,
        };
    }
    Ok(())
}

/// Mark an op acked on `conn` (inside the fold transaction).
pub(crate) fn mark_acked_on(
    conn: &Connection,
    seq: i64,
    server_id: Option<&str>,
) -> CoreResult<()> {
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

pub(crate) const OUTBOX_COLS: &str = COLS;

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
const HELD: &str = "WITH RECURSIVE held(seq) AS ( \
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
pub(crate) fn map_outbox_item(r: &rusqlite::Row<'_>) -> rusqlite::Result<OutboxItem> {
    map_item(r)
}

/// Map a row selected with `COLS` into an `OutboxItem`.
pub(crate) fn map_item(r: &rusqlite::Row<'_>) -> rusqlite::Result<OutboxItem> {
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

/// One-shot tills data migration (TILLS_CONTRACT §4.3), guarded by kv
/// `migr:tills_v1`. Carries every queued row over — nothing is deleted and no
/// payload is rewritten (legacy payloads decode through serde aliases at send):
/// `till_id` from the legacy `shift_id` column, and the legacy op names renamed.
/// Runs in one transaction so a crash leaves either the old or the new state.
fn migrate_tills_v1(conn: &Connection) -> CoreResult<()> {
    let done: Option<String> = conn
        .query_row("SELECT v FROM kv WHERE k=?1", [MIGR_TILLS_V1], |r| r.get(0))
        .optional()?;
    if done.as_deref() == Some("done") {
        return Ok(());
    }
    conn.execute_batch(
        "BEGIN IMMEDIATE;
         UPDATE outbox SET till_id = shift_id WHERE till_id IS NULL AND shift_id IS NOT NULL;
         -- v0.6 chained every open behind the previous shift's close (one drawer per
         -- branch). Tills are independent now: drop that cross-till gate only.
         UPDATE outbox SET depends_on_seq = NULL
          WHERE op_type = 'open_shift' AND status IN ('pending','inflight','dead')
            AND depends_on_seq IN (SELECT seq FROM outbox WHERE op_type = 'close_shift');
         UPDATE outbox SET op_type = 'open_till'  WHERE op_type = 'open_shift'  AND status IN ('pending','inflight','dead');
         UPDATE outbox SET op_type = 'close_till' WHERE op_type = 'close_shift' AND status IN ('pending','inflight','dead');",
    )?;
    let res = conn.execute(
        "INSERT INTO kv(k, v, updated_at) VALUES(?1, 'done', ?2)
         ON CONFLICT(k) DO UPDATE SET v='done', updated_at=excluded.updated_at",
        params![MIGR_TILLS_V1, now_iso()],
    );
    match res {
        Ok(_) => conn.execute_batch("COMMIT;")?,
        Err(e) => {
            let _ = conn.execute_batch("ROLLBACK;");
            return Err(e.into());
        }
    }
    Ok(())
}

fn now_iso() -> String {
    madar_time::OffsetDateTime::now_utc().rfc3339()
}

/// Epoch milliseconds — the unit of `next_attempt_at` / `synced_at` (matches the
/// Flutter outbox so backoff/retention windows are identical).
fn now_ms() -> i64 {
    madar_time::OffsetDateTime::now_utc().unix_millis()
}

#[cfg(test)]
mod tests {
    use super::*;

    // ── kv capture (T10: TILL-U1 / CORE-U6) ──
    #[test]
    fn a_kv_capture_holds_writes_back_and_reads_its_own() {
        let s = Store::open("").unwrap();
        s.kv_put("a", "1").unwrap();
        s.kv_put("gone", "x").unwrap();
        let (seen, writes) = s
            .kv_capture(|| {
                s.kv_put("a", "2")?;
                s.kv_put_many(&[("b", "3")])?;
                s.kv_delete("gone")?;
                Ok((s.kv_get("a")?, s.kv_get("b")?, s.kv_get("gone")?))
            })
            .unwrap();
        assert_eq!(
            seen,
            (Some("2".into()), Some("3".into()), None),
            "read-your-writes inside"
        );
        assert_eq!(
            s.kv_get("a").unwrap().as_deref(),
            Some("1"),
            "nothing written yet"
        );
        assert_eq!(s.kv_get("b").unwrap(), None);
        assert_eq!(s.kv_get("gone").unwrap().as_deref(), Some("x"));
        s.with_tx(|tx| apply_kv_writes(tx, &writes)).unwrap();
        assert_eq!(s.kv_get("a").unwrap().as_deref(), Some("2"));
        assert_eq!(s.kv_get("b").unwrap().as_deref(), Some("3"));
        assert_eq!(s.kv_get("gone").unwrap(), None);
    }

    #[test]
    fn a_kv_capture_is_this_threads_and_this_stores_only() {
        let s = std::sync::Arc::new(Store::open("").unwrap());
        let other = Store::open("").unwrap();
        let (_, writes) = s
            .kv_capture(|| {
                other.kv_put("o", "1")?;
                let s2 = s.clone();
                std::thread::spawn(move || s2.kv_put("t", "1").unwrap())
                    .join()
                    .unwrap();
                s.kv_put("mine", "1")
            })
            .unwrap();
        assert_eq!(
            other.kv_get("o").unwrap().as_deref(),
            Some("1"),
            "another store writes through"
        );
        assert_eq!(
            s.kv_get("t").unwrap().as_deref(),
            Some("1"),
            "another thread writes through"
        );
        assert_eq!(s.kv_get("mine").unwrap(), None);
        assert!(!writes.is_empty());
        assert!(
            s.kv_capture(|| s.kv_capture(|| Ok(()))).is_err(),
            "nested refused"
        );
        s.kv_put("after", "1").unwrap();
        assert_eq!(
            s.kv_get("after").unwrap().as_deref(),
            Some("1"),
            "the refused nesting closed its capture"
        );
    }

    #[test]
    fn kv_atomic_lands_all_or_nothing() {
        let s = Store::open("").unwrap();
        s.kv_atomic(|| {
            s.kv_put("x", "1")?;
            s.kv_put("y", "1")
        })
        .unwrap();
        assert_eq!(s.kv_get("y").unwrap().as_deref(), Some("1"));
        let failed: CoreResult<()> = s.kv_atomic(|| {
            s.kv_put("x", "2")?;
            Err(crate::error::CoreError::Internal {
                detail: "boom".into(),
            })
        });
        assert!(failed.is_err());
        assert_eq!(
            s.kv_get("x").unwrap().as_deref(),
            Some("1"),
            "a failed block writes nothing"
        );
    }

    // ════════════════════════════════════════════════════════════════════════
    // tills rework: migrations, per-till gating, dead-letter isolation
    // ════════════════════════════════════════════════════════════════════════

    fn till_op(id: &str, op_type: &str, till: Option<&str>) -> NewOutboxOp {
        NewOutboxOp {
            id: id.into(),
            op_type: op_type.into(),
            idempotency_key: id.into(),
            payload: "{}".into(),
            event_at: "2026-09-13T10:00:00Z".into(),
            till_id: till.map(Into::into),
            ..Default::default()
        }
    }

    fn column_names(s: &Store) -> Vec<String> {
        s.with_conn(|c| {
            let mut st = c.prepare("PRAGMA table_info(outbox)")?;
            let names = st
                .query_map([], |r| r.get::<_, String>(1))?
                .collect::<Result<Vec<_>, _>>()?;
            Ok(names)
        })
        .unwrap()
    }

    #[test]
    fn store_migrates_outbox_till_columns() {
        let path = temp_db("tills_cols");
        build_old_outbox(&path, &["till_id", "device_id", "entity_type", "entity_id"]);
        let s = Store::open(path.to_str().unwrap()).unwrap();
        let cols = column_names(&s);
        for c in [
            "shift_id",
            "till_id",
            "device_id",
            "entity_type",
            "entity_id",
        ] {
            assert!(cols.iter().any(|x| x == c), "missing column {c}");
        }
        let idx: i64 = s
            .with_conn(|c| {
                Ok(c.query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='outbox_till_seq'",
                    [],
                    |r| r.get(0),
                )?)
            })
            .unwrap();
        assert_eq!(idx, 1);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn store_migrates_legacy_op_types_once() {
        let path = temp_db("tills_ops");
        {
            // A v0.6-shaped store: legacy op names + the shift_id column, no till_id.
            let conn = Connection::open(&path).unwrap();
            conn.execute_batch(
                "CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT NOT NULL, updated_at TEXT NOT NULL);
                 CREATE TABLE outbox (seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE,
                   op_type TEXT NOT NULL, idempotency_key TEXT NOT NULL, payload TEXT NOT NULL,
                   event_at TEXT NOT NULL, enqueued_at TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending',
                   attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT, server_id TEXT, depends_on_seq INTEGER,
                   next_attempt_at INTEGER NOT NULL DEFAULT 0, synced_at INTEGER, user_id TEXT,
                   clock_offset_ms INTEGER, shift_id TEXT);
                 INSERT INTO outbox(id,op_type,idempotency_key,payload,event_at,enqueued_at,status,shift_id)
                   VALUES ('S1','open_shift','S1','{\"branch_id\":\"B\",\"request\":{\"id\":\"S1\"}}','t','t','pending','S1'),
                          ('S1:close','close_shift','S1:close','{\"shift_id\":\"S1\",\"request\":{\"closing_cash_declared\":1}}','t','t','dead','S1'),
                          ('S0','open_shift','S0','{}','t','t','acked','S0'),
                          ('o1','create_order','o1','{\"request\":{\"shift_id\":\"S1\"}}','t','t','pending','S1');",
            )
            .unwrap();
        }
        let s = Store::open(path.to_str().unwrap()).unwrap();
        let rows = s.list_active().unwrap();
        assert_eq!(rows.len(), 3, "no row lost");
        let by_id = |id: &str| rows.iter().find(|r| r.id == id).unwrap().clone();
        assert_eq!(by_id("S1").op_type, "open_till");
        assert_eq!(by_id("S1:close").op_type, "close_till");
        assert_eq!(by_id("o1").till_id.as_deref(), Some("S1"));
        // Payloads are untouched (translated at send time).
        assert!(by_id("o1").payload.contains("shift_id"));
        // Acked history is not rewritten.
        let acked: String = s
            .with_conn(|c| {
                Ok(c.query_row("SELECT op_type FROM outbox WHERE id='S0'", [], |r| r.get(0))?)
            })
            .unwrap();
        assert_eq!(acked, "open_shift");
        assert_eq!(s.kv_get(MIGR_TILLS_V1).unwrap().as_deref(), Some("done"));
        // Once only: a legacy-named row written after the guard is left alone.
        s.enqueue(&till_op("late", "open_shift", Some("S9")))
            .unwrap();
        drop(s);
        let s = Store::open(path.to_str().unwrap()).unwrap();
        assert!(s
            .list_active()
            .unwrap()
            .iter()
            .any(|r| r.id == "late" && r.op_type == "open_shift"));
        let _ = std::fs::remove_file(&path);
    }

    /// An op waits for everything it names that is still on its way from here,
    /// not only for the one its `depends_on_seq` names.
    #[test]
    fn an_op_waits_for_every_thing_it_names() {
        let s = Store::open("").unwrap();
        let put = |id: &str, ty: &str, dep: Option<i64>, payload: serde_json::Value| {
            s.enqueue(&NewOutboxOp {
                payload: payload.to_string(),
                depends_on_seq: dep,
                ..till_op(id, ty, None)
            })
            .unwrap()
        };
        let waits = |id: &str| {
            let due = s.due_for_sync(now_ms() + 1, None).unwrap();
            s.must_wait(due.iter().find(|i| i.id == id).unwrap())
                .unwrap()
        };
        let named = serde_json::json!({ "request": { "customer_id": "C" } });
        let fire = put(
            "T7",
            "open_ticket",
            None,
            serde_json::json!({ "ticket_id": "T7", "request": { "customer_id": "C" } }),
        );
        let sale = put("S1", "create_order", None, named);
        let guest = put("customer:C", "create_customer", None, serde_json::json!({}));
        let on_c = |v: serde_json::Value| {
            let mut v = v;
            v["customer_id"] = "C".into();
            v
        };
        put(
            "bill",
            "set_ticket_customer",
            Some(guest),
            on_c(serde_json::json!({ "ticket_id": "T7" })),
        );
        put(
            "attach",
            "attach_customer",
            Some(guest),
            on_c(serde_json::json!({ "order_id": "S1" })),
        );
        put(
            "points",
            "award_loyalty_points",
            Some(guest),
            serde_json::json!({ "request": { "order_key": "S1", "customer_id": "C" } }),
        );
        put(
            "T7:settle",
            "settle_open_ticket",
            Some(guest),
            serde_json::json!({ "ticket_id": "T7", "request": { "customer_id": "C" } }),
        );
        assert!(waits("T7") && waits("S1"), "the new customer first");
        s.mark_acked(guest, None).unwrap();
        assert!(!waits("T7") && !waits("S1"));
        for id in ["bill", "attach", "points", "T7:settle"] {
            assert!(waits(id), "{id} waits for the bill or the sale");
        }
        s.mark_acked(fire, None).unwrap();
        s.mark_acked(sale, None).unwrap();
        for id in ["bill", "attach", "points", "T7:settle"] {
            assert!(!waits(id), "{id}");
        }
    }

    /// A payment under the server's id waits for the round added under this
    /// device's own id of the same bill.
    #[test]
    fn a_settle_waits_for_a_round_queued_under_the_bills_other_id() {
        let s = Store::open("").unwrap();
        s.id_map_put("open_ticket", "mine", "theirs").unwrap();
        let op = |id: &str, ty: &str, ticket: &str| NewOutboxOp {
            payload: format!(r#"{{"ticket_id":"{ticket}"}}"#),
            ..till_op(id, ty, None)
        };
        let round = s.enqueue(&op("round", "ticket_add_round", "mine")).unwrap();
        s.enqueue(&op("other", "void_ticket_line", "another"))
            .unwrap();
        s.enqueue(&op("settle", "settle_open_ticket", "theirs"))
            .unwrap();
        let due = s.due_for_sync(now_ms() + 1, None).unwrap();
        let settle = due.iter().find(|i| i.id == "settle").unwrap();
        assert!(s.must_wait(settle).unwrap());
        s.mark_acked(round, None).unwrap();
        assert!(!s.must_wait(settle).unwrap(), "only for its own bill");
    }

    /// B1: a settle waits for its bill's round only while that round can
    /// still land. A round that dies after the settle was queued releases it,
    /// and the till's later ops behind the settle drain once it has.
    #[test]
    fn a_settle_waits_for_its_bills_round_only_while_it_can_land() {
        let s = Store::open("").unwrap();
        let op = |id: &str, ty: &str, till: Option<&str>, ticket: &str| NewOutboxOp {
            payload: format!(r#"{{"ticket_id":"{ticket}"}}"#),
            ..till_op(id, ty, till)
        };
        let round = s
            .enqueue(&op("round", "ticket_add_round", None, "T7"))
            .unwrap();
        s.enqueue(&op("other", "ticket_add_round", None, "T9"))
            .unwrap();
        let settle_seq = s
            .enqueue(&op("T7:settle", "settle_open_ticket", Some("A"), "T7"))
            .unwrap();
        s.enqueue(&till_op("sale", "create_order", Some("A")))
            .unwrap();
        let item = |id: &str| {
            s.due_for_sync(now_ms() + 1, None)
                .unwrap()
                .into_iter()
                .find(|i| i.id == id)
                .unwrap()
        };
        assert!(
            s.must_wait(&item("T7:settle")).unwrap(),
            "its own round first"
        );
        s.mark_inflight(round).unwrap();
        assert!(s.must_wait(&item("T7:settle")).unwrap());
        // The round is refused (the bill was voided elsewhere) and dies.
        s.mark_dead(round, "409").unwrap();
        assert!(
            !s.must_wait(&item("T7:settle")).unwrap(),
            "a dead round holds nothing"
        );
        assert!(
            s.must_wait(&item("sale")).unwrap(),
            "behind the settle, as ever"
        );
        s.mark_acked(settle_seq, None).unwrap();
        assert!(!s.must_wait(&item("sale")).unwrap(), "the till moves on");
    }

    /// `(id, must_wait)` of everything still queued.
    fn waits(s: &Store) -> Vec<(String, bool)> {
        s.due_for_sync(i64::MAX, None)
            .unwrap()
            .iter()
            .map(|i| (i.id.clone(), s.must_wait(i).unwrap()))
            .collect()
    }

    /// The server books a sale whose customer it does not know, so a refused new
    /// customer is stuck alone; what is about the customer waits for them.
    #[test]
    fn a_refused_new_customer_holds_no_sale() {
        let s = Store::open("").unwrap();
        let customer = s
            .enqueue(&till_op("customer:c", "create_customer", None))
            .unwrap();
        let queue = |id: &str, ty: &str, till: Option<&str>| {
            s.enqueue(&NewOutboxOp {
                depends_on_seq: (till.is_none() || id == "sale").then_some(customer),
                entity_id: Some("bill".into()),
                payload: r#"{"ticket_id":"bill"}"#.into(),
                ..till_op(id, ty, till)
            })
            .unwrap()
        };
        let sale = queue("sale", "create_order", Some("T"));
        let fire = queue("bill", "open_ticket", None);
        queue("edit", "update_customer", None);
        let paid = queue("bill:settle", "settle_open_ticket", Some("T"));
        let close = queue("T:close", "close_till", Some("T"));
        assert!(waits(&s)[1..].iter().all(|(_, w)| *w), "all behind them");

        s.mark_dead(customer, "403").unwrap();
        let go = |s: &Store| -> Vec<String> {
            let all = waits(s).into_iter();
            all.filter(|(_, w)| !w).map(|(id, _)| id).collect()
        };
        assert_eq!(go(&s), ["sale", "bill"]);
        assert_eq!(
            s.blocked_by_dead_root().unwrap(),
            vec![("edit".to_string(), "update_customer".to_string())]
        );
        s.mark_acked(sale, None).unwrap();
        assert_eq!(go(&s), ["bill"], "a payment waits for its own fire");
        s.mark_acked(fire, None).unwrap();
        assert_eq!(go(&s), ["bill:settle"]);
        s.mark_acked(paid, None).unwrap();
        assert!(!s.has_live_till_writes("T", close).unwrap());
        assert_eq!(go(&s), ["T:close"]);
    }

    /// A payment whose kitchen order was refused waits for it, and so does what
    /// follows from that payment. The till's later sales and its close go.
    #[test]
    fn a_payment_held_by_a_refused_fire_does_not_hold_its_till() {
        let s = Store::open("").unwrap();
        let fire = s.enqueue(&till_op("bill", "open_ticket", None)).unwrap();
        let paid = s
            .enqueue(&NewOutboxOp {
                entity_id: Some("bill".into()),
                ..till_op("bill:settle", "settle_open_ticket", Some("T"))
            })
            .unwrap();
        s.enqueue(&NewOutboxOp {
            depends_on_seq: Some(paid),
            ..till_op("bill:void", "void_order", Some("T"))
        })
        .unwrap();
        let sale = s
            .enqueue(&till_op("sale", "create_order", Some("T")))
            .unwrap();
        let close = s
            .enqueue(&till_op("T:close", "close_till", Some("T")))
            .unwrap();
        s.mark_dead(fire, "422").unwrap();
        let expect = |held: [bool; 4]| {
            let got: Vec<bool> = waits(&s).into_iter().map(|(_, w)| w).collect();
            assert_eq!(got, held);
        };
        expect([true, true, false, true]);
        assert_eq!(s.blocked_by_dead_root().unwrap().len(), 2, "both are said");
        s.mark_acked(sale, None).unwrap();
        assert!(!s.has_live_till_writes("T", close).unwrap());
        assert!(!waits(&s).pop().unwrap().1, "the close goes");
    }

    /// What waits behind a refused op is found by index: a till's refused open
    /// with a day's sales behind it is asked about once for each of them.
    #[test]
    fn what_a_refusal_holds_is_found_by_index() {
        let s = Store::open("").unwrap();
        let open = s.enqueue(&till_op("T", "open_till", Some("T"))).unwrap();
        let mut last = open;
        for i in 0..5 {
            last = s
                .enqueue(&NewOutboxOp {
                    depends_on_seq: Some(last),
                    ..till_op(&format!("sale{i}"), "create_order", Some("T"))
                })
                .unwrap();
        }
        s.mark_dead(open, "401").unwrap();
        let (held, plan) = s
            .with_conn(|c| {
                let held: i64 =
                    c.query_row(&format!("{HELD} SELECT COUNT(*) FROM held"), [], |r| {
                        r.get(0)
                    })?;
                let mut st = c.prepare(&format!("EXPLAIN QUERY PLAN {HELD} SELECT * FROM held"))?;
                let plan = st
                    .query_map([], |r| r.get::<_, String>(3))?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok((held, plan))
            })
            .unwrap();
        assert_eq!(held, 5, "down the whole chain");
        let by_index = plan.iter().filter(|p| p.contains("outbox_dep")).count();
        assert_eq!(by_index, 2, "the first step and the next ones: {plan:?}");
    }

    /// Two taps on one thing land in the order they were made, also when the
    /// first is waiting to be sent again; a tap on another thing goes.
    #[test]
    fn a_later_tap_waits_for_the_earlier_one_on_the_same_thing() {
        let first_then = |first: (&str, &str), next: (&str, &str)| {
            let s = Store::open("").unwrap();
            let tap = |id: &str, (ty, payload): (&str, &str)| {
                s.enqueue(&NewOutboxOp {
                    payload: payload.into(),
                    ..till_op(id, ty, None)
                })
                .unwrap()
            };
            let seq = tap("first", first);
            let next = tap("next", next);
            s.mark_retry_no_count(seq, now_ms() + 15_000).unwrap();
            let due = s.due_for_sync(now_ms() + 1, None).unwrap();
            assert_eq!(due.len(), 1);
            let waits = s.must_wait(&due[0]).unwrap();
            // Refused, or landed: nothing to wait for.
            s.mark_dead(seq, "409").unwrap();
            assert!(!s.must_wait(&due[0]).unwrap());
            s.mark_acked(next, None).unwrap();
            waits
        };
        let bump = ("bump_kitchen", r#"{"item_id":"d1"}"#);
        assert!(first_then(bump, ("unbump_kitchen", r#"{"item_id":"d1"}"#)));
        assert!(!first_then(bump, ("bump_kitchen", r#"{"item_id":"d2"}"#)));
        let hold = ("hold_table", r#"{"table_id":"t1","request":{}}"#);
        let swap = (
            "swap_tables",
            r#"{"request":{"table_a":"t2","table_b":"t1"}}"#,
        );
        for next in [
            ("release_table", r#"{"table_id":"t1","request":{}}"#),
            swap,
            (
                "seat_booking",
                r#"{"booking_id":"b","request":{"table_ids":["t1"]}}"#,
            ),
            (
                "unseat_booking",
                r#"{"booking_id":"b","request":{},"freed":["t2","t1"]}"#,
            ),
        ] {
            assert!(first_then(hold, next), "{next:?}");
        }
        assert!(!first_then(
            hold,
            ("release_table", r#"{"table_id":"t3","request":{}}"#)
        ));
        let wish = (
            "create_table_transfer",
            r#"{"transfer_id":"w","request":{}}"#,
        );
        assert!(first_then(
            wish,
            (
                "cancel_table_transfer",
                r#"{"transfer_id":"w","request":{}}"#
            )
        ));
        let cart = ("send_cart_to_kitchen", r#"{"cart_key":"k"}"#);
        assert!(first_then(cart, cart));
    }

    /// Doing a refused thing again queues it anew, and what waited for the first
    /// try waits for this one. One still on its way, or done, is not repeated.
    #[test]
    fn a_second_try_after_a_refusal_is_sent() {
        let s = Store::open("").unwrap();
        let try_ = |payload: &str| {
            s.enqueue(&NewOutboxOp {
                payload: payload.into(),
                ..till_op("bill:settle", "settle_open_ticket", Some("T"))
            })
            .unwrap()
        };
        let first = try_("first");
        assert_eq!(try_("again"), first, "a double tap is one op");
        s.enqueue(&NewOutboxOp {
            depends_on_seq: Some(first),
            ..till_op("bill:void", "void_order", Some("T"))
        })
        .unwrap();
        s.mark_dead_refused(first, "403", "orders.discount")
            .unwrap();
        let second = try_("second");
        assert!(second > first, "after what was queued since");
        let queued = s.list_active().unwrap();
        let sent = queued.iter().find(|i| i.seq == second).unwrap();
        assert_eq!(
            (sent.payload.as_str(), sent.status.as_str()),
            ("second", "pending")
        );
        assert!(s.refused_ops().unwrap().is_empty());
        assert_eq!(
            waits(&s),
            [("bill:void".into(), true), ("bill:settle".into(), false)],
            "and the two never wait for each other"
        );
        s.mark_acked(second, None).unwrap();
        assert_eq!(try_("third"), second);
        assert_eq!(
            s.pending().unwrap().len(),
            1,
            "a landed one is not repeated"
        );

        // A peer's op backed up here repeats by itself: refused stays refused.
        let backup = till_op("lanmirror:x", "lan_mirror", None);
        let seq = s.enqueue(&backup).unwrap();
        s.mark_dead(seq, "409").unwrap();
        assert_eq!(s.enqueue(&backup).unwrap(), seq);
        assert_eq!(s.dead_count().unwrap(), 1);
    }

    /// A pass lists the queue once. What it sends is the op as it stands at its
    /// turn: a choice changed meanwhile, and nothing that was taken away.
    #[test]
    fn an_op_is_sent_as_it_stands_at_its_turn() {
        let s = Store::open("").unwrap();
        let seq = s
            .enqueue(&till_op("attach:o", "attach_customer", None))
            .unwrap();
        assert_eq!(s.due_for_sync(i64::MAX, None).unwrap()[0].payload, "{}");
        s.set_payload(seq, "mona").unwrap();
        assert_eq!(s.mark_inflight(seq).unwrap().unwrap().payload, "mona");
        assert!(
            s.mark_inflight(seq).unwrap().is_none(),
            "already on its way"
        );
        s.wipe_outbox().unwrap();
        assert!(s.mark_inflight(seq).unwrap().is_none(), "taken away");
    }

    /// The manager list is for what a permission stopped: a void refused for want
    /// of one, tried again and refused for another reason, leaves it.
    #[test]
    fn a_later_refusal_no_manager_can_lift_leaves_the_manager_list() {
        let s = Store::open("").unwrap();
        let seq = s.enqueue(&till_op("b:void", "void_ticket", None)).unwrap();
        s.mark_dead_refused(seq, "403", "tickets.void").unwrap();
        assert_eq!(s.refused_ops().unwrap().len(), 1);
        s.requeue_dead().unwrap();
        s.mark_dead(seq, "409 already paid").unwrap();
        assert!(s.refused_ops().unwrap().is_empty());
        assert_eq!(s.dead_count().unwrap(), 1);
    }

    /// A sale is on the disk before the teller sees it done (2 = FULL), and a
    /// lone kv write never leaves the store at less.
    #[test]
    fn a_commit_waits_for_the_disk() {
        let s = Store::open("").unwrap();
        let level = || -> i64 {
            s.with_conn(|c| Ok(c.pragma_query_value(None, "synchronous", |r| r.get(0))?))
                .unwrap()
        };
        assert_eq!(level(), 2);
        s.kv_put("a", "1").unwrap();
        assert_eq!(level(), 2);
        s.kv_delete("a").unwrap();
        assert_eq!(level(), 2);
    }

    #[test]
    fn per_till_fifo_independent_tills() {
        let s = Store::open("").unwrap();
        let a1 = s
            .enqueue(&till_op("a1", "create_order", Some("A")))
            .unwrap();
        s.enqueue(&till_op("a2", "create_order", Some("A")))
            .unwrap();
        s.enqueue(&till_op("b1", "create_order", Some("B")))
            .unwrap();
        s.enqueue(&till_op("n1", "fire_open_ticket", None)).unwrap();
        let due = s.due_for_sync(now_ms() + 1, None).unwrap();
        let wait: Vec<(String, bool)> = due
            .iter()
            .map(|i| (i.id.clone(), s.must_wait(i).unwrap()))
            .collect();
        assert_eq!(
            wait,
            vec![
                ("a1".into(), false),
                ("a2".into(), true),  // behind a1 in till A
                ("b1".into(), false), // till B does not wait on A
                ("n1".into(), false), // till-less never waits on a till
            ]
        );
        // A inflight still holds A's tail; acked releases it.
        s.mark_inflight(a1).unwrap();
        let a2 = s
            .due_for_sync(now_ms() + 1, None)
            .unwrap()
            .into_iter()
            .find(|i| i.id == "a2")
            .unwrap();
        assert!(s.must_wait(&a2).unwrap());
        s.mark_acked(a1, None).unwrap();
        assert!(!s.must_wait(&a2).unwrap());
    }

    #[test]
    fn a_sale_waits_for_the_new_customer_it_names() {
        for customer in ["customer:hana", "lanmirror:create_customer:hana"] {
            let s = Store::open("").unwrap();
            let c = s
                .enqueue(&till_op(customer, "create_customer", None))
                .unwrap();
            for (id, who) in [("hers", "hana"), ("nobodys", "")] {
                let mut sale = till_op(id, "create_order", Some(id));
                sale.payload = serde_json::json!({"request": {"customer_id": who}}).to_string();
                s.enqueue(&sale).unwrap();
            }
            let waits = |id: &str| {
                let due = s.list_active().unwrap();
                s.must_wait(due.iter().find(|i| i.id == id).unwrap())
                    .unwrap()
            };
            // Hers named no dependency: her record failed once and is waiting.
            assert!(waits("hers"), "{customer}");
            assert!(!waits("nobodys"));
            s.mark_dead(c, "422").unwrap();
            assert!(!waits("hers"), "a rung sale is never held for good");
        }
    }

    #[test]
    fn dead_op_isolated_to_its_till() {
        let s = Store::open("").unwrap();
        let a1 = s
            .enqueue(&till_op("a1", "create_order", Some("A")))
            .unwrap();
        s.enqueue(&till_op("a2", "create_order", Some("A")))
            .unwrap();
        s.enqueue(&till_op("b1", "create_order", Some("B")))
            .unwrap();
        s.mark_dead(a1, "422").unwrap();
        let due = s.due_for_sync(now_ms() + 1, None).unwrap();
        for i in &due {
            assert!(
                !s.must_wait(i).unwrap(),
                "{} must not wait on a dead order",
                i.id
            );
        }
        // A dead OPEN holds only its own till.
        let t2 = Store::open("").unwrap();
        let open = t2.enqueue(&till_op("A", "open_till", Some("A"))).unwrap();
        t2.enqueue(&till_op("a1", "create_order", Some("A")))
            .unwrap();
        t2.enqueue(&till_op("b1", "create_order", Some("B")))
            .unwrap();
        t2.mark_dead(open, "transport").unwrap();
        let due = t2.due_for_sync(now_ms() + 1, None).unwrap();
        let a1 = due.iter().find(|i| i.id == "a1").unwrap();
        let b1 = due.iter().find(|i| i.id == "b1").unwrap();
        assert!(t2.must_wait(a1).unwrap());
        assert!(!t2.must_wait(b1).unwrap());
        assert_eq!(t2.dead_count_by_till().unwrap(), vec![("A".to_string(), 1)]);
        // Retry for the till revives the open and releases its queue.
        assert_eq!(t2.requeue_dead_for_till("A").unwrap(), 1);
        assert_eq!(t2.list_active_for_till("A").unwrap().len(), 2);
    }

    #[test]
    fn close_waits_on_pending_not_dead() {
        let s = Store::open("").unwrap();
        let o1 = s
            .enqueue(&till_op("o1", "create_order", Some("T")))
            .unwrap();
        let o2 = s
            .enqueue(&till_op("o2", "cash_movement", Some("T")))
            .unwrap();
        let close = s
            .enqueue(&till_op("T:close", "close_till", Some("T")))
            .unwrap();
        assert!(s.has_live_till_writes("T", close).unwrap());
        s.mark_acked(o1, None).unwrap();
        assert!(
            s.has_live_till_writes("T", close).unwrap(),
            "o2 still pending"
        );
        s.mark_dead(o2, "boom").unwrap();
        assert!(
            !s.has_live_till_writes("T", close).unwrap(),
            "a dead write does not hold the close"
        );
        // A write queued AFTER the close (higher seq) never holds it.
        s.enqueue(&till_op("late", "create_order", Some("T")))
            .unwrap();
        assert!(!s.has_live_till_writes("T", close).unwrap());
        // Another till's writes never hold it.
        s.enqueue(&till_op("x", "create_order", Some("U"))).unwrap();
        assert!(!s.has_live_till_writes("T", close).unwrap());
    }

    #[test]
    fn kv_atomic_commits_every_write_or_none() {
        let s = Store::open("").unwrap();
        s.kv_put("a", "1").unwrap();
        s.kv_atomic(|| {
            s.kv_put("a", "2")?;
            s.kv_put("b", "x")?;
            assert_eq!(s.kv_get("a")?.as_deref(), Some("2"), "reads its own write");
            s.kv_delete("b")?;
            assert_eq!(s.kv_get("b")?, None, "and its own delete");
            s.kv_put("c", "3")?;
            s.enqueue(&op("o1"))?;
            Ok(())
        })
        .unwrap();
        assert_eq!(s.kv_get("a").unwrap().as_deref(), Some("2"));
        assert_eq!(s.kv_get("b").unwrap(), None);
        assert_eq!(s.kv_get("c").unwrap().as_deref(), Some("3"));
        assert_eq!(
            s.pending().unwrap().len(),
            1,
            "the op landed with the writes"
        );

        let refused: CoreResult<()> = s.kv_atomic(|| {
            s.kv_put("a", "3")?;
            s.enqueue(&op("o2"))?;
            Err(crate::error::CoreError::Validation {
                field: "x".into(),
                detail: "no".into(),
            })
        });
        assert!(refused.is_err());
        assert_eq!(
            s.kv_get("a").unwrap().as_deref(),
            Some("2"),
            "nothing of a refusal lands"
        );
        assert_eq!(s.pending().unwrap().len(), 1);
    }

    #[test]
    fn kv_atomic_is_one_transaction_a_failed_commit_writes_nothing() {
        let s = Store::open("").unwrap();
        s.kv_put("a", "1").unwrap();
        let out = s.kv_atomic(|| {
            s.kv_put("a", "2")?;
            s.kv_put("b", "2")?;
            // The commit is the next store access, and it fails.
            s.inject_fault(0, FaultKind::WritesFail);
            Ok(())
        });
        s.clear_faults();
        assert!(out.is_err());
        assert_eq!(s.kv_get("a").unwrap().as_deref(), Some("1"));
        assert_eq!(s.kv_get("b").unwrap(), None);
    }

    #[test]
    fn kv_atomic_is_invisible_to_other_threads_until_it_commits() {
        let s = std::sync::Arc::new(Store::open("").unwrap());
        s.kv_atomic(|| {
            s.kv_put("k", "mine")?;
            let other = std::sync::Arc::clone(&s);
            let seen = std::thread::spawn(move || {
                other.kv_put("elsewhere", "direct").unwrap();
                other.kv_get("k").unwrap()
            })
            .join()
            .unwrap();
            assert_eq!(seen, None, "another thread reads the store, not this batch");
            Ok(())
        })
        .unwrap();
        assert_eq!(s.kv_get("k").unwrap().as_deref(), Some("mine"));
        assert_eq!(s.kv_get("elsewhere").unwrap().as_deref(), Some("direct"));
    }

    #[test]
    fn a_nested_kv_atomic_that_fails_takes_back_only_its_own_writes() {
        let s = Store::open("").unwrap();
        s.kv_atomic(|| {
            s.kv_put("outer", "1")?;
            let inner: CoreResult<()> = s.kv_atomic(|| {
                s.kv_put("inner", "1")?;
                s.kv_put("outer", "changed")?;
                Err(crate::error::CoreError::Validation {
                    field: "x".into(),
                    detail: "no".into(),
                })
            });
            assert!(inner.is_err());
            s.kv_atomic(|| s.kv_put("kept", "1"))?;
            Ok(())
        })
        .unwrap();
        assert_eq!(s.kv_get("outer").unwrap().as_deref(), Some("1"));
        assert_eq!(s.kv_get("inner").unwrap(), None);
        assert_eq!(s.kv_get("kept").unwrap().as_deref(), Some("1"));
    }

    #[test]
    fn a_panic_inside_kv_atomic_leaves_the_thread_writing_straight_through() {
        let s = Store::open("").unwrap();
        let caught = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let _: CoreResult<()> = s.kv_atomic(|| {
                s.kv_put("lost", "1").unwrap();
                panic!("boom");
            });
        }));
        assert!(caught.is_err());
        assert_eq!(s.kv_get("lost").unwrap(), None);
        s.kv_put("after", "1").unwrap();
        assert_eq!(
            s.kv_list_prefix("after").unwrap(),
            vec![("after".to_string(), "1".to_string())],
            "written, not held for a batch nobody commits"
        );
    }

    #[test]
    fn kv_list_prefix_inside_kv_atomic_sees_its_own_writes() {
        let s = Store::open("").unwrap();
        s.kv_put("p:a", "1").unwrap();
        s.kv_put("p:b", "1").unwrap();
        s.kv_atomic(|| {
            s.kv_delete("p:a")?;
            s.kv_put("p:c", "2")?;
            s.kv_put("q:z", "2")?;
            let keys: Vec<String> = s
                .kv_list_prefix("p:")?
                .into_iter()
                .map(|(k, _)| k)
                .collect();
            assert_eq!(keys, vec!["p:b".to_string(), "p:c".to_string()]);
            Ok(())
        })
        .unwrap();
    }

    #[test]
    fn kv_list_prefix_is_literal() {
        let s = Store::open("").unwrap();
        s.kv_put("device_till:u1", "t1").unwrap();
        s.kv_put("device_till:u2", "t2").unwrap();
        s.kv_put("device_tillXu3", "t3").unwrap();
        let rows = s.kv_list_prefix("device_till:").unwrap();
        assert_eq!(rows.len(), 2);
    }

    fn op(id: &str) -> NewOutboxOp {
        NewOutboxOp {
            id: id.into(),
            op_type: "create_order".into(),
            idempotency_key: id.into(),
            payload: r#"{"total":2280}"#.into(),
            event_at: "2026-06-19T10:00:00Z".into(),
            ..Default::default()
        }
    }

    #[test]
    fn kv_roundtrip_and_overwrite() {
        let s = Store::open("").unwrap();
        assert_eq!(s.kv_get("menu").unwrap(), None);
        s.kv_put("menu", "[1,2]").unwrap();
        assert_eq!(s.kv_get("menu").unwrap().as_deref(), Some("[1,2]"));
        s.kv_put("menu", "[3]").unwrap();
        assert_eq!(s.kv_get("menu").unwrap().as_deref(), Some("[3]"));
    }

    #[test]
    fn id_map_and_cursor_roundtrip() {
        let s = Store::open("").unwrap();
        s.id_map_put("order", "local-1", "srv-99").unwrap();
        assert_eq!(
            s.id_map_get("order", "local-1").unwrap().as_deref(),
            Some("srv-99")
        );
        assert_eq!(s.id_map_get("order", "missing").unwrap(), None);
        assert_eq!(s.cursor_get("orders").unwrap(), 0);
        s.cursor_set("orders", 42).unwrap();
        assert_eq!(s.cursor_get("orders").unwrap(), 42);
    }

    #[test]
    fn enqueue_is_idempotent_on_id() {
        let s = Store::open("").unwrap();
        let seq1 = s.enqueue(&op("o1")).unwrap();
        let seq2 = s.enqueue(&op("o1")).unwrap(); // same id → no dup
        assert_eq!(seq1, seq2);
        assert_eq!(s.pending_count().unwrap(), 1);
    }

    #[test]
    fn outbox_fifo_and_ack_dead() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        let b = s.enqueue(&op("b")).unwrap();
        assert!(a < b);
        let pend = s.pending().unwrap();
        assert_eq!(
            pend.iter().map(|i| i.id.as_str()).collect::<Vec<_>>(),
            vec!["a", "b"]
        );

        s.mark_acked(a, Some("server-a")).unwrap();
        assert_eq!(s.pending_count().unwrap(), 1);
        assert_eq!(s.pending().unwrap()[0].id, "b");

        s.mark_dead(b, "4xx rejected").unwrap();
        assert_eq!(s.pending_count().unwrap(), 0);
    }

    #[test]
    fn list_active_requeue_and_discard() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        s.enqueue(&op("b")).unwrap();
        s.mark_acked(a, Some("srv")).unwrap(); // acked → hidden from list_active

        // b still pending → shown; a (acked) hidden.
        let active = s.list_active().unwrap();
        assert_eq!(
            active.iter().map(|i| i.id.as_str()).collect::<Vec<_>>(),
            vec!["b"]
        );

        // Kill b, then it shows as dead and is requeue/discard-able.
        let b_seq = active[0].seq;
        s.mark_dead(b_seq, "boom").unwrap();
        assert_eq!(s.list_active().unwrap()[0].status, "dead");
        assert!(!s.discard_dead("a").unwrap()); // a is acked, not dead → no-op
        assert_eq!(s.requeue_dead().unwrap(), 1);
        assert_eq!(s.list_active().unwrap()[0].status, "pending");
        assert_eq!(s.pending_count().unwrap(), 1);

        // Kill again, then discard it.
        s.mark_dead(b_seq, "boom2").unwrap();
        assert!(s.discard_dead("b").unwrap());
        assert!(s.list_active().unwrap().is_empty());
    }

    fn op_with(
        id: &str,
        op_type: &str,
        till_id: Option<&str>,
        depends_on_seq: Option<i64>,
    ) -> NewOutboxOp {
        NewOutboxOp {
            id: id.into(),
            op_type: op_type.into(),
            idempotency_key: id.into(),
            payload: "{}".into(),
            event_at: "2026-06-19T10:00:00Z".into(),
            depends_on_seq,
            till_id: till_id.map(|s| s.into()),
            ..Default::default()
        }
    }

    #[test]
    fn open_upgrades_an_old_schema_db_without_erroring() {
        // Reproduces the startup crash: an app updated in place has a DB whose
        // `outbox` predates the offline-orchestration columns. Opening it MUST
        // migrate (not fail on the backoff index that references a new column).
        let path = std::env::temp_dir().join("madar_old_schema_upgrade_test.sqlite");
        let _ = std::fs::remove_file(&path);
        {
            let conn = Connection::open(&path).unwrap();
            conn.execute_batch(
                "CREATE TABLE outbox (
                   seq INTEGER PRIMARY KEY AUTOINCREMENT,
                   id TEXT NOT NULL UNIQUE, op_type TEXT NOT NULL,
                   idempotency_key TEXT NOT NULL, payload TEXT NOT NULL,
                   event_at TEXT NOT NULL, enqueued_at TEXT NOT NULL,
                   status TEXT NOT NULL DEFAULT 'pending', attempts INTEGER NOT NULL DEFAULT 0,
                   last_error TEXT, server_id TEXT, depends_on_seq INTEGER);
                 INSERT INTO outbox(id,op_type,idempotency_key,payload,event_at,enqueued_at)
                   VALUES('old-1','create_order','old-1','{}','t','t');",
            )
            .unwrap();
        }
        // Opening with the CURRENT schema must NOT error (the bug threw here).
        let s = Store::open(path.to_str().unwrap()).expect("open must migrate, not crash");
        // The pre-existing row survives and the new columns defaulted sanely.
        let due = s.due_for_sync(now_ms() + 1, None).unwrap();
        assert_eq!(due.len(), 1);
        assert_eq!(due[0].id, "old-1");
        assert_eq!(due[0].next_attempt_at, 0);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn due_for_sync_respects_backoff_gate() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        s.enqueue(&op("b")).unwrap();
        // Back 'a' off into the future; only 'b' is due now.
        s.mark_retry(a, "transient", 9_000_000_000_000).unwrap();
        let due: Vec<_> = s
            .due_for_sync(1_000, None)
            .unwrap()
            .into_iter()
            .map(|i| i.id)
            .collect();
        assert_eq!(due, vec!["b"]);
        // Past 'a's gate, both are due, FIFO.
        let due2: Vec<_> = s
            .due_for_sync(9_999_999_999_999, None)
            .unwrap()
            .into_iter()
            .map(|i| i.id)
            .collect();
        assert_eq!(due2, vec!["a", "b"]);
        // mark_retry bumped attempts; mark_retry_no_count must not.
        assert_eq!(
            s.due_for_sync(9_999_999_999_999, None).unwrap()[0].attempts,
            1
        );
    }

    #[test]
    fn user_scoping_excludes_other_tellers() {
        let s = Store::open("").unwrap();
        s.enqueue(&NewOutboxOp {
            user_id: Some("alice".into()),
            ..op("a")
        })
        .unwrap();
        s.enqueue(&NewOutboxOp {
            user_id: Some("bob".into()),
            ..op("b")
        })
        .unwrap();
        s.enqueue(&op("legacy")).unwrap(); // NULL user → always included
        let due: Vec<_> = s
            .due_for_sync(now_ms() + 1, Some("alice"))
            .unwrap()
            .into_iter()
            .map(|i| i.id)
            .collect();
        assert_eq!(due, vec!["a", "legacy"]);
    }

    #[test]
    fn gating_and_dependency_lookups() {
        let s = Store::open("").unwrap();
        let open = s
            .enqueue(&op_with("shiftX", "open_till", Some("shiftX"), None))
            .unwrap();
        let ord = s
            .enqueue(&op_with("o1", "create_order", Some("shiftX"), Some(open)))
            .unwrap();
        s.enqueue(&op_with(
            "shiftX:close",
            "close_till",
            Some("shiftX"),
            Some(open),
        ))
        .unwrap();

        assert_eq!(s.status_of_seq(open).unwrap().as_deref(), Some("pending"));
        assert_eq!(s.live_seq_of("shiftX").unwrap(), Some(open));
        // The close must wait — an order for the shift is still live.
        assert!(s
            .has_live_till_writes("shiftX", s.live_seq_of("shiftX:close").unwrap().unwrap())
            .unwrap());
        // Order acked → no live shift writes left → close may proceed.
        s.mark_acked(ord, Some("srv-o1")).unwrap();
        assert!(!s
            .has_live_till_writes("shiftX", s.live_seq_of("shiftX:close").unwrap().unwrap())
            .unwrap());
        // Acked op is no longer a live dependency target.
        assert_eq!(s.live_seq_of("o1").unwrap(), None);
    }

    #[test]
    fn list_active_of_types_matches_list_active_then_filter() {
        let s = Store::open("").unwrap();
        for (id, ty) in [
            ("o1", "create_order"),
            ("m1", "cash_movement"),
            ("o2", "create_order"),
            ("v1", "void_order"),
        ] {
            let mut it = op(id);
            it.op_type = ty.into();
            s.enqueue(&it).unwrap();
        }
        // A discarded/acked row must stay out of both, exactly as before.
        let seq = s.due_for_sync(now_ms() + 1, None).unwrap()[0].seq;
        s.mark_acked(seq, Some("srv")).unwrap();

        for types in [
            vec!["create_order"],
            vec!["cash_movement"],
            vec!["create_order", "cash_movement"],
            vec!["void_order"],
        ] {
            let narrowed: Vec<String> = s
                .list_active_of_types(&types)
                .unwrap()
                .into_iter()
                .map(|i| i.id)
                .collect();
            let by_hand: Vec<String> = s
                .list_active()
                .unwrap()
                .into_iter()
                .filter(|i| types.contains(&i.op_type.as_str()))
                .map(|i| i.id)
                .collect();
            assert_eq!(narrowed, by_hand, "types {types:?}");
        }
        // Empty selection asks for nothing rather than degenerating to "everything".
        assert!(s.list_active_of_types(&[]).unwrap().is_empty());
    }

    /// `LIKE` would read the `_` in `cache:till_orders:` as a wildcard and let
    /// the sweep reach keys it was never scoped to; the prefix match must be literal.
    #[test]
    fn reclaim_free_pages_is_idempotent_and_records_its_one_time_migration() {
        let s = Store::open("").unwrap();
        s.kv_put("cache:order:1", "{}").unwrap();
        s.reclaim_free_pages().unwrap();
        // The one-time auto_vacuum migration is recorded, so it never re-VACUUMs.
        assert_eq!(
            s.kv_get("store:auto_vacuum_migrated").unwrap().as_deref(),
            Some("1")
        );
        // Safe to run again, and it leaves real data alone.
        s.reclaim_free_pages().unwrap();
        assert!(s.kv_get("cache:order:1").unwrap().is_some());
    }

    #[test]
    fn inflight_recovery_and_purge() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        s.mark_inflight(a).unwrap();
        assert!(s.due_for_sync(now_ms() + 1, None).unwrap().is_empty()); // inflight isn't due
        assert_eq!(s.recover_inflight().unwrap(), 1);
        assert_eq!(s.due_for_sync(now_ms() + 1, None).unwrap()[0].id, "a"); // back to pending
                                                                            // Acked + purge.
        let seq = s.due_for_sync(now_ms() + 1, None).unwrap()[0].seq;
        s.mark_acked(seq, Some("srv")).unwrap();
        assert_eq!(s.purge_acked_older_than(now_ms() - 1000).unwrap(), 0); // too fresh
        assert_eq!(s.purge_acked_older_than(now_ms() + 1000).unwrap(), 1); // now purged
    }

    // ════════════════════════════════════════════════════════════════════════
    // UPGRADE / MIGRATION PATH
    //
    // An app updated in place inherits a DB whose `outbox` predates the
    // offline-orchestration columns. `Store::open` MUST migrate it (adding the
    // missing columns + the backoff-gate index) rather than crash on the index
    // that references a column that doesn't exist yet. One test per missing
    // column, a fully-old-schema variant, and a re-open idempotency check.
    // ════════════════════════════════════════════════════════════════════════

    /// Unique on-disk path per test (no shared-fixture collisions when the suite
    /// runs in parallel). Pre-removed so a leftover from a prior run can't taint.
    fn temp_db(tag: &str) -> std::path::PathBuf {
        let path = std::env::temp_dir().join(format!("madar_store_mig_{tag}.sqlite"));
        let _ = std::fs::remove_file(&path);
        // WAL/SHM siblings can linger and confuse a re-create; clear them too.
        let _ = std::fs::remove_file(path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(path.with_extension("sqlite-shm"));
        path
    }

    /// Build an `outbox` table whose column set is the modern shape MINUS the
    /// columns named in `omit`, then insert one pending row. The omitted columns
    /// are exactly the ones the migrations are responsible for adding back. The
    /// `outbox_due` index is intentionally NOT created (old DBs lacked it).
    fn build_old_outbox(path: &std::path::Path, omit: &[&str]) {
        // The full post-migration column set, in DDL order, with type+constraints.
        let all: &[(&str, &str)] = &[
            ("next_attempt_at", "INTEGER NOT NULL DEFAULT 0"),
            ("synced_at", "INTEGER"),
            ("user_id", "TEXT"),
            ("clock_offset_ms", "INTEGER"),
            ("shift_id", "TEXT"),
            ("till_id", "TEXT"),
            ("device_id", "TEXT"),
            ("entity_type", "TEXT"),
            ("entity_id", "TEXT"),
        ];
        // Columns that always existed pre-orchestration (never omitted).
        let mut cols = vec![
            "seq INTEGER PRIMARY KEY AUTOINCREMENT".to_string(),
            "id TEXT NOT NULL UNIQUE".to_string(),
            "op_type TEXT NOT NULL".to_string(),
            "idempotency_key TEXT NOT NULL".to_string(),
            "payload TEXT NOT NULL".to_string(),
            "event_at TEXT NOT NULL".to_string(),
            "enqueued_at TEXT NOT NULL".to_string(),
            "status TEXT NOT NULL DEFAULT 'pending'".to_string(),
            "attempts INTEGER NOT NULL DEFAULT 0".to_string(),
            "last_error TEXT".to_string(),
            "server_id TEXT".to_string(),
            "depends_on_seq INTEGER".to_string(),
        ];
        for (name, decl) in all {
            if !omit.contains(name) {
                cols.push(format!("{name} {decl}"));
            }
        }
        let ddl = format!("CREATE TABLE outbox (\n  {}\n);", cols.join(",\n  "));
        let conn = Connection::open(path).unwrap();
        conn.execute_batch(&ddl).unwrap();
        // The other tables exist in old DBs too; create them so a real open is faithful.
        conn.execute_batch(
            "CREATE TABLE IF NOT EXISTS kv (k TEXT PRIMARY KEY, v TEXT NOT NULL, updated_at TEXT NOT NULL);
             CREATE TABLE IF NOT EXISTS id_map (entity_type TEXT NOT NULL, client_temp_id TEXT NOT NULL, server_id TEXT NOT NULL, PRIMARY KEY(entity_type, client_temp_id));
             CREATE TABLE IF NOT EXISTS sync_cursors (stream TEXT PRIMARY KEY, last_server_seq INTEGER NOT NULL DEFAULT 0);
             CREATE INDEX IF NOT EXISTS outbox_status_seq ON outbox(status, seq);",
        )
        .unwrap();
        conn.execute(
            "INSERT INTO outbox(id,op_type,idempotency_key,payload,event_at,enqueued_at)
             VALUES('old-1','create_order','old-1','{}','2026-06-19T10:00:00Z','2026-06-19T10:00:00Z')",
            [],
        )
        .unwrap();
        // Drop the connection (and its lock) before the Store re-opens the file.
        drop(conn);
    }

    /// After a migrating open, the single pre-existing 'old-1' row must survive,
    /// be readable through the `COLS` mapper (proving every new column exists and
    /// maps), and have sane defaults: ready-now backoff, NULL orchestration fields.
    fn assert_old_row_survives_with_defaults(s: &Store) {
        // due_for_sync exercises next_attempt_at + user scoping over the migrated row.
        let due = s.due_for_sync(now_ms() + 10_000, None).unwrap();
        assert_eq!(due.len(), 1, "the migrated row must be due");
        let row = &due[0];
        assert_eq!(row.id, "old-1");
        assert_eq!(row.status, "pending");
        assert_eq!(
            row.next_attempt_at, 0,
            "missing next_attempt_at defaults to 0 (ready now)"
        );
        assert_eq!(row.user_id, None, "legacy row has NULL user_id");
        assert_eq!(row.clock_offset_ms, None);
        assert_eq!(row.till_id, None);
        // pending() round-trips the same row through the full mapper independently.
        assert_eq!(s.pending().unwrap().len(), 1);
        // The backoff-gate index must now exist (open creates it post-migration).
        let cnt: i64 = s
            .lock()
            .query_row(
                "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='outbox_due'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(cnt, 1, "outbox_due index must exist after open");
    }

    #[test]
    fn migrate_missing_next_attempt_at() {
        let path = temp_db("missing_naa");
        build_old_outbox(&path, &["next_attempt_at"]);
        let s = Store::open(path.to_str().unwrap()).expect("open must add next_attempt_at + index");
        assert_old_row_survives_with_defaults(&s);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn migrate_missing_synced_at() {
        let path = temp_db("missing_synced");
        build_old_outbox(&path, &["synced_at"]);
        let s = Store::open(path.to_str().unwrap()).expect("open must add synced_at");
        assert_old_row_survives_with_defaults(&s);
        // purge keys off synced_at; with the column freshly added the row is NULL,
        // so it must never be purged (and the query must not error on the new col).
        s.enqueue(&op("fresh")).unwrap();
        assert_eq!(s.purge_acked_older_than(now_ms() + 10_000).unwrap(), 0);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn migrate_missing_user_id() {
        let path = temp_db("missing_user");
        build_old_outbox(&path, &["user_id"]);
        let s = Store::open(path.to_str().unwrap()).expect("open must add user_id");
        assert_old_row_survives_with_defaults(&s);
        // The NULL-user legacy row is included under any teller's scope.
        let scoped: Vec<_> = s
            .due_for_sync(now_ms() + 10_000, Some("alice"))
            .unwrap()
            .into_iter()
            .map(|i| i.id)
            .collect();
        assert_eq!(scoped, vec!["old-1"]);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn migrate_missing_clock_offset_ms() {
        let path = temp_db("missing_clock");
        build_old_outbox(&path, &["clock_offset_ms"]);
        let s = Store::open(path.to_str().unwrap()).expect("open must add clock_offset_ms");
        assert_old_row_survives_with_defaults(&s);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn migrate_missing_shift_id() {
        let path = temp_db("missing_shift");
        build_old_outbox(
            &path,
            &[
                "shift_id",
                "till_id",
                "device_id",
                "entity_type",
                "entity_id",
            ],
        );
        let s = Store::open(path.to_str().unwrap()).expect("open must add till_id");
        assert_old_row_survives_with_defaults(&s);
        // shift gating queries the freshly-added column without erroring.
        assert!(!s.has_live_till_writes("any-shift", -1).unwrap());
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn migrate_fully_old_schema_all_columns_missing() {
        // The realistic upgrade: NONE of the orchestration columns nor the
        // outbox_due index exist. All five ALTERs + the index must run.
        let path = temp_db("all_missing");
        build_old_outbox(
            &path,
            &[
                "next_attempt_at",
                "synced_at",
                "user_id",
                "clock_offset_ms",
                "shift_id",
                "till_id",
                "device_id",
                "entity_type",
                "entity_id",
            ],
        );
        let s = Store::open(path.to_str().unwrap()).expect("open must fully migrate, not crash");
        assert_old_row_survives_with_defaults(&s);
        // The migrated store is fully functional end-to-end: enqueue + drain + ack.
        let seq = s.due_for_sync(now_ms() + 10_000, None).unwrap()[0].seq;
        s.mark_inflight(seq).unwrap();
        s.mark_acked(seq, Some("srv")).unwrap();
        assert_eq!(s.pending_count().unwrap(), 0);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn reopen_twice_is_idempotent() {
        // Re-running migrations on an already-current DB must be a no-op (the
        // ALTERs raise "duplicate column" which open swallows). Open three times.
        let path = temp_db("reopen_idem");
        build_old_outbox(
            &path,
            &[
                "next_attempt_at",
                "synced_at",
                "user_id",
                "clock_offset_ms",
                "shift_id",
                "till_id",
                "device_id",
                "entity_type",
                "entity_id",
            ],
        );
        {
            let s = Store::open(path.to_str().unwrap()).expect("first open migrates");
            s.enqueue(&op("after-migrate")).unwrap();
            assert_eq!(s.pending_count().unwrap(), 2); // old-1 + after-migrate
        }
        {
            let s = Store::open(path.to_str().unwrap()).expect("second open is a no-op migrate");
            assert_eq!(s.pending_count().unwrap(), 2);
            // old-1 still carries its migrated defaults (don't assert total count
            // here — there are now 2 pending rows).
            let old = s
                .due_for_sync(now_ms() + 10_000, None)
                .unwrap()
                .into_iter()
                .find(|i| i.id == "old-1")
                .expect("old-1 still present after re-open");
            assert_eq!(old.status, "pending");
            assert_eq!(old.next_attempt_at, 0);
            assert_eq!(old.user_id, None);
            assert_eq!(old.clock_offset_ms, None);
            assert_eq!(old.till_id, None);
        }
        {
            // Third open on the now-modern DB must also succeed unchanged.
            let s = Store::open(path.to_str().unwrap()).expect("third open still fine");
            assert_eq!(s.pending_count().unwrap(), 2);
        }
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn open_on_fresh_db_runs_migrations_as_noops() {
        // A brand-new DB already has every column via SCHEMA; the ALTERs all hit
        // "duplicate column" and are swallowed, and open still succeeds.
        let path = temp_db("fresh_noop");
        {
            let s = Store::open(path.to_str().unwrap()).expect("fresh open");
            s.enqueue(&op("x")).unwrap();
        }
        let s = Store::open(path.to_str().unwrap()).expect("re-open fresh DB");
        assert_eq!(s.pending_count().unwrap(), 1);
        let _ = std::fs::remove_file(&path);
    }

    // ════════════════════════════════════════════════════════════════════════
    // KV / id_map / cursors — boundary + overwrite coverage
    // ════════════════════════════════════════════════════════════════════════

    #[test]
    fn kv_empty_value_and_missing_key() {
        let s = Store::open("").unwrap();
        // Missing key → None.
        assert_eq!(s.kv_get("nope").unwrap(), None);
        // Empty-string value is a real stored value, distinct from absent.
        s.kv_put("blank", "").unwrap();
        assert_eq!(s.kv_get("blank").unwrap().as_deref(), Some(""));
        // Overwrite back to non-empty.
        s.kv_put("blank", "x").unwrap();
        assert_eq!(s.kv_get("blank").unwrap().as_deref(), Some("x"));
    }

    #[test]
    fn id_map_overwrite_updates_server_id() {
        let s = Store::open("").unwrap();
        s.id_map_put("order", "local-1", "srv-1").unwrap();
        // Re-put same (entity, temp) updates the server id in place.
        s.id_map_put("order", "local-1", "srv-2").unwrap();
        assert_eq!(
            s.id_map_get("order", "local-1").unwrap().as_deref(),
            Some("srv-2")
        );
        // Same temp id under a DIFFERENT entity type is a distinct row.
        s.id_map_put("shift", "local-1", "srv-shift").unwrap();
        assert_eq!(
            s.id_map_get("shift", "local-1").unwrap().as_deref(),
            Some("srv-shift")
        );
        assert_eq!(
            s.id_map_get("order", "local-1").unwrap().as_deref(),
            Some("srv-2")
        );
    }

    #[test]
    fn cursor_defaults_zero_and_overwrites() {
        let s = Store::open("").unwrap();
        assert_eq!(s.cursor_get("unknown").unwrap(), 0); // default for absent stream
        s.cursor_set("orders", 10).unwrap();
        s.cursor_set("orders", 5).unwrap(); // set is an unconditional overwrite (not max)
        assert_eq!(s.cursor_get("orders").unwrap(), 5);
        // Streams are independent.
        s.cursor_set("shifts", 99).unwrap();
        assert_eq!(s.cursor_get("orders").unwrap(), 5);
        assert_eq!(s.cursor_get("shifts").unwrap(), 99);
    }

    // ════════════════════════════════════════════════════════════════════════
    // due_for_sync — backoff boundary + FIFO + status filtering
    // ════════════════════════════════════════════════════════════════════════

    #[test]
    fn due_for_sync_gate_is_inclusive_boundary() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        // Gate the row exactly at t=1000.
        s.mark_retry(a, "x", 1000).unwrap();
        // now < gate → not due.
        assert!(s.due_for_sync(999, None).unwrap().is_empty());
        // now == gate → due (predicate is `next_attempt_at <= now_ms`).
        assert_eq!(s.due_for_sync(1000, None).unwrap().len(), 1);
        // now > gate → due.
        assert_eq!(s.due_for_sync(1001, None).unwrap().len(), 1);
    }

    #[test]
    fn due_for_sync_excludes_non_pending_statuses() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        let b = s.enqueue(&op("b")).unwrap();
        let c = s.enqueue(&op("c")).unwrap();
        s.mark_inflight(a).unwrap(); // inflight: excluded
        s.mark_acked(b, Some("srv")).unwrap(); // acked: excluded
                                               // dead c: excluded too.
        s.mark_dead(c, "boom").unwrap();
        assert!(s.due_for_sync(now_ms() + 10_000, None).unwrap().is_empty());
    }

    #[test]
    fn due_for_sync_is_fifo_by_seq() {
        let s = Store::open("").unwrap();
        // Enqueue out of "alphabetical" order to prove ordering is by seq, not id.
        s.enqueue(&op("zeta")).unwrap();
        s.enqueue(&op("alpha")).unwrap();
        s.enqueue(&op("mid")).unwrap();
        let ids: Vec<_> = s
            .due_for_sync(now_ms() + 10_000, None)
            .unwrap()
            .into_iter()
            .map(|i| i.id)
            .collect();
        assert_eq!(ids, vec!["zeta", "alpha", "mid"]);
    }

    #[test]
    fn due_for_sync_empty_queue_returns_empty() {
        let s = Store::open("").unwrap();
        assert!(s.due_for_sync(now_ms(), None).unwrap().is_empty());
        assert!(s.due_for_sync(now_ms(), Some("alice")).unwrap().is_empty());
    }

    #[test]
    fn clear_network_backoff_ungates_only_no_count_pending() {
        let s = Store::open("").unwrap();
        let net = s.enqueue(&op("net")).unwrap();
        let srv = s.enqueue(&op("srv")).unwrap();
        s.enqueue(&op("fresh")).unwrap(); // never attempted; gate already 0
                                          // A connectivity blip reschedules WITHOUT counting (attempts stays 0).
        s.mark_retry_no_count(net, now_ms() + 60_000).unwrap();
        // A server error backs off WITH a count bump (attempts=1).
        s.mark_retry(srv, "5xx", now_ms() + 60_000).unwrap();
        // Before: only "fresh" is due (net + srv gated into the future).
        let before: Vec<_> = s
            .due_for_sync(now_ms(), None)
            .unwrap()
            .into_iter()
            .map(|i| i.id)
            .collect();
        assert_eq!(before, vec!["fresh"]);
        // The reconnect path un-gates ONLY the no-count item.
        assert_eq!(s.clear_network_backoff().unwrap(), 1);
        let after: Vec<_> = s
            .due_for_sync(now_ms(), None)
            .unwrap()
            .into_iter()
            .map(|i| i.id)
            .collect();
        assert!(
            after.contains(&"net".to_string()),
            "the connectivity-gated item is now due"
        );
        assert!(
            !after.contains(&"srv".to_string()),
            "the counted server backoff stays gated"
        );
        assert!(after.contains(&"fresh".to_string()));
    }

    #[test]
    fn due_for_sync_scoped_excludes_pure_other_teller() {
        let s = Store::open("").unwrap();
        s.enqueue(&NewOutboxOp {
            user_id: Some("bob".into()),
            ..op("b")
        })
        .unwrap();
        // Alice's scope sees nothing (bob's op + no legacy NULL rows).
        assert!(s
            .due_for_sync(now_ms() + 10_000, Some("alice"))
            .unwrap()
            .is_empty());
        // Bob's scope sees his own op.
        let ids: Vec<_> = s
            .due_for_sync(now_ms() + 10_000, Some("bob"))
            .unwrap()
            .into_iter()
            .map(|i| i.id)
            .collect();
        assert_eq!(ids, vec!["b"]);
    }

    // ════════════════════════════════════════════════════════════════════════
    // status_of_seq / live_seq_of
    // ════════════════════════════════════════════════════════════════════════

    #[test]
    fn status_of_seq_tracks_transitions_and_unknown() {
        let s = Store::open("").unwrap();
        assert_eq!(s.status_of_seq(99999).unwrap(), None); // no such seq
        let a = s.enqueue(&op("a")).unwrap();
        assert_eq!(s.status_of_seq(a).unwrap().as_deref(), Some("pending"));
        s.mark_inflight(a).unwrap();
        assert_eq!(s.status_of_seq(a).unwrap().as_deref(), Some("inflight"));
        s.mark_dead(a, "boom").unwrap();
        assert_eq!(s.status_of_seq(a).unwrap().as_deref(), Some("dead"));
        s.requeue_dead().unwrap();
        assert_eq!(s.status_of_seq(a).unwrap().as_deref(), Some("pending"));
        s.mark_acked(a, None).unwrap();
        assert_eq!(s.status_of_seq(a).unwrap().as_deref(), Some("acked"));
    }

    #[test]
    fn live_seq_of_covers_live_states_and_acked_and_missing() {
        let s = Store::open("").unwrap();
        assert_eq!(s.live_seq_of("ghost").unwrap(), None); // never enqueued
        let a = s.enqueue(&op("a")).unwrap();
        assert_eq!(s.live_seq_of("a").unwrap(), Some(a)); // pending counts as live
        s.mark_inflight(a).unwrap();
        assert_eq!(s.live_seq_of("a").unwrap(), Some(a)); // inflight counts
        s.mark_dead(a, "x").unwrap();
        assert_eq!(s.live_seq_of("a").unwrap(), Some(a)); // dead counts (still a real row)
        s.mark_acked(a, Some("srv")).unwrap();
        assert_eq!(s.live_seq_of("a").unwrap(), None); // acked is NOT a live dep target
    }

    /// A dead `open_till` wedges its till's WHOLE queue — the close included —
    /// and the sync center used to count only the stranded `create_order`s. The
    /// teller then saw "2 sales held up" while a void, a cash movement and the
    /// drawer's own close sat in the same jam, invisible: a till that could not
    /// be closed and nothing on screen saying why.
    #[test]
    fn every_op_held_behind_a_dead_root_is_reported_not_just_sales() {
        let s = Store::open("").unwrap();
        let open = s
            .enqueue(&op_with("t1:open", "open_till", Some("t1"), None))
            .unwrap();
        s.enqueue(&op_with("o1", "create_order", Some("t1"), Some(open)))
            .unwrap();
        s.enqueue(&op_with("v1", "void_order", Some("t1"), Some(open)))
            .unwrap();
        s.enqueue(&op_with("c1", "cash_movement", Some("t1"), None))
            .unwrap();
        s.enqueue(&op_with("t1:close", "close_till", Some("t1"), None))
            .unwrap();
        // A second till is untouched by t1's trouble.
        s.enqueue(&op_with("o2", "create_order", Some("t2"), None))
            .unwrap();

        // Nothing is dead yet: nothing is HELD, only queued.
        assert!(s.blocked_by_dead_root().unwrap().is_empty());

        s.mark_dead(open, "409 till already open elsewhere")
            .unwrap();
        let held = s.blocked_by_dead_root().unwrap();
        let ids: Vec<&str> = held.iter().map(|(id, _)| id.as_str()).collect();
        assert_eq!(
            ids,
            vec!["o1", "v1", "c1", "t1:close"],
            "every later op of the wedged till is held, in FIFO order: {held:?}"
        );
        assert!(
            held.iter().any(|(_, op)| op == "close_till"),
            "the drawer's own close is held — the till cannot finish: {held:?}"
        );
        assert!(
            !ids.contains(&"o2"),
            "another till's work is not held: {held:?}"
        );

        // A dead dependency alone (no dead open) still counts: an order onto a
        // till whose open was acked but whose earlier order was refused.
        let s2 = Store::open("").unwrap();
        let root = s2
            .enqueue(&op_with("root", "create_order", None, None))
            .unwrap();
        s2.enqueue(&op_with("child", "award_loyalty_points", None, Some(root)))
            .unwrap();
        s2.mark_dead(root, "422").unwrap();
        assert_eq!(
            s2.blocked_by_dead_root().unwrap(),
            vec![("child".to_string(), "award_loyalty_points".to_string())]
        );
    }

    // ════════════════════════════════════════════════════════════════════════
    // has_live_till_writes — close-last gating
    // ════════════════════════════════════════════════════════════════════════

    #[test]
    fn has_live_shift_writes_excludes_self_seq() {
        let s = Store::open("").unwrap();
        // Only the close itself is live for the shift.
        let close = s
            .enqueue(&op_with("close", "close_till", Some("sh1"), None))
            .unwrap();
        // Excluding the close's own seq → no OTHER live writes → false.
        assert!(!s.has_live_till_writes("sh1", close).unwrap());
        // Without excluding it... close_till isn't a counted op_type anyway → still false.
        assert!(!s.has_live_till_writes("sh1", -1).unwrap());
    }

    #[test]
    fn has_live_shift_writes_counts_only_relevant_op_types() {
        let s = Store::open("").unwrap();
        // A non-write op for the shift (e.g. open_till) must NOT gate the close.
        s.enqueue(&op_with("open", "open_till", Some("sh1"), None))
            .unwrap();
        assert!(!s.has_live_till_writes("sh1", -1).unwrap());
        // A real write (create_order) DOES gate it.
        s.enqueue(&op_with("o1", "create_order", Some("sh1"), None))
            .unwrap();
        assert!(s.has_live_till_writes("sh1", -1).unwrap());
        // void_order and cash_movement gate too.
        let s2 = Store::open("").unwrap();
        s2.enqueue(&op_with("v", "void_order", Some("sh2"), None))
            .unwrap();
        assert!(s2.has_live_till_writes("sh2", -1).unwrap());
        let s3 = Store::open("").unwrap();
        s3.enqueue(&op_with("c", "cash_movement", Some("sh3"), None))
            .unwrap();
        assert!(s3.has_live_till_writes("sh3", -1).unwrap());
    }

    #[test]
    fn has_live_shift_writes_is_shift_scoped() {
        let s = Store::open("").unwrap();
        // A live order belongs to a DIFFERENT shift; sh1's close is unblocked.
        s.enqueue(&op_with("o-other", "create_order", Some("sh2"), None))
            .unwrap();
        assert!(!s.has_live_till_writes("sh1", -1).unwrap());
        assert!(s.has_live_till_writes("sh2", -1).unwrap());
    }

    // ════════════════════════════════════════════════════════════════════════
    // retry semantics — attempts bump vs no-count
    // ════════════════════════════════════════════════════════════════════════

    #[test]
    fn mark_retry_bumps_attempts_and_sets_gate_and_error() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        s.mark_inflight(a).unwrap();
        s.mark_retry(a, "503 transient", 5000).unwrap();
        let row = &s.due_for_sync(5000, None).unwrap()[0]; // back to pending, gate hit at 5000
        assert_eq!(row.status, "pending");
        assert_eq!(row.attempts, 1);
        assert_eq!(row.next_attempt_at, 5000);
        assert_eq!(row.last_error.as_deref(), Some("503 transient"));
        // A second counted retry bumps again.
        s.mark_retry(a, "503 again", 6000).unwrap();
        assert_eq!(s.due_for_sync(6000, None).unwrap()[0].attempts, 2);
    }

    #[test]
    fn mark_retry_no_count_reschedules_without_bumping_attempts() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        // First, a counted retry to push attempts to 1 and set an error.
        s.mark_retry(a, "real failure", 1000).unwrap();
        assert_eq!(s.due_for_sync(1000, None).unwrap()[0].attempts, 1);
        // A no-count reschedule moves the gate but leaves attempts AND last_error.
        s.mark_inflight(a).unwrap();
        s.mark_retry_no_count(a, 8000).unwrap();
        let row = &s.due_for_sync(8000, None).unwrap()[0];
        assert_eq!(row.status, "pending");
        assert_eq!(row.attempts, 1, "no-count must not bump attempts");
        assert_eq!(row.next_attempt_at, 8000);
        assert_eq!(
            row.last_error.as_deref(),
            Some("real failure"),
            "error preserved"
        );
        // It is gated until 8000.
        assert!(s.due_for_sync(7999, None).unwrap().is_empty());
    }

    // ════════════════════════════════════════════════════════════════════════
    // ack / dead / purge / requeue / discard — extra edges
    // ════════════════════════════════════════════════════════════════════════

    #[test]
    fn mark_acked_with_none_server_id_still_sets_synced_at() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        s.mark_acked(a, None).unwrap();
        assert_eq!(s.status_of_seq(a).unwrap().as_deref(), Some("acked"));
        // synced_at was set (now_ms), so a future-cutoff purge collects it.
        assert_eq!(s.purge_acked_older_than(now_ms() + 60_000).unwrap(), 1);
    }

    #[test]
    fn purge_only_touches_acked_rows() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        s.enqueue(&op("b")).unwrap(); // stays pending
        s.mark_acked(a, Some("srv")).unwrap();
        // Generous cutoff: only the acked 'a' is removed; pending 'b' survives.
        assert_eq!(s.purge_acked_older_than(now_ms() + 60_000).unwrap(), 1);
        assert_eq!(s.pending_count().unwrap(), 1);
        assert_eq!(s.pending().unwrap()[0].id, "b");
    }

    #[test]
    fn requeue_dead_resets_attempts_error_and_gate() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        let b = s.enqueue(&op("b")).unwrap();
        // Drive 'a' to dead with a bumped attempt + future gate + error.
        s.mark_retry(a, "boom", 9_000_000_000_000).unwrap();
        s.mark_dead(a, "exhausted").unwrap();
        s.mark_dead(b, "rejected").unwrap();
        assert_eq!(s.dead_count().unwrap(), 2);
        // Requeue clears status→pending, attempts→0, error→NULL, gate→0.
        assert_eq!(s.requeue_dead().unwrap(), 2);
        assert_eq!(s.dead_count().unwrap(), 0);
        let row = s
            .due_for_sync(0, None)
            .unwrap()
            .into_iter()
            .find(|i| i.id == "a")
            .unwrap();
        assert_eq!(row.attempts, 0);
        assert_eq!(row.next_attempt_at, 0);
        assert_eq!(row.last_error, None);
    }

    #[test]
    fn requeue_dead_on_empty_returns_zero() {
        let s = Store::open("").unwrap();
        assert_eq!(s.requeue_dead().unwrap(), 0);
        s.enqueue(&op("a")).unwrap(); // pending, not dead
        assert_eq!(s.requeue_dead().unwrap(), 0);
    }

    #[test]
    fn discard_dead_only_removes_dead_rows() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        // Pending → cannot discard.
        assert!(!s.discard_dead("a").unwrap());
        s.mark_inflight(a).unwrap();
        assert!(!s.discard_dead("a").unwrap()); // inflight → cannot discard
        s.mark_dead(a, "x").unwrap();
        assert!(s.discard_dead("a").unwrap()); // dead → removed
        assert!(!s.discard_dead("a").unwrap()); // gone → no-op
                                                // Unknown id → no-op.
        assert!(!s.discard_dead("ghost").unwrap());
    }

    #[test]
    fn recover_inflight_only_touches_inflight() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        let b = s.enqueue(&op("b")).unwrap();
        s.mark_inflight(a).unwrap(); // a inflight, b pending
        assert_eq!(s.recover_inflight().unwrap(), 1);
        assert_eq!(s.status_of_seq(a).unwrap().as_deref(), Some("pending"));
        assert_eq!(s.status_of_seq(b).unwrap().as_deref(), Some("pending"));
        // Nothing inflight now → no-op.
        assert_eq!(s.recover_inflight().unwrap(), 0);
    }

    #[test]
    fn wipe_outbox_clears_everything() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        s.enqueue(&op("b")).unwrap();
        s.mark_acked(a, Some("srv")).unwrap(); // mix of acked + pending
        s.wipe_outbox().unwrap();
        assert_eq!(s.pending_count().unwrap(), 0);
        assert_eq!(s.dead_count().unwrap(), 0);
        assert!(s.list_active().unwrap().is_empty());
        // The id is free again (the unique row is gone).
        let re = s.enqueue(&op("a")).unwrap();
        assert_eq!(s.status_of_seq(re).unwrap().as_deref(), Some("pending"));
    }

    #[test]
    fn enqueue_preserves_all_orchestration_fields() {
        let s = Store::open("").unwrap();
        let full = NewOutboxOp {
            id: "f1".into(),
            op_type: "create_order".into(),
            idempotency_key: "idem-f1".into(),
            payload: r#"{"total":1}"#.into(),
            event_at: "2026-06-19T10:00:00Z".into(),
            depends_on_seq: Some(7),
            user_id: Some("alice".into()),
            clock_offset_ms: Some(-250),
            till_id: Some("shift-7".into()),
            device_id: Some("dev-7".into()),
            entity_type: Some("order".into()),
            entity_id: Some("f1".into()),
        };
        s.enqueue(&full).unwrap();
        let row = s
            .pending()
            .unwrap()
            .into_iter()
            .find(|i| i.id == "f1")
            .unwrap();
        assert_eq!(row.op_type, "create_order");
        assert_eq!(row.idempotency_key, "idem-f1");
        assert_eq!(row.payload, r#"{"total":1}"#);
        assert_eq!(row.event_at, "2026-06-19T10:00:00Z");
        assert_eq!(row.depends_on_seq, Some(7));
        assert_eq!(row.user_id.as_deref(), Some("alice"));
        assert_eq!(row.clock_offset_ms, Some(-250));
        assert_eq!(row.till_id.as_deref(), Some("shift-7"));
        assert_eq!(row.attempts, 0);
        assert_eq!(row.next_attempt_at, 0);
        assert_eq!(row.last_error, None);
        assert_eq!(row.server_id, None);
    }

    #[test]
    fn enqueue_idempotent_keeps_original_fields() {
        let s = Store::open("").unwrap();
        let seq1 = s
            .enqueue(&NewOutboxOp {
                user_id: Some("alice".into()),
                ..op("dup")
            })
            .unwrap();
        // Re-enqueue same id with DIFFERENT fields → ignored, original kept.
        let seq2 = s
            .enqueue(&NewOutboxOp {
                user_id: Some("bob".into()),
                ..op("dup")
            })
            .unwrap();
        assert_eq!(seq1, seq2);
        let row = s
            .pending()
            .unwrap()
            .into_iter()
            .find(|i| i.id == "dup")
            .unwrap();
        assert_eq!(
            row.user_id.as_deref(),
            Some("alice"),
            "first enqueue wins (DO NOTHING)"
        );
        assert_eq!(s.pending_count().unwrap(), 1);
    }

    /// The durable outbox must survive a process restart — a queued order rung up
    /// offline cannot evaporate when the app is killed and reopened.
    #[test]
    fn outbox_survives_reopen() {
        let path = std::env::temp_dir().join(format!("madar_outbox_{}.db", std::process::id()));
        let p = path.to_str().unwrap();
        for ext in ["", "-wal", "-shm"] {
            let _ = std::fs::remove_file(format!("{p}{ext}"));
        }
        {
            let s = Store::open(p).unwrap();
            s.enqueue(&op("a")).unwrap();
            s.enqueue(&op("b")).unwrap();
            assert_eq!(s.pending_count().unwrap(), 2);
        } // dropped → connection closed
        let s2 = Store::open(p).unwrap();
        assert_eq!(
            s2.pending_count().unwrap(),
            2,
            "queue must persist across reopen"
        );
        assert_eq!(
            s2.pending()
                .unwrap()
                .iter()
                .map(|i| i.id.clone())
                .collect::<Vec<_>>(),
            vec!["a", "b"],
            "FIFO order must persist too"
        );
        drop(s2);
        for ext in ["", "-wal", "-shm"] {
            let _ = std::fs::remove_file(format!("{p}{ext}"));
        }
    }

    /// `due_for_sync` only surfaces ops past their backoff gate, scoped to the
    /// teller whose token will send them (a 503 backoff must hide an op until its
    /// gate; a different teller's ops must not ride the current holder's drain).
    #[test]
    fn due_for_sync_respects_backoff_and_user() {
        let s = Store::open("").unwrap();
        let mut a = op("a");
        a.user_id = Some("alice".into());
        let mut b = op("b");
        b.user_id = Some("bob".into());
        let sa = s.enqueue(&a).unwrap();
        s.enqueue(&b).unwrap();

        // Both ready now (next_attempt_at defaults to 0); alice-scoped → only a.
        let due_alice: Vec<String> = s
            .due_for_sync(1, Some("alice"))
            .unwrap()
            .iter()
            .map(|i| i.id.clone())
            .collect();
        assert_eq!(due_alice, vec!["a"]);

        // Back a off into the future → not due before its gate, due after.
        s.mark_retry(sa, "503", 10_000).unwrap();
        assert!(
            s.due_for_sync(5_000, Some("alice")).unwrap().is_empty(),
            "backed-off op leaks"
        );
        assert_eq!(s.due_for_sync(20_000, Some("alice")).unwrap().len(), 1);
        // An unscoped drain sees both tellers' due ops.
        assert_eq!(s.due_for_sync(20_000, None).unwrap().len(), 2);
    }

    /// A crash mid-send leaves ops `inflight`; recovery must return them to
    /// `pending` so the next drain re-sends (the server dedups on idempotency_key).
    #[test]
    fn recover_inflight_returns_ops_to_pending() {
        let s = Store::open("").unwrap();
        let a = s.enqueue(&op("a")).unwrap();
        s.mark_inflight(a).unwrap();
        assert_eq!(
            s.pending_count().unwrap(),
            1,
            "inflight still counts as un-synced work"
        );
        assert_eq!(s.recover_inflight().unwrap(), 1);
        assert_eq!(s.pending().unwrap()[0].status, "pending");
    }

    // ── Model-based stateful testing of the durable outbox ──────────────────────
    // The offline sync engine's correctness lives here: as queued work moves
    // pending→inflight→{acked,dead}→pending, nothing may be lost, double-counted,
    // or reordered. We drive RANDOM transition sequences against the real store and
    // an independent reference model, asserting counts, FIFO and conservation after
    // EVERY step — coverage no fixed example sequence can match.
    mod outbox_model {
        use super::*;
        use proptest::prelude::*;
        use std::collections::BTreeMap;

        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        enum St {
            Pending,
            Inflight,
            Dead,
        }

        #[derive(Clone, Debug)]
        enum Cmd {
            Enqueue,
            Inflight(usize),
            Ack(usize),
            Dead(usize),
            Retry(usize),
            RequeueDead,
            DiscardDead(usize),
            RecoverInflight,
        }

        fn arb_cmd() -> impl Strategy<Value = Cmd> {
            prop_oneof![
                3 => Just(Cmd::Enqueue),
                2 => (0usize..100).prop_map(Cmd::Ack),
                1 => (0usize..100).prop_map(Cmd::Inflight),
                1 => (0usize..100).prop_map(Cmd::Dead),
                1 => (0usize..100).prop_map(Cmd::Retry),
                1 => Just(Cmd::RequeueDead),
                1 => (0usize..100).prop_map(Cmd::DiscardDead),
                1 => Just(Cmd::RecoverInflight),
            ]
        }

        // The k-th seq (mod count) whose state is in `want`.
        fn pick(model: &BTreeMap<i64, (String, St)>, k: usize, want: &[St]) -> Option<i64> {
            let v: Vec<i64> = model
                .iter()
                .filter(|(_, (_, st))| want.contains(st))
                .map(|(&seq, _)| seq)
                .collect();
            (!v.is_empty()).then(|| v[k % v.len()])
        }

        proptest! {
            #[test]
            fn outbox_invariants(cmds in prop::collection::vec(arb_cmd(), 0..80)) {
                let s = Store::open("").unwrap();
                let mut model: BTreeMap<i64, (String, St)> = BTreeMap::new();
                let mut n = 0u32;

                for cmd in cmds {
                    match cmd {
                        Cmd::Enqueue => {
                            let id = format!("op{n}");
                            n += 1;
                            let seq = s.enqueue(&op(&id)).unwrap();
                            model.insert(seq, (id, St::Pending));
                        }
                        Cmd::Inflight(k) => {
                            if let Some(seq) = pick(&model, k, &[St::Pending]) {
                                s.mark_inflight(seq).unwrap();
                                model.get_mut(&seq).unwrap().1 = St::Inflight;
                            }
                        }
                        Cmd::Ack(k) => {
                            if let Some(seq) = pick(&model, k, &[St::Pending, St::Inflight]) {
                                s.mark_acked(seq, Some("srv")).unwrap();
                                model.remove(&seq);
                            }
                        }
                        Cmd::Dead(k) => {
                            if let Some(seq) = pick(&model, k, &[St::Pending, St::Inflight]) {
                                s.mark_dead(seq, "err").unwrap();
                                model.get_mut(&seq).unwrap().1 = St::Dead;
                            }
                        }
                        Cmd::Retry(k) => {
                            if let Some(seq) = pick(&model, k, &[St::Pending, St::Inflight]) {
                                s.mark_retry(seq, "err", 0).unwrap();
                                model.get_mut(&seq).unwrap().1 = St::Pending;
                            }
                        }
                        Cmd::RequeueDead => {
                            s.requeue_dead().unwrap();
                            for (_, st) in model.values_mut() {
                                if *st == St::Dead {
                                    *st = St::Pending;
                                }
                            }
                        }
                        Cmd::DiscardDead(k) => {
                            if let Some(seq) = pick(&model, k, &[St::Dead]) {
                                let id = model[&seq].0.clone();
                                prop_assert!(s.discard_dead(&id).unwrap(), "dead op should discard");
                                model.remove(&seq);
                            }
                        }
                        Cmd::RecoverInflight => {
                            s.recover_inflight().unwrap();
                            for (_, st) in model.values_mut() {
                                if *st == St::Inflight {
                                    *st = St::Pending;
                                }
                            }
                        }
                    }

                    // ── invariants after EVERY command ──
                    let exp_pending = model
                        .values()
                        .filter(|(_, st)| *st == St::Pending || *st == St::Inflight)
                        .count();
                    let exp_dead = model.values().filter(|(_, st)| *st == St::Dead).count();
                    prop_assert_eq!(s.pending_count().unwrap() as usize, exp_pending, "pending count");
                    prop_assert_eq!(s.dead_count().unwrap() as usize, exp_dead, "dead count");
                    prop_assert_eq!(s.list_active().unwrap().len(), exp_pending + exp_dead, "active count");

                    // FIFO: pending() seqs strictly ascending.
                    let pseqs: Vec<i64> = s.pending().unwrap().iter().map(|i| i.seq).collect();
                    prop_assert!(pseqs.windows(2).all(|w| w[0] < w[1]), "pending not FIFO");

                    // Conservation: the store's active seq-set equals the model's.
                    let mut store_seqs: Vec<i64> =
                        s.list_active().unwrap().iter().map(|i| i.seq).collect();
                    store_seqs.sort_unstable();
                    let mut model_seqs: Vec<i64> = model.keys().copied().collect();
                    model_seqs.sort_unstable();
                    prop_assert_eq!(store_seqs, model_seqs, "store/model seq-sets diverged");
                }
            }
        }
    }
}
