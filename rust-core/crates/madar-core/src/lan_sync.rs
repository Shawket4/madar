//! LAN catch-up (anti-entropy) — OFFLINE_B_DESIGN "LAN-only operation".
//!
//! Live LAN messages reach the peers that are listening at that moment. A device
//! that restarts, joins late or loses a frame would otherwise never see what it
//! missed until the cloud is back. Catch-up closes that gap with a digest /
//! have-want exchange between any two devices of a branch:
//!
//! * **Events** — every LAN event a device published or accepted is kept in
//!   `lan_log` under its identity (a write's op key `"<op>:<handle>"`, else the
//!   message id). A device's own still-queued ops are logged too (even ones rung
//!   before the relay started). A [`SyncBody::Digest`] carries 32 bucket hashes
//!   of those keys; a peer whose buckets differ answers [`SyncBody::Have`] with its
//!   keys in those buckets; each side then asks for ([`SyncBody::Want`]) and sends
//!   ([`SyncBody::Offer`]) exactly what the other lacks. An offered event is
//!   processed like a live one (board overlay, mirror backup into the outbox, the
//!   listener), once — `lan_log` makes that restart-proof. Transitive: a device
//!   re-offers what it received, so A's op reaches C through B after A is gone.
//! * **Synced rows** — a device's rows are complete through `complete_through`
//!   (its cloud cursor, or a range a peer delivered in full). A digest names it; a
//!   device behind asks [`SyncBody::RowsWant`] for `(since, until]` and receives
//!   [`SyncBody::Rows`] pages (rows by feed seq, plus delete tombstones). Peer rows
//!   are UNCONFIRMED: stored with seq 0 (every cloud write wins) and the seq the
//!   peer claimed; a cloud pull past that seq that did not confirm them removes
//!   them. Never over a row a local op holds.
//!
//! Everything is scoped to the frame's branch (the relay verifies the branch HMAC
//! and branch id before anything here runs) and bounded: the log by age and count,
//! tombstones by age, every frame by size and item count.

use madar_time::ext::*;
use std::collections::{BTreeMap, BTreeSet};

use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest as _, Sha256};

use crate::error::CoreResult;
use crate::store::Store;

/// Gossip buckets in a digest.
pub(crate) const BUCKETS: usize = 32;
/// How long an event stays re-offerable.
pub(crate) const LOG_WINDOW_MS: i64 = 36 * 3600 * 1000;
/// How long past the window a refused-stale marker is kept (see
/// [`STALE_TOPIC`]): an old device that heard the event later than we did keeps
/// it up to the window after ITS arrival.
pub(crate) const PRUNE_SLACK_MS: i64 = 3600 * 1000;

/// An event is no longer offered this long before the window ends (review
/// S1): an old device prunes by when it received an event, and a clock a
/// little ahead lets it go first; offered after that, it would take it as new
/// and hand it back 36 h later.
pub(crate) const OFFER_MARGIN_MS: i64 = 3600 * 1000;

/// The topic of a marker row: an event a peer offered us after the window
/// (an old device that heard it late still holds it). Kept with the event's
/// key and version so the two digests agree and it is neither wanted nor
/// offered again; never processed, never offered (review S1).
pub(crate) const STALE_TOPIC: &str = "__stale";

/// The synced types a peer may not hand over (sweep CORE-U3): who may do what
/// (`teller`, `device`), the branch's own rules (`branch_settings`: tax policy,
/// routing) and the money rules (`payment_method`, `payment_availability`,
/// `discount`, `deal_rule`). Only the cloud changes those. Catalogue, floor,
/// operational and ledger rows still travel: that is what catch-up is for.
///
/// Review S9 (coordinator): the price-bearing menu rows (`menu_item`,
/// `addon_item`) too, so a till takes prices only from the server. The cost:
/// a till that missed a menu update while offline does not get it from a
/// peer. A customer's loyalty balances are dropped from a peer's row
/// ([`PEER_STRIPPED_FIELDS`]).
pub(crate) const PEER_REFUSED_TYPES: &[&str] = &[
    "teller",
    "device",
    "branch_settings",
    "payment_method",
    "payment_availability",
    "discount",
    "deal_rule",
    "menu_item",
    "addon_item",
];

/// Fields of a peer's row only the cloud may say (review S9): a customer's
/// loyalty balances. Dropped from the row before it is stored.
pub(crate) const PEER_STRIPPED_FIELDS: &[(&str, &str)] = &[("customer", "points_balance"), ("customer", "visits_balance")];

/// How far ahead of a just-caught-up cursor a peer row may claim to be before
/// it is taken for forged (sweep CORE-U3).
pub(crate) const FORGED_SEQ_SLACK: i64 = 10_000;

/// The one age rule for every way a LAN event gets in (live frame, catch-up
/// offer, this device's own queue): sent within the log window, by this
/// device's corrected clock, and not absurdly in the future. Anything older is
/// what every device has pruned or will prune; taking it would bring a closed
/// fire back as a ghost (sweep CORE-W2-1, CORE-U1).
pub(crate) fn fresh_enough(sent_at_ms: i64, now_ms: i64) -> bool {
    now_ms.saturating_sub(sent_at_ms) <= LOG_WINDOW_MS && sent_at_ms.saturating_sub(now_ms) <= LOG_WINDOW_MS
}

/// The LAN key of a cloud event a till relays: its content, not the SSE id the
/// till heard it under. That id restarts at 1 with every backend process, so
/// a new event could arrive under the key an old one already holds and be
/// dropped as "seen" (sweep CORE-W2-5). Two tills relaying one SSE frame relay
/// identical bytes, so they still agree on the key.
pub(crate) fn cloud_key(branch: &str, event_type: &str, data: &str) -> String {
    let d = Sha256::digest(format!("{event_type}\0{data}").as_bytes());
    let hex: String = d.iter().take(16).map(|b| format!("{b:02x}")).collect();
    format!("cloud:{branch}:h{hex}")
}

/// A relayed cloud event (a display event, no replay op, keyed `cloud:`).
pub(crate) fn is_cloud_relay(key: &str, replay_op: Option<&str>) -> bool {
    replay_op.is_none() && key.starts_with("cloud:")
}

/// Log an event offered or heard from a peer; `Some(entry)` when it is new
/// here (the caller runs its effects), with its key as this device files it.
/// A relayed cloud event is filed by its content ([`cloud_key`]); an older
/// till's id-based key is kept beside it as an alias, with no effect, so the
/// two devices' digests still agree.
pub(crate) fn accept(conn: &Connection, branch: &str, e: &LogEntry, now_ms: i64) -> CoreResult<Option<LogEntry>> {
    if !is_cloud_relay(&e.key, e.replay_op.as_deref()) {
        return Ok(log_insert(conn, branch, e, now_ms)?.then(|| e.clone()));
    }
    let content = cloud_key(branch, &e.event_type, &e.data);
    if content != e.key {
        log_insert(conn, branch, e, now_ms)?;
    }
    let filed = LogEntry { key: content, ..e.clone() };
    Ok(log_insert(conn, branch, &filed, now_ms)?.then_some(filed))
}
/// Most events kept (newest win).
pub(crate) const LOG_CAP: i64 = 20_000;
/// Tombstones are kept this long.
pub(crate) const TOMBSTONE_WINDOW_MS: i64 = 48 * 3600 * 1000;
/// Keys per HAVE / WANT frame.
pub(crate) const KEYS_PER_FRAME: usize = 1_000;
/// Soft byte budget of an OFFER / ROWS frame (the relay caps a line at 256 KiB).
pub(crate) const FRAME_BUDGET: usize = 160_000;
/// Rows per ROWS page.
pub(crate) const ROWS_PER_PAGE: usize = 200;
/// Largest single event or row accepted from a peer.
pub(crate) const MAX_ITEM_BYTES: usize = 64_000;
/// Largest key accepted from a peer.
pub(crate) const MAX_KEY_BYTES: usize = 200;

/// One logged LAN event.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct LogEntry {
    pub key: String,
    pub topic: String,
    pub event_type: String,
    pub data: String,
    #[serde(default)]
    pub replay_op: Option<String>,
    /// The device that minted it.
    pub origin: String,
    pub sent_at_ms: i64,
}

/// One synced row as a peer holds it (sync type or ledger type).
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct PeerRow {
    #[serde(rename = "type")]
    pub ty: String,
    pub id: String,
    pub seq: i64,
    /// The row's JSON, as a string (verbatim from the feed).
    pub data: String,
}

/// A delete the feed applied.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Tombstone {
    #[serde(rename = "type")]
    pub ty: String,
    pub id: String,
    pub seq: i64,
}

/// The catch-up messages (inside a signed `SYNC` frame).
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum SyncBody {
    Digest {
        complete_through: i64,
        log_count: i64,
        /// `BUCKETS` hex digests.
        buckets: Vec<String>,
    },
    Have {
        buckets: Vec<u8>,
        /// `(key, version)` of every event in those buckets.
        keys: Vec<(String, i64)>,
    },
    Want {
        keys: Vec<String>,
    },
    Offer {
        entries: Vec<LogEntry>,
    },
    RowsWant {
        /// Where the asking device's complete range ended when it asked.
        from: i64,
        since: i64,
        until: i64,
    },
    Rows {
        from: i64,
        since: i64,
        until: i64,
        rows: Vec<PeerRow>,
        tombstones: Vec<Tombstone>,
        next_since: i64,
        done: bool,
    },
}

// ── identities ──────────────────────────────────────────────────────────────

/// The identity of a replay envelope: `"<op>:<handle>"`, the SAME key the mirror
/// backup uses (`mirror_replay_op`), so a live copy and a catch-up copy collapse.
pub(crate) fn op_key(envelope: &Value) -> Option<String> {
    let op = envelope.get("op").and_then(Value::as_str)?;
    if op == "bump_kitchen_item" || op == "unbump_kitchen_item" {
        // A bump TOGGLES one line: one identity per line (the mirror's `kline:`
        // key), and the latest tap replaces an older one (see [`log_insert`]).
        let line = envelope.get("item_id").and_then(Value::as_str)?;
        return Some(format!("{LINE_KEY}{line}"));
    }
    // A staff drink's identity is its client-minted row id: the same drink
    // heard twice (live now, catch-up later) is one event, and one count.
    if op == "record_staff_drink" {
        let id = envelope.get("request").and_then(|r| r.get("id")).and_then(Value::as_str)?;
        return Some(format!("{op}:{id}"));
    }
    let handle = envelope
        .get("request")
        .and_then(|r| r.get("idempotency_key").or_else(|| r.get("client_ref")))
        .and_then(Value::as_str)
        .or_else(|| envelope.get("item_id").and_then(Value::as_str))
        .or_else(|| envelope.get("order_id").and_then(Value::as_str))
        .or_else(|| envelope.get("ticket_id").and_then(Value::as_str))
        .unwrap_or(op);
    Some(format!("{op}:{handle}"))
}

/// The identity of a LAN message: its replay op's key, else its message id.
pub(crate) fn event_key(msg_id: &str, replay_op: Option<&str>) -> String {
    replay_op
        .and_then(|r| serde_json::from_str::<Value>(r).ok())
        .and_then(|v| op_key(&v))
        .unwrap_or_else(|| msg_id.to_string())
}

fn key_hash(key: &str) -> i64 {
    let d = Sha256::digest(key.as_bytes());
    let mut b = [0u8; 8];
    b.copy_from_slice(&d[..8]);
    (u64::from_be_bytes(b) >> 1) as i64
}

fn bucket_of(hash: i64) -> usize {
    (hash as u64 % BUCKETS as u64) as usize
}

/// An event's version: a line toggle's tap time, else 0 (immutable).
fn version_of(key: &str, sent_at_ms: i64) -> i64 {
    if key.starts_with(LINE_KEY) { sent_at_ms } else { 0 }
}

/// The version to stamp on a line toggle this device is about to publish:
/// never below one more than the highest version we already hold for that line.
///
/// Bump/unbump is last-writer-wins, and the writer's stamp used to be nothing
/// but a clock reading. `lan_publish` already corrects it by the server skew,
/// but a device that has never synced — or whose clock jumps BACKWARD between
/// two taps — could still stamp a later tap below an earlier one, and the
/// kitchen line would silently revert to the older state. Taking the max with
/// what we have seen makes a device's own taps monotonic whatever its clock
/// does, while staying directly comparable with the plain timestamps older
/// peers send.
pub(crate) fn next_line_version(conn: &Connection, key: &str, proposed: i64) -> i64 {
    if !key.starts_with(LINE_KEY) {
        return proposed;
    }
    let held: Option<i64> = conn
        .query_row("SELECT ver FROM lan_log WHERE key=?1", [key], |r| r.get(0))
        .optional()
        .unwrap_or(None);
    match held {
        Some(v) if v >= proposed => v + 1,
        _ => proposed,
    }
}

/// What an event contributes to its bucket's digest (key AND version).
fn digest_term(key_hash: i64, ver: i64) -> u64 {
    if ver == 0 {
        return key_hash as u64;
    }
    let d = Sha256::digest(format!("{key_hash}:{ver}").as_bytes());
    let mut b = [0u8; 8];
    b.copy_from_slice(&d[..8]);
    u64::from_be_bytes(b)
}

// ── the event log ───────────────────────────────────────────────────────────

/// A line-toggle identity (bump / unbump): the latest tap wins.
pub(crate) const LINE_KEY: &str = "kline:";

/// Record an event; `true` when it was not known (process it). A line toggle
/// replaces an OLDER tap of the same line (and is processed); an equal or older
/// one is not.
pub(crate) fn log_insert(conn: &Connection, branch: &str, e: &LogEntry, now_ms: i64) -> CoreResult<bool> {
    let conflict = if e.key.starts_with(LINE_KEY) {
        "ON CONFLICT(key) DO UPDATE SET topic=excluded.topic, event_type=excluded.event_type, data=excluded.data,
           replay_op=excluded.replay_op, origin=excluded.origin, sent_at_ms=excluded.sent_at_ms,
           received_at_ms=excluded.received_at_ms, ver=excluded.ver
         WHERE excluded.sent_at_ms > lan_log.sent_at_ms
            OR (excluded.sent_at_ms = lan_log.sent_at_ms AND excluded.origin > lan_log.origin)"
    } else {
        "ON CONFLICT(key) DO NOTHING"
    };
    let n = conn.execute(
        &format!(
            "INSERT INTO lan_log(key, branch_id, topic, event_type, data, replay_op, origin, sent_at_ms, received_at_ms, hash, ver)
             VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11) {conflict}"
        ),
        params![e.key, branch, e.topic, e.event_type, e.data, e.replay_op, e.origin, e.sent_at_ms, now_ms, key_hash(&e.key), version_of(&e.key, e.sent_at_ms)],
    )?;
    Ok(n > 0)
}

pub(crate) fn log_has(conn: &Connection, key: &str) -> CoreResult<bool> {
    Ok(conn.query_row("SELECT 1 FROM lan_log WHERE key=?1", [key], |_| Ok(())).optional()?.is_some())
}

/// Age and count bounds.
pub(crate) fn prune(conn: &Connection, now_ms: i64) -> CoreResult<u32> {
    // By when the event was SENT, the same on every device, and within the
    // window an old device keeps it (review S1). By when it was received, a
    // copy that arrived later on a peer outlived ours there and came back to
    // us at the next digest, every ~36 h (sweep CORE-W2-1). A refused-stale
    // marker is kept a window after it was refused, as an old device keeps
    // its copy a window after it heard it.
    let mut n = conn.execute(
        "DELETE FROM lan_log WHERE (topic <> ?2 AND sent_at_ms < ?1) OR (topic = ?2 AND received_at_ms < ?3)",
        params![now_ms - LOG_WINDOW_MS, STALE_TOPIC, now_ms - LOG_WINDOW_MS - PRUNE_SLACK_MS],
    )? as u32;
    n += conn.execute(
        "DELETE FROM lan_log WHERE key NOT IN (SELECT key FROM lan_log ORDER BY received_at_ms DESC LIMIT ?1)",
        [LOG_CAP],
    )? as u32;
    n += conn.execute("DELETE FROM sync_tombstones WHERE recorded_at < ?1", [now_ms - TOMBSTONE_WINDOW_MS])? as u32;
    Ok(n)
}

/// This device's view for a digest.
pub(crate) fn digest(conn: &Connection, branch: &str) -> CoreResult<SyncBody> {
    let mut buckets = vec![0u64; BUCKETS];
    let mut count = 0i64;
    let mut st = conn.prepare_cached("SELECT hash, ver FROM lan_log WHERE branch_id=?1")?;
    for row in st.query_map([branch], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?)))? {
        let (h, ver) = row?;
        buckets[bucket_of(h)] ^= digest_term(h, ver);
        count += 1;
    }
    Ok(SyncBody::Digest {
        complete_through: complete_through(conn, branch)?,
        log_count: count,
        buckets: buckets.iter().map(|b| format!("{b:016x}")).collect(),
    })
}

fn my_buckets(conn: &Connection, branch: &str) -> CoreResult<Vec<String>> {
    match digest(conn, branch)? {
        SyncBody::Digest { buckets, .. } => Ok(buckets),
        _ => unreachable!(),
    }
}

fn keys_in_buckets(conn: &Connection, branch: &str, buckets: &BTreeSet<usize>) -> CoreResult<Vec<(String, i64)>> {
    let mut st = conn.prepare_cached("SELECT key, hash, ver FROM lan_log WHERE branch_id=?1 ORDER BY key")?;
    let rows = st.query_map([branch], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?, r.get::<_, i64>(2)?)))?;
    let mut out = Vec::new();
    for row in rows {
        let (k, h, v) = row?;
        if buckets.contains(&bucket_of(h)) {
            out.push((k, v));
        }
    }
    Ok(out)
}

/// What we hand a peer: never a refused-stale marker, and never an event so
/// near the window's end that an old peer may already have let it go
/// (review S1).
fn entries_for(conn: &Connection, branch: &str, keys: &[String], now_ms: i64) -> CoreResult<Vec<LogEntry>> {
    let mut out = Vec::new();
    let mut st = conn.prepare_cached(
        "SELECT key, topic, event_type, data, replay_op, origin, sent_at_ms FROM lan_log
          WHERE branch_id=?1 AND key=?2 AND topic <> ?3 AND sent_at_ms >= ?4",
    )?;
    let oldest = now_ms - LOG_WINDOW_MS + OFFER_MARGIN_MS;
    for k in keys {
        if let Some(e) = st
            .query_row(params![branch, k, STALE_TOPIC, oldest], |r| {
                Ok(LogEntry {
                    key: r.get(0)?,
                    topic: r.get(1)?,
                    event_type: r.get(2)?,
                    data: r.get(3)?,
                    replay_op: r.get(4)?,
                    origin: r.get(5)?,
                    sent_at_ms: r.get(6)?,
                })
            })
            .optional()?
        {
            out.push(e);
        }
    }
    Ok(out)
}

/// Split offered entries into frames within the byte budget.
fn offer_frames(entries: Vec<LogEntry>) -> Vec<SyncBody> {
    let mut frames = Vec::new();
    let mut cur: Vec<LogEntry> = Vec::new();
    let mut bytes = 0usize;
    for e in entries {
        let size = e.data.len() + e.replay_op.as_ref().map(String::len).unwrap_or(0) + e.key.len() + 128;
        if size > MAX_ITEM_BYTES {
            continue;
        }
        if bytes + size > FRAME_BUDGET && !cur.is_empty() {
            frames.push(SyncBody::Offer { entries: std::mem::take(&mut cur) });
            bytes = 0;
        }
        bytes += size;
        cur.push(e);
    }
    if !cur.is_empty() {
        frames.push(SyncBody::Offer { entries: cur });
    }
    frames
}

// ── rows ────────────────────────────────────────────────────────────────────

/// Rows are complete through here: the cloud cursor, or a range a peer delivered.
pub(crate) fn complete_through(conn: &Connection, branch: &str) -> CoreResult<i64> {
    let cursor = crate::ledger::cursor_of(conn, branch)?;
    let peer: i64 = conn
        .query_row("SELECT v FROM kv WHERE k=?1", [format!("{K_COMPLETE}{branch}")], |r| r.get::<_, String>(0))
        .optional()?
        .and_then(|v| v.parse().ok())
        .unwrap_or(0);
    Ok(cursor.max(peer))
}

pub(crate) const K_COMPLETE: &str = "lan:complete_through:";

/// Rows (and tombstones) with an effective seq in `(since, until]`, one page.
pub(crate) fn rows_page(conn: &Connection, branch: &str, since: i64, until: i64) -> CoreResult<(Vec<PeerRow>, Vec<Tombstone>, i64, bool)> {
    let limit = ROWS_PER_PAGE as i64 + 1;
    // (seq, kind, type, id, data) — 0 row, 1 tombstone
    let mut items: Vec<(i64, u8, String, String, String)> = Vec::new();
    {
        let mut st = conn.prepare_cached(
            "SELECT CASE WHEN seq > 0 THEN seq ELSE peer_seq END AS e, type, id, data FROM sync_rows
              WHERE branch_id=?1 AND CASE WHEN seq > 0 THEN seq ELSE peer_seq END > ?2
                AND CASE WHEN seq > 0 THEN seq ELSE peer_seq END <= ?3
              ORDER BY e LIMIT ?4",
        )?;
        for r in st.query_map(params![branch, since, until, limit], |r| Ok((r.get(0)?, 0u8, r.get(1)?, r.get(2)?, r.get(3)?)))? {
            items.push(r?);
        }
    }
    for (table, kcol, ty, branch_filter) in [
        ("ledger_tills", "id", "till", "branch_id=?1"),
        ("ledger_orders", "okey", "order", "branch_id=?1"),
        ("ledger_cash", "ckey", "cash_movement", "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)"),
        ("ledger_refunds", "rkey", "refund", "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)"),
    ] {
        // The server's version of the row: `srv_raw` while a local op holds it.
        let sql = format!(
            "SELECT CASE WHEN srv_seq > 0 THEN srv_seq ELSE peer_seq END AS e, {kcol}, COALESCE(srv_raw, raw) FROM {table}
              WHERE {branch_filter} AND (origin <> 'local' OR srv_seq > 0)
                AND CASE WHEN srv_seq > 0 THEN srv_seq ELSE peer_seq END > ?2
                AND CASE WHEN srv_seq > 0 THEN srv_seq ELSE peer_seq END <= ?3
              ORDER BY e LIMIT ?4"
        );
        let mut st = conn.prepare_cached(&sql)?;
        for r in st.query_map(params![branch, since, until, limit], |r| {
            Ok((r.get::<_, i64>(0)?, 0u8, ty.to_string(), r.get::<_, String>(1)?, r.get::<_, String>(2)?))
        })? {
            items.push(r?);
        }
    }
    {
        let mut st = conn.prepare_cached(
            "SELECT seq, type, id FROM sync_tombstones WHERE branch_id=?1 AND seq > ?2 AND seq <= ?3 ORDER BY seq LIMIT ?4",
        )?;
        for r in st.query_map(params![branch, since, until, limit], |r| Ok((r.get(0)?, 1u8, r.get(1)?, r.get(2)?, String::new())))? {
            items.push(r?);
        }
    }
    items.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.cmp(&b.1)));
    let done = items.len() <= ROWS_PER_PAGE;
    items.truncate(ROWS_PER_PAGE);
    let next_since = if done { until } else { items.last().map(|i| i.0).unwrap_or(until) };
    let mut rows = Vec::new();
    let mut tombs = Vec::new();
    for (seq, kind, ty, id, data) in items {
        if kind == 0 {
            // A ledger row's feed id is its server id, carried in the JSON.
            let id = if crate::ledger::is_ledger_type(&ty) {
                serde_json::from_str::<Value>(&data).ok().and_then(|v| v.get("id").and_then(Value::as_str).map(str::to_string)).unwrap_or(id)
            } else {
                id
            };
            rows.push(PeerRow { ty, id, seq, data });
        } else {
            tombs.push(Tombstone { ty, id, seq });
        }
    }
    // Keep a page inside the frame budget (rows are sorted; drop the tail and
    // say where to continue).
    let mut bytes = 0usize;
    let mut cut = rows.len();
    for (i, r) in rows.iter().enumerate() {
        bytes += r.data.len() + 96;
        if bytes > FRAME_BUDGET {
            cut = i;
            break;
        }
    }
    if cut < rows.len() {
        let resume = rows[cut].seq - 1;
        rows.truncate(cut);
        tombs.retain(|t| t.seq <= resume);
        return Ok((rows, tombs, resume.max(since), false));
    }
    Ok((rows, tombs, next_since, done))
}

/// Why a peer row was refused (tests read it).
#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub(crate) enum Refused {
    UnknownType,
    Malformed,
    ForeignBranch,
    Protected,
    NotNewer,
    /// A type only the cloud may hand over ([`PEER_REFUSED_TYPES`]).
    CloudOnly,
    /// A row the server confirmed here: never replaced by a peer's.
    CloudHeld,
}

/// The person a mirrored money row is attributed to, and the grant that act
/// needs: a sale (`orders:create`) or a void (`orders:delete`), a refund, a cash
/// movement, a till opened.
pub(crate) fn author_and_cell(ty: &str, v: &Value) -> Option<(String, &'static str)> {
    let s = |k: &str| v.get(k).and_then(Value::as_str).filter(|x| !x.is_empty()).map(str::to_string);
    match ty {
        crate::ledger::T_ORDER if v.get("status").and_then(Value::as_str) == Some("voided") => {
            s("voided_by").or_else(|| s("teller_id")).map(|a| (a, "orders:delete"))
        }
        crate::ledger::T_ORDER => s("teller_id").map(|a| (a, "orders:create")),
        crate::ledger::T_REFUND => s("issued_by").map(|a| (a, "refunds:create")),
        crate::ledger::T_CASH => s("moved_by").map(|a| (a, "tills:update")),
        crate::ledger::T_TILL => s("teller_id").map(|a| (a, "tills:create")),
        _ => None,
    }
}

/// Phase 0 LAN author check: a peer's money row is authored by someone who,
/// by THIS device's synced grants, holds the act. When they do not (or are not
/// known here), the row is still kept — the money moved on the other till —
/// and recorded in `lan_authz_flags` for review, never dropped.
fn flag_unauthorized_author(conn: &Connection, branch: &str, ty: &str, id: &str, v: &Value) -> CoreResult<()> {
    let Some((author, cell)) = author_and_cell(ty, v) else { return Ok(()) };
    let teller: Option<String> = conn
        .query_row(
            "SELECT data FROM sync_rows WHERE branch_id=?1 AND type='teller' AND id=?2",
            params![branch, author],
            |r| r.get(0),
        )
        .optional()?;
    let any_tellers = conn
        .query_row("SELECT 1 FROM sync_rows WHERE branch_id=?1 AND type='teller' LIMIT 1", [branch], |_| Ok(()))
        .optional()?
        .is_some();
    let reason = match teller.and_then(|d| serde_json::from_str::<Value>(&d).ok()) {
        // No staff rows here at all (an older server, a fresh store): no basis.
        None if !any_tellers => None,
        None => Some("unknown_author"),
        Some(t) => match t.get("permissions").and_then(Value::as_array) {
            // An older server sends no grants: nothing to check against.
            None => None,
            Some(granted) if granted.iter().any(|p| p.as_str() == Some(cell)) => None,
            Some(_) => Some("not_granted"),
        },
    };
    if let Some(reason) = reason {
        conn.execute(
            "INSERT OR REPLACE INTO lan_authz_flags (branch_id, type, id, author, cell, reason, recorded_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, strftime('%s','now'))",
            params![branch, ty, id, author, cell, reason],
        )?;
    }
    Ok(())
}

/// Apply one peer row. `Ok(Err(reason))` when refused.
pub(crate) fn apply_peer_row(conn: &Connection, branch: &str, row: &PeerRow) -> CoreResult<Result<(), Refused>> {
    if !crate::sync_pull::SYNCED_TYPES.contains(&row.ty.as_str()) {
        return Ok(Err(Refused::UnknownType));
    }
    if PEER_REFUSED_TYPES.contains(&row.ty.as_str()) {
        return Ok(Err(Refused::CloudOnly));
    }
    if row.seq <= 0 || row.id.is_empty() || row.id.len() > MAX_KEY_BYTES || row.data.len() > MAX_ITEM_BYTES {
        return Ok(Err(Refused::Malformed));
    }
    let Ok(v) = serde_json::from_str::<Value>(&row.data) else { return Ok(Err(Refused::Malformed)) };
    if !v.is_object() || v.get("id").and_then(Value::as_str) != Some(row.id.as_str()) {
        return Ok(Err(Refused::Malformed));
    }
    // A row that names a branch must name this one (an org's other branch, or
    // another org entirely, never lands here).
    if let Some(b) = v.get("branch_id").and_then(Value::as_str) {
        if b != branch {
            return Ok(Err(Refused::ForeignBranch));
        }
    }
    if crate::ledger::is_ledger_type(&row.ty) {
        if let Some(till) = v.get("till_id").and_then(Value::as_str) {
            let till_branch: Option<String> =
                conn.query_row("SELECT branch_id FROM ledger_tills WHERE id=?1", [till], |r| r.get(0)).optional()?;
            if till_branch.is_some_and(|b| b != branch) {
                return Ok(Err(Refused::ForeignBranch));
            }
        }
        let Some(key) = crate::ledger::key_of(&row.ty, &v) else { return Ok(Err(Refused::Malformed)) };
        let key = crate::ledger::resolve_key(conn, &row.ty, &v, &key)?;
        if crate::ledger::is_protected(conn, &row.ty, &key)? {
            return Ok(Err(Refused::Protected));
        }
        if let Some(m) = crate::ledger::stored_meta(conn, &row.ty, &key)? {
            if m.origin == "local" && m.srv_seq == 0 {
                return Ok(Err(Refused::Protected));
            }
            // The server's version stays (review S10).
            if m.srv_seq > 0 {
                return Ok(Err(Refused::CloudHeld));
            }
            let effective = if m.srv_seq > 0 { m.srv_seq } else { m.peer_seq.unwrap_or(0) };
            if row.seq <= effective {
                return Ok(Err(Refused::NotNewer));
            }
        }
        crate::ledger::write_row(conn, &row.ty, &key, &v, crate::ledger::Origin::Peer(row.seq), None)?;
        flag_unauthorized_author(conn, branch, &row.ty, &row.id, &v)?;
        return Ok(Ok(()));
    }
    let protected = conn
        .query_row(
            "SELECT 1 FROM outbox WHERE entity_type=?1 AND entity_id=?2 AND status IN ('pending','inflight','dead') LIMIT 1",
            params![row.ty, row.id],
            |_| Ok(()),
        )
        .optional()?
        .is_some();
    if protected {
        return Ok(Err(Refused::Protected));
    }
    // A row the server confirmed here is never replaced by a peer's (review
    // S10): a forged seq beat it, and the purge then deleted it outright.
    let cloud_held: bool = conn
        .query_row(
            "SELECT seq > 0 FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3",
            params![branch, row.ty, row.id],
            |r| r.get(0),
        )
        .optional()?
        .unwrap_or(false);
    if cloud_held {
        return Ok(Err(Refused::CloudHeld));
    }
    let mut data = row.data.clone();
    if PEER_STRIPPED_FIELDS.iter().any(|(ty, _)| *ty == row.ty) {
        let mut stripped = v.clone();
        if let Some(o) = stripped.as_object_mut() {
            for (_, f) in PEER_STRIPPED_FIELDS.iter().filter(|(ty, _)| *ty == row.ty) {
                o.remove(*f);
            }
        }
        data = stripped.to_string();
    }
    let local: Option<(i64, Option<i64>)> = conn
        .query_row(
            "SELECT seq, peer_seq FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3",
            params![branch, row.ty, row.id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    if let Some((seq, peer_seq)) = local {
        let effective = if seq > 0 { seq } else { peer_seq.unwrap_or(0) };
        if row.seq <= effective {
            return Ok(Err(Refused::NotNewer));
        }
    }
    let tomb: Option<i64> = conn
        .query_row("SELECT seq FROM sync_tombstones WHERE branch_id=?1 AND type=?2 AND id=?3", params![branch, row.ty, row.id], |r| r.get(0))
        .optional()?;
    if tomb.is_some_and(|t| t >= row.seq) {
        return Ok(Err(Refused::NotNewer));
    }
    conn.execute(
        "INSERT INTO sync_rows(type, id, branch_id, seq, data, peer_seq) VALUES(?1,?2,?3,0,?4,?5)
         ON CONFLICT(branch_id,type,id) DO UPDATE SET seq=0, data=excluded.data, peer_seq=excluded.peer_seq",
        params![row.ty, row.id, branch, data, row.seq],
    )?;
    Ok(Ok(()))
}

/// Apply one peer tombstone (never over a newer or held row).
pub(crate) fn apply_peer_tombstone(conn: &Connection, branch: &str, t: &Tombstone) -> CoreResult<bool> {
    if !crate::sync_pull::SYNCED_TYPES.contains(&t.ty.as_str()) || t.seq <= 0 || t.id.len() > MAX_KEY_BYTES {
        return Ok(false);
    }
    // The forged DELETE of a row only the cloud hands over (review S8).
    if PEER_REFUSED_TYPES.contains(&t.ty.as_str()) {
        return Ok(false);
    }
    let held = conn
        .query_row(
            "SELECT 1 FROM outbox WHERE entity_type=?1 AND entity_id=?2 AND status IN ('pending','inflight','dead') LIMIT 1",
            params![t.ty, t.id],
            |_| Ok(()),
        )
        .optional()?
        .is_some();
    if held {
        return Ok(false);
    }
    let mut changed = false;
    if crate::ledger::is_ledger_type(&t.ty) {
        let (table, kcol) = crate::ledger::table_of(&t.ty).unwrap();
        let key: Option<(String, i64, Option<i64>, String)> = conn
            .query_row(
                &format!("SELECT {kcol}, srv_seq, peer_seq, origin FROM {table} WHERE server_id=?1 OR {kcol}=?1 LIMIT 1"),
                [&t.id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
            )
            .optional()?;
        if let Some((key, srv, peer, origin)) = key {
            let effective = if srv > 0 { srv } else { peer.unwrap_or(0) };
            if origin != "local" && effective < t.seq && !crate::ledger::is_protected(conn, &t.ty, &key)? {
                changed = crate::ledger::delete_row(conn, &t.ty, &key)? > 0;
            }
        }
    } else {
        let local: Option<(i64, Option<i64>)> = conn
            .query_row(
                "SELECT seq, peer_seq FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3",
                params![branch, t.ty, t.id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        if let Some((seq, peer)) = local {
            let effective = if seq > 0 { seq } else { peer.unwrap_or(0) };
            if effective < t.seq {
                changed = conn.execute("DELETE FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3", params![branch, t.ty, t.id])? > 0;
            }
        }
    }
    conn.execute(
        "INSERT INTO sync_tombstones(branch_id, type, id, seq, peer, recorded_at) VALUES(?1,?2,?3,?4,1,?5)
         ON CONFLICT(branch_id,type,id) DO UPDATE SET seq=MAX(seq, excluded.seq)",
        params![branch, t.ty, t.id, t.seq, crate::ledger::now_ms()],
    )?;
    Ok(changed)
}

/// A delete the CLOUD feed applied (kept for peers).
pub(crate) fn record_tombstone(conn: &Connection, branch: &str, ty: &str, id: &str, seq: i64) -> CoreResult<()> {
    conn.execute(
        "INSERT INTO sync_tombstones(branch_id, type, id, seq, peer, recorded_at) VALUES(?1,?2,?3,?4,0,?5)
         ON CONFLICT(branch_id,type,id) DO UPDATE SET seq=MAX(seq, excluded.seq), peer=0, recorded_at=excluded.recorded_at",
        params![branch, ty, id, seq, crate::ledger::now_ms()],
    )?;
    Ok(())
}

/// After a cloud pull that brought the device through `cursor`: every peer row
/// the cloud should have confirmed by now and did not is not the server's —
/// remove it (cloud wins). Rows a local op holds stay.
///
/// Called after a pull that caught up with the feed, so `cursor` is the feed's
/// head: a peer row that claims to be more than [`FORGED_SEQ_SLACK`] past it
/// cannot be real (the peer chose its seq), and is removed too (sweep CORE-U3).
pub(crate) fn purge_unconfirmed(conn: &Connection, branch: &str, cursor: i64) -> CoreResult<u32> {
    let forged = cursor.saturating_add(FORGED_SEQ_SLACK);
    let mut n = conn.execute(
        "DELETE FROM sync_rows WHERE branch_id=?1 AND seq=0 AND peer_seq IS NOT NULL AND (peer_seq <= ?2 OR peer_seq > ?3)
           AND NOT EXISTS (SELECT 1 FROM outbox x WHERE x.entity_type=sync_rows.type AND x.entity_id=sync_rows.id
                             AND x.status IN ('pending','inflight','dead'))",
        params![branch, cursor, forged],
    )? as u32;
    for (table, kcol, ty, branch_filter) in [
        ("ledger_orders", "okey", "order", "branch_id=?1"),
        ("ledger_cash", "ckey", "cash_movement", "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)"),
        ("ledger_refunds", "rkey", "refund", "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)"),
        ("ledger_tills", "id", "till", "branch_id=?1"),
    ] {
        n += conn.execute(
            &format!(
                "DELETE FROM {table} WHERE {branch_filter} AND origin='peer' AND srv_seq=0 AND (peer_seq <= ?2 OR peer_seq > ?3)
                   AND NOT EXISTS (SELECT 1 FROM outbox x WHERE x.entity_type='{ty}' AND x.entity_id={table}.{kcol}
                                     AND x.status IN ('pending','inflight','dead'))"
            ),
            params![branch, cursor, forged],
        )? as u32;
    }
    Ok(n)
}

// ── the exchange ────────────────────────────────────────────────────────────

/// What handling one catch-up message produced.
#[derive(Default, Debug)]
pub(crate) struct Outcome {
    /// Frames to send back to the sender.
    pub replies: Vec<SyncBody>,
    /// Events newly accepted (the caller processes them like live messages).
    pub accepted: Vec<LogEntry>,
    /// Rows / tombstones applied.
    pub rows_applied: u32,
    /// Items refused (malformed, foreign, held, not newer).
    pub refused: u32,
}

/// Handle one catch-up message from a peer, in one transaction. Accepted events
/// are logged here; the caller runs their side effects (overlay, mirror backup,
/// listener) — exactly once, because only newly logged events are returned.
pub(crate) fn handle(store: &Store, branch: &str, body: &SyncBody, now_ms: i64) -> CoreResult<Outcome> {
    store.with_tx_touch(|tx, touched| {
        let mut out = Outcome::default();
        match body {
            SyncBody::Digest { complete_through: theirs, buckets, .. } => {
                let mine = my_buckets(tx, branch)?;
                let differ: BTreeSet<usize> = (0..BUCKETS)
                    .filter(|i| buckets.get(*i).map(String::as_str) != mine.get(*i).map(String::as_str))
                    .collect();
                if !differ.is_empty() {
                    let keys = keys_in_buckets(tx, branch, &differ)?;
                    let ids: Vec<u8> = differ.iter().map(|b| *b as u8).collect();
                    if keys.is_empty() {
                        out.replies.push(SyncBody::Have { buckets: ids.clone(), keys: Vec::new() });
                    }
                    for chunk in keys.chunks(KEYS_PER_FRAME) {
                        out.replies.push(SyncBody::Have { buckets: ids.clone(), keys: chunk.to_vec() });
                    }
                }
                let ours = complete_through(tx, branch)?;
                if *theirs > ours {
                    out.replies.push(SyncBody::RowsWant { from: ours, since: ours, until: *theirs });
                }
            }
            SyncBody::Have { buckets, keys } => {
                let scope: BTreeSet<usize> = buckets.iter().map(|b| *b as usize % BUCKETS).collect();
                let theirs: BTreeMap<&str, i64> = keys.iter().map(|(k, v)| (k.as_str(), *v)).collect();
                let mine = keys_in_buckets(tx, branch, &scope)?;
                let mine_map: BTreeMap<&str, i64> = mine.iter().map(|(k, v)| (k.as_str(), *v)).collect();
                // What they have and we lack (or hold an older tap of).
                let want: Vec<String> = keys
                    .iter()
                    .filter(|(k, v)| k.len() <= MAX_KEY_BYTES && mine_map.get(k.as_str()).is_none_or(|mv| mv < v))
                    .map(|(k, _)| k.clone())
                    .collect();
                for chunk in want.chunks(KEYS_PER_FRAME) {
                    out.replies.push(SyncBody::Want { keys: chunk.to_vec() });
                }
                // What we have in those buckets and they lack (or hold older).
                // A HAVE split over frames can make us offer something they list
                // in a later frame; the receiver dedups it.
                let give: Vec<String> = mine
                    .iter()
                    .filter(|(k, v)| theirs.get(k.as_str()).is_none_or(|tv| tv < v))
                    .map(|(k, _)| k.clone())
                    .collect();
                out.replies.extend(offer_frames(entries_for(tx, branch, &give, now_ms)?));
            }
            SyncBody::Want { keys } => {
                let keys: Vec<String> = keys.iter().take(KEYS_PER_FRAME).cloned().collect();
                out.replies.extend(offer_frames(entries_for(tx, branch, &keys, now_ms)?));
            }
            SyncBody::Offer { entries } => {
                for e in entries {
                    if !valid_entry(e) {
                        out.refused += 1;
                        continue;
                    }
                    if !fresh_enough(e.sent_at_ms, now_ms) {
                        // An old device that heard it late still offers it:
                        // remember that we refused it, so we do not ask again
                        // and our digests agree (review S1).
                        let marker = LogEntry {
                            topic: STALE_TOPIC.into(),
                            data: String::new(),
                            replay_op: None,
                            ..e.clone()
                        };
                        log_insert(tx, branch, &marker, now_ms)?;
                        out.refused += 1;
                        continue;
                    }
                    if let Some(filed) = accept(tx, branch, e, now_ms)? {
                        out.accepted.push(filed);
                    }
                }
            }
            SyncBody::RowsWant { from, since, until } => {
                let ours = complete_through(tx, branch)?;
                // Only what we hold completely, never past it.
                let until = (*until).min(ours);
                if until > *since {
                    let (rows, tombstones, next_since, done) = rows_page(tx, branch, *since, until)?;
                    out.replies.push(SyncBody::Rows { from: *from, since: *since, until, rows, tombstones, next_since, done });
                }
            }
            SyncBody::Rows { from, since, until, rows, tombstones, next_since, done } => {
                let mut seen_tables = BTreeSet::new();
                // Tills first, so a movement or refund can find its till's branch.
                let mut ordered: Vec<&PeerRow> = rows.iter().collect();
                ordered.sort_by_key(|r| if r.ty == "till" { 0 } else { 1 });
                for r in ordered {
                    if r.seq <= *since || r.seq > *until {
                        out.refused += 1;
                        continue;
                    }
                    match apply_peer_row(tx, branch, r)? {
                        Ok(()) => {
                            out.rows_applied += 1;
                            seen_tables.insert(crate::changes::table_for_sync_type(&r.ty));
                        }
                        Err(_) => out.refused += 1,
                    }
                }
                for t in tombstones {
                    if t.seq <= *since || t.seq > *until {
                        out.refused += 1;
                        continue;
                    }
                    if apply_peer_tombstone(tx, branch, t)? {
                        out.rows_applied += 1;
                        seen_tables.insert(crate::changes::table_for_sync_type(&t.ty));
                    }
                }
                touched.extend(seen_tables);
                if *done {
                    // A range delivered in full, starting inside what we already
                    // held completely, extends it.
                    let ours = complete_through(tx, branch)?;
                    if *from <= ours && *until > ours {
                        tx.execute(
                            "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                             ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                            params![format!("{K_COMPLETE}{branch}"), until.to_string(), madar_time::OffsetDateTime::now_utc().rfc3339()],
                        )?;
                    }
                } else if *next_since > *since && *next_since < *until {
                    out.replies.push(SyncBody::RowsWant { from: *from, since: *next_since, until: *until });
                }
            }
        }
        Ok(out)
    })
}

fn valid_entry(e: &LogEntry) -> bool {
    if e.key.is_empty() || e.key.len() > MAX_KEY_BYTES || e.data.len() > MAX_ITEM_BYTES {
        return false;
    }
    if e.replay_op.as_ref().is_some_and(|r| r.len() > MAX_ITEM_BYTES) {
        return false;
    }
    // A write's identity is DERIVED from its envelope: a peer cannot file an op
    // under another op's key (which would suppress the real one here).
    match &e.replay_op {
        Some(r) => serde_json::from_str::<Value>(r).ok().and_then(|v| op_key(&v)).as_deref() == Some(e.key.as_str()),
        None => true,
    }
}

/// Group helper for tests and diagnostics: keys by bucket.
#[allow(dead_code)]
pub(crate) fn bucket_counts(conn: &Connection, branch: &str) -> CoreResult<BTreeMap<usize, usize>> {
    let mut out = BTreeMap::new();
    let mut st = conn.prepare("SELECT hash FROM lan_log WHERE branch_id=?1")?;
    for h in st.query_map([branch], |r| r.get::<_, i64>(0))? {
        *out.entry(bucket_of(h?)).or_insert(0) += 1;
    }
    Ok(out)
}

#[cfg(test)]
mod version_tests {
    use super::*;

    /// Bump/unbump is last-writer-wins on a timestamp, so a device whose clock
    /// jumps BACKWARD between two taps used to have its later tap lose to its
    /// own earlier one — the kitchen line silently reverted. A device's own
    /// taps are monotonic now, whatever its clock does.
    #[test]
    fn a_devices_own_line_taps_never_go_backwards() {
        let store = Store::open("").unwrap();
        let key = format!("{LINE_KEY}line-1");
        let entry = |ver: i64| LogEntry {
            key: key.clone(),
            topic: "kitchen".into(),
            event_type: "kitchen.item_bumped".into(),
            data: "{}".into(),
            replay_op: None,
            origin: "me".into(),
            sent_at_ms: ver,
        };
        store
            .with_conn(|c| {
                // Nothing held yet: the proposed stamp stands.
                assert_eq!(next_line_version(c, &key, 1_000), 1_000);
                log_insert(c, "B", &entry(1_000), 1_000)?;
                // The clock jumps back an hour; the NEXT tap must still win.
                let v = next_line_version(c, &key, 1_000 - 3_600_000);
                assert_eq!(v, 1_001, "one past what we hold, not the bad reading");
                assert!(
                    log_insert(c, "B", &entry(v), 2_000)?,
                    "and it is accepted, so the line does not revert"
                );
                // A healthy clock is left alone.
                assert_eq!(next_line_version(c, &key, 9_000), 9_000);
                // A key that is not a line toggle is untouched.
                assert_eq!(next_line_version(c, "create_order:abc", 5), 5);
                Ok(())
            })
            .unwrap();
    }
}

#[cfg(test)]
mod customer_tests {
    use super::*;

    /// `customer` was missing from the synced types, so a peer's customer rows
    /// were refused as `UnknownType`: a LAN-only till could never find a
    /// customer another till had, and a tombstone for one was ignored.
    #[test]
    fn a_customer_row_survives_the_trip_between_two_tills() {
        let (served, caught_up) = (Store::open("").unwrap(), Store::open("").unwrap());
        let mona = serde_json::json!({"id": "c-1", "name": "Mona Adel", "phone": "01001234567", "phone_key": "01001234567"});
        served
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES ('B', 'customer', 'c-1', 7, ?1)",
                    [mona.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
        let (rows, _, _, _) = served.with_conn(|c| rows_page(c, "B", 0, 100)).unwrap();
        assert_eq!(rows.iter().map(|r| r.ty.as_str()).collect::<Vec<_>>(), vec!["customer"]);

        caught_up
            .with_conn(|c| {
                for r in &rows {
                    assert_eq!(apply_peer_row(c, "B", r)?, Ok(()));
                }
                Ok(())
            })
            .unwrap();
        let held = crate::sync_pull::rows_of_type(&caught_up, "B", "customer");
        assert_eq!(held, vec![mona]);
        // …and it is FOUND there, by the phone typed the other way round.
        assert_eq!(crate::customers::search_rows(&held, "+20 100 123 4567").len(), 1);

        // The customer erased (or merged away) upstream leaves the peer too.
        let gone = Tombstone { ty: "customer".into(), id: "c-1".into(), seq: 9 };
        assert!(caught_up.with_conn(|c| apply_peer_tombstone(c, "B", &gone)).unwrap());
        assert!(crate::sync_pull::rows_of_type(&caught_up, "B", "customer").is_empty());
    }

    /// The customer list is an addition to the contract: a snapshot from a
    /// server that predates it is still complete, so a till still opens.
    #[test]
    fn a_till_never_waits_on_the_customer_list() {
        assert!(crate::sync_pull::SYNCED_TYPES.contains(&"customer"));
        assert!(!crate::sync_pull::REQUIRED_TYPES.contains(&"customer"));
    }
}

#[cfg(test)]
mod authz_tests {
    use super::*;

    fn teller(store: &Store, id: &str, perms: &[&str]) {
        let data = serde_json::json!({"id": id, "name": id, "role": "teller", "permissions": perms}).to_string();
        store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES ('B', 'teller', ?1, 1, ?2)",
                    params![id, data],
                )?;
                Ok(())
            })
            .unwrap();
    }

    fn flags(store: &Store) -> Vec<(String, String, String)> {
        store
            .with_conn(|c| {
                let mut st = c.prepare("SELECT author, cell, reason FROM lan_authz_flags ORDER BY author")?;
                let v = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?.collect::<Result<Vec<_>, _>>()?;
                Ok(v)
            })
            .unwrap()
    }

    #[test]
    fn a_void_by_someone_without_the_grant_is_kept_and_flagged() {
        let store = Store::open("").unwrap();
        teller(&store, "sara", &["orders:create"]);
        teller(&store, "mona", &["orders:create", "orders:delete"]);
        let void = |by: &str| {
            serde_json::json!({"id": format!("o-{by}"), "status": "voided", "voided_by": by, "teller_id": by})
        };
        store
            .with_conn(|c| {
                flag_unauthorized_author(c, "B", crate::ledger::T_ORDER, "o-sara", &void("sara"))?;
                flag_unauthorized_author(c, "B", crate::ledger::T_ORDER, "o-mona", &void("mona"))?;
                flag_unauthorized_author(c, "B", crate::ledger::T_REFUND, "r1", &serde_json::json!({"id": "r1", "issued_by": "ghost"}))?;
                Ok(())
            })
            .unwrap();
        assert_eq!(
            flags(&store),
            vec![
                ("ghost".into(), "refunds:create".into(), "unknown_author".into()),
                ("sara".into(), "orders:delete".into(), "not_granted".into()),
            ]
        );
    }

    #[test]
    fn no_staff_rows_means_no_basis_to_flag() {
        let store = Store::open("").unwrap();
        store
            .with_conn(|c| flag_unauthorized_author(c, "B", crate::ledger::T_CASH, "c1", &serde_json::json!({"id": "c1", "moved_by": "x"})))
            .unwrap();
        assert!(flags(&store).is_empty());
    }
}

#[cfg(test)]
mod sweep_kitchen_tests {
    //! Sweep 2026-12 (T6): one age rule for every LAN intake (CORE-W2-1,
    //! CORE-U1) and what a peer may hand over (CORE-U3).
    use super::*;

    const T0: i64 = 1_800_000_000_000;

    fn fire(key: &str, sent_at_ms: i64) -> LogEntry {
        LogEntry {
            key: key.into(),
            topic: "kitchen".into(),
            event_type: "kitchen.fired".into(),
            data: "{}".into(),
            replay_op: None,
            origin: "pos".into(),
            sent_at_ms,
        }
    }

    /// Run a full catch-up from `from`'s digest: every reply is handled by the
    /// other side until nothing is left. Returns what `asker` accepted.
    fn exchange(asker: &Store, giver: &Store, now: i64) -> usize {
        let digest = asker.with_conn(|c| digest(c, "B")).unwrap();
        let mut accepted = 0;
        let mut to_asker: Vec<SyncBody> = handle(giver, "B", &digest, now).unwrap().replies;
        for _ in 0..8 {
            let mut to_giver = Vec::new();
            for f in to_asker.drain(..) {
                let out = handle(asker, "B", &f, now).unwrap();
                accepted += out.accepted.len();
                to_giver.extend(out.replies);
            }
            for f in to_giver {
                to_asker.extend(handle(giver, "B", &f, now).unwrap().replies);
            }
            if to_asker.is_empty() {
                break;
            }
        }
        accepted
    }

    /// CORE-W2-1: A pruned a fire; B (which received it 5 ms later and has not
    /// pruned yet) offered it straight back, and A took it as new: a ghost
    /// ticket, an alert and a mirror backup, every ~36 h for ever.
    #[test]
    fn a_pruned_event_is_never_taken_back_from_a_peer() {
        let (a, b) = (Store::open("").unwrap(), Store::open("").unwrap());
        let e = fire("m-1", T0);
        a.with_conn(|c| log_insert(c, "B", &e, T0)).unwrap();
        b.with_conn(|c| log_insert(c, "B", &e, T0 + 5)).unwrap();
        let later = T0 + LOG_WINDOW_MS + 3_600_000 + 1;
        a.with_conn(|c| prune(c, later)).unwrap();
        assert!(!a.with_conn(|c| log_has(c, "m-1")).unwrap(), "A pruned it");
        assert_eq!(exchange(&a, &b, later), 0, "B's copy is refused: it is older than the window");
        assert!(!a.with_conn(|c| log_has(c, "m-1")).unwrap());
    }

    /// An event is aged by when it was SENT, on every device, so a copy that
    /// arrived late (catch-up a day after) is not kept a day longer.
    #[test]
    fn an_event_is_aged_by_when_it_was_sent_not_when_it_arrived() {
        let s = Store::open("").unwrap();
        s.with_conn(|c| log_insert(c, "B", &fire("late", T0), T0 + 30 * 3_600_000)).unwrap();
        s.with_conn(|c| prune(c, T0 + LOG_WINDOW_MS + 3_600_000 + 1)).unwrap();
        assert!(!s.with_conn(|c| log_has(c, "late")).unwrap());
    }

    /// CORE-U1 (catch-up half): an offered event older than the window is not
    /// processed; a fresh one is; an absurdly future-dated one is not either.
    #[test]
    fn an_offer_older_than_the_window_is_refused() {
        let s = Store::open("").unwrap();
        let now = T0;
        let offer = SyncBody::Offer {
            entries: vec![
                fire("old", now - LOG_WINDOW_MS - 1),
                fire("fresh", now - 60_000),
                fire("future", now + LOG_WINDOW_MS + 1),
            ],
        };
        let out = handle(&s, "B", &offer, now).unwrap();
        let keys: Vec<&str> = out.accepted.iter().map(|e| e.key.as_str()).collect();
        assert_eq!(keys, vec!["fresh"]);
        assert_eq!(out.refused, 2);
        assert!(fresh_enough(now - LOG_WINDOW_MS, now));
        assert!(!fresh_enough(now - LOG_WINDOW_MS - 1, now));
    }

    /// CORE-U3: a peer holding the branch key could hand over a teller row with
    /// grants, the branch's tax policy, a device, a payment method or a
    /// discount, and every till would believe it. Those come from the cloud
    /// only; the operational and catalogue rows LAN catch-up is for still land.
    #[test]
    fn a_peer_cannot_hand_over_authority_or_money_rule_rows() {
        let s = Store::open("").unwrap();
        let row = |ty: &str, id: &str| PeerRow {
            ty: ty.into(),
            id: id.into(),
            seq: 5,
            data: serde_json::json!({ "id": id }).to_string(),
        };
        s.with_conn(|c| {
            for ty in PEER_REFUSED_TYPES {
                assert!(crate::sync_pull::SYNCED_TYPES.contains(ty), "{ty} is a real synced type");
                assert_eq!(apply_peer_row(c, "B", &row(ty, "x"))?, Err(Refused::CloudOnly), "{ty}");
            }
            for ty in ["category", "open_ticket", "kitchen_ticket", "booking", "floor_table", "customer"] {
                assert_eq!(apply_peer_row(c, "B", &row(ty, "y"))?, Ok(()), "{ty}");
            }
            Ok(())
        })
        .unwrap();
        // Review S9 (coordinator): prices and the money rules come from the
        // server only (the price-bearing menu rows too).
        for ty in [
            "teller", "device", "branch_settings", "payment_method", "payment_availability", "discount", "deal_rule",
            "menu_item", "addon_item",
        ] {
            assert!(PEER_REFUSED_TYPES.contains(&ty), "{ty}");
        }
    }

    /// CORE-U3: the peer chooses the seq of the rows it hands over, and a row
    /// with a seq far past the feed was never purged (only `peer_seq <= cursor`
    /// was). After a pull that caught up with the feed, a peer row that claims
    /// to be that far ahead is forged.
    #[test]
    fn a_peer_row_with_a_forged_seq_is_purged_after_a_caught_up_pull() {
        let s = Store::open("").unwrap();
        let cursor = 1_000;
        s.with_conn(|c| {
            for (id, seq) in [("forged", cursor + 1_000_000_000), ("near", cursor + 5)] {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data, peer_seq) VALUES ('B', 'open_ticket', ?1, 0, ?2, ?3)",
                    params![id, serde_json::json!({ "id": id }).to_string(), seq],
                )?;
            }
            purge_unconfirmed(c, "B", cursor)?;
            let left: Vec<String> = c
                .prepare("SELECT id FROM sync_rows WHERE branch_id='B' ORDER BY id")?
                .query_map([], |r| r.get(0))?
                .collect::<Result<_, _>>()?;
            assert_eq!(left, vec!["near".to_string()], "the forged row is gone; a just-ahead one waits");
            Ok(())
        })
        .unwrap();
    }

    // ── Review round 1 ───────────────────────────────────────────────────────

    /// What an OLD device's prune does: by when it received an event.
    fn old_prune(c: &Connection, now: i64) {
        c.execute("DELETE FROM lan_log WHERE received_at_ms < ?1", [now - LOG_WINDOW_MS]).unwrap();
    }

    fn offered_keys(frames: &[SyncBody]) -> Vec<String> {
        frames
            .iter()
            .filter_map(|f| match f {
                SyncBody::Offer { entries } => Some(entries.iter().map(|e| e.key.clone()).collect::<Vec<_>>()),
                _ => None,
            })
            .flatten()
            .collect()
    }

    /// S1: a new device must keep and offer events within the window an old
    /// device keeps them, and never offer one an old device has let go (it
    /// would take it as new and hand it back 36 h later).
    #[test]
    fn a_new_device_keeps_what_an_old_one_keeps_and_never_offers_it_an_aged_event() {
        let (new, old) = (Store::open("").unwrap(), Store::open("").unwrap());
        let e = fire("m-aged", T0);
        new.with_conn(|c| log_insert(c, "B", &e, T0)).unwrap();
        old.with_conn(|c| log_insert(c, "B", &e, T0)).unwrap();
        // The old device's clock runs an hour ahead: it already let the event go.
        old.with_conn(|c| {
            old_prune(c, T0 + LOG_WINDOW_MS + 1);
            Ok(())
        })
        .unwrap();
        let now = T0 + LOG_WINDOW_MS - 30 * 60_000;
        // It asks for what the new device has; the new device must not hand it over.
        let want = SyncBody::Want { keys: vec!["m-aged".into()] };
        assert!(offered_keys(&handle(&new, "B", &want, now).unwrap().replies).is_empty(), "never offered once aged");
        // And the new device lets it go at the same window as an old one.
        new.with_conn(|c| prune(c, T0 + LOG_WINDOW_MS + 1)).unwrap();
        assert!(!new.with_conn(|c| log_has(c, "m-aged")).unwrap());
    }

    /// S1: an old device that heard an event late keeps it longer and offers
    /// it at every digest. The new device refuses it once, remembers that,
    /// and the two digests then agree: no more Want, no more Offer.
    #[test]
    fn a_new_device_refuses_an_old_devices_stale_offer_once_and_the_digests_then_agree() {
        let (new, old) = (Store::open("").unwrap(), Store::open("").unwrap());
        let e = fire("m-late", T0);
        new.with_conn(|c| log_insert(c, "B", &e, T0)).unwrap();
        old.with_conn(|c| log_insert(c, "B", &e, T0 + 5 * 3_600_000)).unwrap();
        let now = T0 + LOG_WINDOW_MS + 30 * 60_000;
        new.with_conn(|c| prune(c, now)).unwrap();
        old.with_conn(|c| {
            old_prune(c, now);
            Ok(())
        })
        .unwrap();
        assert!(old.with_conn(|c| log_has(c, "m-late")).unwrap(), "the old device still holds it");
        assert!(!new.with_conn(|c| log_has(c, "m-late")).unwrap(), "the new device let it go at the same window");
        // The old device offers it (its code has no age check).
        let offer = SyncBody::Offer { entries: vec![e.clone()] };
        let out = handle(&new, "B", &offer, now).unwrap();
        assert!(out.accepted.is_empty(), "refused: older than the window");
        // Next digest: the new device does not ask for it again…
        let old_have = SyncBody::Have {
            buckets: (0..BUCKETS as u8).collect(),
            keys: old.with_conn(|c| keys_in_buckets(c, "B", &(0..BUCKETS).collect())).unwrap(),
        };
        let replies = handle(&new, "B", &old_have, now).unwrap().replies;
        assert!(
            !replies.iter().any(|r| matches!(r, SyncBody::Want { keys } if keys.iter().any(|k| k == "m-late"))),
            "not wanted again: {replies:?}"
        );
        assert!(offered_keys(&replies).is_empty());
        // …and the two digests agree, so the exchange stops.
        assert_eq!(new.with_conn(|c| digest(c, "B")).unwrap(), old.with_conn(|c| digest(c, "B")).unwrap());
    }

    /// S8: the forged DELETE: a peer's tombstone may not remove a row of a
    /// type only the cloud hands over.
    #[test]
    fn a_peer_tombstone_cannot_remove_an_authority_or_money_rule_row() {
        let s = Store::open("").unwrap();
        s.with_conn(|c| {
            for ty in PEER_REFUSED_TYPES {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES ('B', ?1, 'r1', 5, '{\"id\":\"r1\"}')",
                    [ty],
                )?;
                let t = Tombstone { ty: ty.to_string(), id: "r1".into(), seq: 1_000_000_000 };
                assert!(!apply_peer_tombstone(c, "B", &t)?, "{ty}");
                let left: i64 =
                    c.query_row("SELECT COUNT(*) FROM sync_rows WHERE type=?1 AND id='r1'", [ty], |r| r.get(0))?;
                assert_eq!(left, 1, "{ty} kept");
            }
            Ok(())
        })
        .unwrap();
    }

    /// S9: a customer's loyalty balance is the cloud's word only: a peer's
    /// customer row lands without its balances.
    #[test]
    fn a_peer_customer_row_lands_without_its_loyalty_balances() {
        let s = Store::open("").unwrap();
        let row = PeerRow {
            ty: "customer".into(),
            id: "c-9".into(),
            seq: 5,
            data: serde_json::json!({ "id": "c-9", "name": "Omar", "points_balance": 99999, "visits_balance": 500 })
                .to_string(),
        };
        s.with_conn(|c| {
            assert_eq!(apply_peer_row(c, "B", &row)?, Ok(()));
            Ok(())
        })
        .unwrap();
        let held = crate::sync_pull::rows_of_type(&s, "B", "customer");
        assert_eq!(held[0]["name"], "Omar");
        assert!(held[0]["points_balance"].is_null() && held[0]["visits_balance"].is_null(), "{held:?}");
    }

    /// S10: a forged seq beat the cloud's version of a row and replaced it,
    /// and the purge then deleted it outright. A peer row never overwrites a
    /// server-confirmed row; the purge never removes one.
    #[test]
    fn a_peer_row_never_overwrites_a_server_confirmed_row() {
        let s = Store::open("").unwrap();
        s.with_conn(|c| {
            c.execute(
                "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES ('B', 'open_ticket', 't1', 50, '{\"id\":\"t1\",\"v\":\"cloud\"}')",
                [],
            )?;
            let forged = PeerRow {
                ty: "open_ticket".into(),
                id: "t1".into(),
                seq: 1_000_000_000,
                data: serde_json::json!({ "id": "t1", "v": "forged" }).to_string(),
            };
            assert!(apply_peer_row(c, "B", &forged)?.is_err(), "refused");
            purge_unconfirmed(c, "B", 60)?;
            let (seq, data): (i64, String) =
                c.query_row("SELECT seq, data FROM sync_rows WHERE id='t1'", [], |r| Ok((r.get(0)?, r.get(1)?)))?;
            assert_eq!(seq, 50);
            assert!(data.contains("cloud"));
            Ok(())
        })
        .unwrap();
    }
}
