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
//! * **Privacy** (owner, 2026-12-28) — a guest's phone and notes and a
//!   customer's phone never go on the LAN, in a row or in a relayed cloud
//!   booking event ([`PEER_PRIVATE_FIELDS`], [`lan_copy`]); a peer's copy never
//!   supplies them, and each device gets them from the cloud. Ops (a customer
//!   added at a till, with their phone) still travel whole: the sale needs
//!   them, and A2's encrypted hub connection closes that.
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

/// The synced types only the cloud may GRANT through (sweep CORE-U3): who may
/// do what (`teller`, `device`), the branch's own rules (`branch_settings`:
/// tax policy, routing), the money rules (`payment_method`,
/// `payment_availability`, `discount`, `deal_rule`) and, review S9, the
/// price-bearing menu rows (`menu_item`, `addon_item`). Catalogue, floor,
/// operational and ledger rows travel freely: that is what catch-up is for.
///
/// Refined in review round 2 (coordinator): a peer's version of one of these
/// is taken only when everything it changes takes something away
/// ([`restrictive_only`]): a sold-out toggle, a deactivated teller, a method
/// or a discount switched off spread; a price, a discount value, a permission
/// or a re-enable never do, nor a row this device never held. A removal
/// spreads too, except of [`PEER_TOMB_REFUSED`]. A customer's loyalty
/// balances never come from a peer ([`PEER_STRIPPED_FIELDS`]).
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

/// Of [`PEER_REFUSED_TYPES`], those whose REMOVAL grants (review round 2): no
/// payment-method list means every method, no settings row means the
/// defaults, and (round 3) no device row lifts a till's plan block. A peer's
/// tombstone of these is refused; of the others it spreads.
pub(crate) const PEER_TOMB_REFUSED: &[&str] =
    &["branch_settings", "payment_availability", "device"];

/// Fields of a peer's row only the cloud may say (review S9): a customer's
/// loyalty balances. Dropped from the row before it is stored; the ones this
/// device holds stay (review round 2).
pub(crate) const PEER_STRIPPED_FIELDS: &[(&str, &str)] = &[
    ("customer", "points_balance"),
    ("customer", "visits_balance"),
    ("customer", "track_balances"),
];

/// How a private field is left out of a LAN copy ([`PEER_PRIVATE_FIELDS`]).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Blank {
    /// The key goes.
    Drop,
    /// The key stays, empty: every till's booking reader requires it (the
    /// model's `guest_phone`), and a row a till cannot read is a booking its
    /// Arrivals never shows.
    Empty,
}

/// What a guest or a customer can be reached by, and the guest's own words
/// (owner, answer 6, 2026-12-28): never in a LAN copy. LAN frames are signed,
/// not encrypted, so anyone on the shop's Wi-Fi reads them; A2's encrypted hub
/// connection is how these may travel later. Each device gets them from the
/// cloud: [`lan_copy`] leaves them out of what this device sends, and
/// [`apply_peer_row`] never takes them from a peer.
///
/// A booking's `notes` hold allergies too (the guest types them there, and
/// the edition's chat writes them there). `allergies` is the separate line
/// the owner asked for (answer 2): no server sends it yet; the phase that adds
/// it checks the name here.
pub(crate) const PEER_PRIVATE_FIELDS: &[(&str, &str, Blank)] = &[
    ("booking", "guest_phone", Blank::Empty),
    ("booking", "notes", Blank::Drop),
    ("booking", "allergies", Blank::Drop),
    ("customer", "phone", Blank::Drop),
    ("customer", "phone_key", Blank::Drop),
];

/// Leave [`PEER_PRIVATE_FIELDS`] out of a `ty` row, in place. `true` when
/// anything changed (a field already blank is left as it is).
fn strip_private(ty: &str, v: &mut Value) -> bool {
    let Some(o) = v.as_object_mut() else {
        return false;
    };
    let mut changed = false;
    for (_, f, blank) in PEER_PRIVATE_FIELDS.iter().filter(|(t, _, _)| *t == ty) {
        match blank {
            Blank::Drop => changed |= o.remove(*f).is_some(),
            Blank::Empty => {
                if o.get(*f).is_some_and(|x| x.as_str() != Some("")) {
                    o.insert((*f).to_string(), Value::String(String::new()));
                    changed = true;
                }
            }
        }
    }
    changed
}

/// The copy of a synced `ty` row that goes on the LAN: the row without
/// [`PEER_PRIVATE_FIELDS`]. The one place a row or a relayed cloud event is
/// made fit for the Wi-Fi ([`rows_page`], [`lan_event_data`]). The same bytes
/// when there is nothing to leave out, so a copy made here twice is the same
/// copy ([`cloud_key`] relies on it).
pub(crate) fn lan_copy(ty: &str, data: &str) -> String {
    if !PEER_PRIVATE_FIELDS.iter().any(|(t, _, _)| *t == ty) {
        return data.to_string();
    }
    let Ok(mut v) = serde_json::from_str::<Value>(data) else {
        return data.to_string();
    };
    if strip_private(ty, &mut v) {
        v.to_string()
    } else {
        data.to_string()
    }
}

/// A relayed cloud event's payload as it goes on the LAN. A booking event is
/// the whole booking (the server's `publish_booking`), so it leaves as a
/// booking row does ([`lan_copy`]). A delivery event keeps its phone and
/// address: the "not delivered" alert dials it (an open question for the
/// owner, 2026-12-28).
pub(crate) fn lan_event_data(event_type: &str, data: &str) -> String {
    if event_type.starts_with("booking.") {
        lan_copy("booking", data)
    } else {
        data.to_string()
    }
}

/// How far ahead of a just-caught-up cursor a peer row may claim to be before
/// it is taken for forged (sweep CORE-U3).
pub(crate) const FORGED_SEQ_SLACK: i64 = 10_000;

/// The one age rule for every way a LAN event gets in (live frame, catch-up
/// offer, this device's own queue): sent within the log window, by this
/// device's corrected clock, and not absurdly in the future. Anything older is
/// what every device has pruned or will prune; taking it would bring a closed
/// fire back as a ghost (sweep CORE-W2-1, CORE-U1).
pub(crate) fn fresh_enough(sent_at_ms: i64, now_ms: i64) -> bool {
    now_ms.saturating_sub(sent_at_ms) <= LOG_WINDOW_MS
        && sent_at_ms.saturating_sub(now_ms) <= LOG_WINDOW_MS
}

/// The LAN key of a cloud event a till relays: its content, not the SSE id the
/// till heard it under. That id restarts at 1 with every backend process, so
/// a new event could arrive under the key an old one already holds and be
/// dropped as "seen" (sweep CORE-W2-5). Two tills relaying one SSE frame relay
/// identical bytes, so they still agree on the key.
///
/// Taken over the event's LAN copy ([`lan_event_data`]): a booking event an
/// old till relays in full and the copy a new till relays without the guest's
/// phone and notes are one event here (privacy step, 2026-12-28).
pub(crate) fn cloud_key(branch: &str, event_type: &str, data: &str) -> String {
    let data = lan_event_data(event_type, data);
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
pub(crate) fn accept(
    conn: &Connection,
    branch: &str,
    e: &LogEntry,
    now_ms: i64,
) -> CoreResult<Option<LogEntry>> {
    if !is_cloud_relay(&e.key, e.replay_op.as_deref()) {
        return Ok(log_insert(conn, branch, e, now_ms)?.then(|| e.clone()));
    }
    // Kept, processed and offered on as its LAN copy: an old till's full
    // booking event leaves no guest's phone or notes here.
    let e = &LogEntry {
        data: lan_event_data(&e.event_type, &e.data),
        ..e.clone()
    };
    let content = cloud_key(branch, &e.event_type, &e.data);
    if content != e.key {
        log_insert(conn, branch, e, now_ms)?;
    }
    let filed = LogEntry {
        key: content,
        ..e.clone()
    };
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
        let id = envelope
            .get("request")
            .and_then(|r| r.get("id"))
            .and_then(Value::as_str)?;
        return Some(format!("{op}:{id}"));
    }
    // A customer's create is one per customer (its client-minted id), an edit
    // one per edit: without these every create keyed as one event, and a
    // peer that had heard one customer dropped the next as already heard.
    // An act by several ways of paying is one per act.
    if op == "create_customer" || op == crate::giveback::VOID_LINES || op == crate::giveback::PAY_OUT {
        let id = envelope
            .get("request")
            .and_then(|r| r.get("id"))
            .and_then(Value::as_str)?;
        return Some(format!("{op}:{id}"));
    }
    if op == "update_customer" {
        let id = envelope.get("edit_id").and_then(Value::as_str)?;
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
    if key.starts_with(LINE_KEY) {
        sent_at_ms
    } else {
        0
    }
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
pub(crate) fn log_insert(
    conn: &Connection,
    branch: &str,
    e: &LogEntry,
    now_ms: i64,
) -> CoreResult<bool> {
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
    Ok(conn
        .query_row("SELECT 1 FROM lan_log WHERE key=?1", [key], |_| Ok(()))
        .optional()?
        .is_some())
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
    n += conn.execute(
        "DELETE FROM sync_tombstones WHERE recorded_at < ?1",
        [now_ms - TOMBSTONE_WINDOW_MS],
    )? as u32;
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

fn keys_in_buckets(
    conn: &Connection,
    branch: &str,
    buckets: &BTreeSet<usize>,
) -> CoreResult<Vec<(String, i64)>> {
    let mut st =
        conn.prepare_cached("SELECT key, hash, ver FROM lan_log WHERE branch_id=?1 ORDER BY key")?;
    let rows = st.query_map([branch], |r| {
        Ok((
            r.get::<_, String>(0)?,
            r.get::<_, i64>(1)?,
            r.get::<_, i64>(2)?,
        ))
    })?;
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
fn entries_for(
    conn: &Connection,
    branch: &str,
    keys: &[String],
    now_ms: i64,
) -> CoreResult<Vec<LogEntry>> {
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
            // One logged before this release is offered as its LAN copy too.
            let data = if is_cloud_relay(&e.key, e.replay_op.as_deref()) {
                lan_event_data(&e.event_type, &e.data)
            } else {
                e.data
            };
            out.push(LogEntry { data, ..e });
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
        let size =
            e.data.len() + e.replay_op.as_ref().map(String::len).unwrap_or(0) + e.key.len() + 128;
        if size > MAX_ITEM_BYTES {
            continue;
        }
        if bytes + size > FRAME_BUDGET && !cur.is_empty() {
            frames.push(SyncBody::Offer {
                entries: std::mem::take(&mut cur),
            });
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
        .query_row(
            "SELECT v FROM kv WHERE k=?1",
            [format!("{K_COMPLETE}{branch}")],
            |r| r.get::<_, String>(0),
        )
        .optional()?
        .and_then(|v| v.parse().ok())
        .unwrap_or(0);
    Ok(cursor.max(peer))
}

pub(crate) const K_COMPLETE: &str = "lan:complete_through:";
/// `<from>:<seq>`: the lowest seq a catch-up range starting at `from` has
/// held back so far, carried across its pages.
pub(crate) const K_HOLE: &str = "lan:rows_hole:";
/// The highest `complete_through` a peer advertised to us: a range is never
/// taken as complete past it (review round 3).
pub(crate) const K_ASKED: &str = "lan:rows_asked:";
/// `<next_at_ms>:<n>`: after a range ended short of a held row, when this
/// device may ask again (backoff, review round 3).
pub(crate) const K_RETRY: &str = "lan:rows_retry:";
/// The first re-ask after a held row, doubled per try up to [`RETRY_MAX_MS`].
const RETRY_BASE_MS: i64 = 10_000;
const RETRY_MAX_MS: i64 = 5 * 60_000;

/// Is a refusal decided by rule, and so final for this device until its own
/// pull (round 3)? Such a row is skipped past: the device cannot take it from
/// any peer, so asking again only re-sends the range. A row held for a reason
/// that can change (this device's own queued op) is not.
fn refused_by_rule(why: Refused) -> bool {
    matches!(
        why,
        Refused::CloudOnly | Refused::UnknownType | Refused::Malformed | Refused::ForeignBranch
    )
}

fn kv_get(conn: &Connection, k: &str) -> CoreResult<Option<String>> {
    Ok(conn
        .query_row("SELECT v FROM kv WHERE k=?1", [k], |r| r.get(0))
        .optional()?)
}

pub(crate) fn kv_set(conn: &Connection, k: &str, v: &str) -> CoreResult<()> {
    conn.execute(
        "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
         ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
        params![k, v, madar_time::OffsetDateTime::now_utc().rfc3339()],
    )?;
    Ok(())
}

/// After a pull that caught up with the feed, the cloud cursor is the horizon
/// again: a peer-delivered mark (forged or not), a hole and a backoff are
/// forgotten (review round 3).
pub(crate) fn reset_after_pull(conn: &Connection, branch: &str) -> CoreResult<()> {
    for k in [K_COMPLETE, K_HOLE, K_ASKED, K_RETRY] {
        conn.execute("DELETE FROM kv WHERE k=?1", [format!("{k}{branch}")])?;
    }
    Ok(())
}

/// Rows (and tombstones) with an effective seq in `(since, until]`, one page.
pub(crate) fn rows_page(
    conn: &Connection,
    branch: &str,
    since: i64,
    until: i64,
) -> CoreResult<(Vec<PeerRow>, Vec<Tombstone>, i64, bool)> {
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
        for r in st.query_map(params![branch, since, until, limit], |r| {
            Ok((r.get(0)?, 0u8, r.get(1)?, r.get(2)?, r.get(3)?))
        })? {
            items.push(r?);
        }
    }
    for (table, kcol, ty, branch_filter) in [
        ("ledger_tills", "id", "till", "branch_id=?1"),
        ("ledger_orders", "okey", "order", "branch_id=?1"),
        (
            "ledger_cash",
            "ckey",
            "cash_movement",
            "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)",
        ),
        (
            "ledger_refunds",
            "rkey",
            "refund",
            "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)",
        ),
        (
            "ledger_method_payouts",
            "pkey",
            "method_payout",
            "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)",
        ),
    ] {
        // The server's version of the row (`srv_raw` while a local op holds
        // it), or a peer's newer one at the seq the peer claimed (round 2:
        // passed on, so a device catching up from us is not short of it).
        let e = "CASE WHEN origin = 'peer' THEN peer_seq WHEN srv_seq > 0 THEN srv_seq ELSE peer_seq END";
        let sql = format!(
            "SELECT {e} AS e, {kcol}, CASE WHEN origin = 'peer' THEN raw ELSE COALESCE(srv_raw, raw) END FROM {table}
              WHERE {branch_filter} AND (origin <> 'local' OR srv_seq > 0)
                AND {e} > ?2 AND {e} <= ?3
              ORDER BY e LIMIT ?4"
        );
        let mut st = conn.prepare_cached(&sql)?;
        for r in st.query_map(params![branch, since, until, limit], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                0u8,
                ty.to_string(),
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
            ))
        })? {
            items.push(r?);
        }
    }
    {
        let mut st = conn.prepare_cached(
            "SELECT seq, type, id FROM sync_tombstones WHERE branch_id=?1 AND seq > ?2 AND seq <= ?3 ORDER BY seq LIMIT ?4",
        )?;
        for r in st.query_map(params![branch, since, until, limit], |r| {
            Ok((r.get(0)?, 1u8, r.get(1)?, r.get(2)?, String::new()))
        })? {
            items.push(r?);
        }
    }
    items.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.cmp(&b.1)));
    let done = items.len() <= ROWS_PER_PAGE;
    items.truncate(ROWS_PER_PAGE);
    let next_since = if done {
        until
    } else {
        items.last().map(|i| i.0).unwrap_or(until)
    };
    let mut rows = Vec::new();
    let mut tombs = Vec::new();
    for (seq, kind, ty, id, data) in items {
        if kind == 0 {
            // A ledger row's feed id is its server id, carried in the JSON.
            let id = if crate::ledger::is_ledger_type(&ty) {
                serde_json::from_str::<Value>(&data)
                    .ok()
                    .and_then(|v| v.get("id").and_then(Value::as_str).map(str::to_string))
                    .unwrap_or(id)
            } else {
                id
            };
            // What a peer gets: never a guest's or a customer's phone or notes.
            let data = lan_copy(&ty, &data);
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
    /// A change only the cloud may make ([`PEER_REFUSED_TYPES`]).
    CloudOnly,
}

/// The person a mirrored money row is attributed to, and the grant that act
/// needs: a sale (`orders:create`) or a void (`orders:delete`), a refund, a cash
/// movement, a till opened.
pub(crate) fn author_and_cell(ty: &str, v: &Value) -> Option<(String, &'static str)> {
    let s = |k: &str| {
        v.get(k)
            .and_then(Value::as_str)
            .filter(|x| !x.is_empty())
            .map(str::to_string)
    };
    match ty {
        crate::ledger::T_ORDER if v.get("status").and_then(Value::as_str) == Some("voided") => {
            s("voided_by")
                .or_else(|| s("teller_id"))
                .map(|a| (a, "orders:delete"))
        }
        crate::ledger::T_ORDER => s("teller_id").map(|a| (a, "orders:create")),
        crate::ledger::T_REFUND => s("issued_by").map(|a| (a, "refunds:create")),
        crate::ledger::T_CASH | crate::ledger::T_PAYOUT => s("moved_by").map(|a| (a, "tills:update")),
        crate::ledger::T_TILL => s("teller_id").map(|a| (a, "tills:create")),
        _ => None,
    }
}

/// Phase 0 LAN author check: a peer's money row is authored by someone who,
/// by THIS device's synced grants, holds the act. When they do not (or are not
/// known here), the row is still kept — the money moved on the other till —
/// and recorded in `lan_authz_flags` for review, never dropped.
fn flag_unauthorized_author(
    conn: &Connection,
    branch: &str,
    ty: &str,
    id: &str,
    v: &Value,
) -> CoreResult<()> {
    let Some((author, cell)) = author_and_cell(ty, v) else {
        return Ok(());
    };
    let teller: Option<String> = conn
        .query_row(
            "SELECT data FROM sync_rows WHERE branch_id=?1 AND type='teller' AND id=?2",
            params![branch, author],
            |r| r.get(0),
        )
        .optional()?;
    let any_tellers = conn
        .query_row(
            "SELECT 1 FROM sync_rows WHERE branch_id=?1 AND type='teller' LIMIT 1",
            [branch],
            |_| Ok(()),
        )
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
///
/// A peer's NEWER version of a row this device holds from the cloud replaces
/// it unconfirmed (seq 0 + `peer_seq`), and the cloud's version is kept beside
/// it (`srv_seq` / `srv_data`, a ledger row's `srv_raw` / `srv_seq`): the next
/// pull confirms the peer's, or [`purge_unconfirmed`] puts the cloud's back
/// (review round 2, B2; S10's forged seq is rolled back, never kept).
pub(crate) fn apply_peer_row(
    conn: &Connection,
    branch: &str,
    row: &PeerRow,
) -> CoreResult<Result<(), Refused>> {
    if !crate::sync_pull::SYNCED_TYPES.contains(&row.ty.as_str()) {
        return Ok(Err(Refused::UnknownType));
    }
    if row.seq <= 0
        || row.id.is_empty()
        || row.id.len() > MAX_KEY_BYTES
        || row.data.len() > MAX_ITEM_BYTES
    {
        return Ok(Err(Refused::Malformed));
    }
    let Ok(v) = serde_json::from_str::<Value>(&row.data) else {
        return Ok(Err(Refused::Malformed));
    };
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
            let till_branch: Option<String> = conn
                .query_row(
                    "SELECT branch_id FROM ledger_tills WHERE id=?1",
                    [till],
                    |r| r.get(0),
                )
                .optional()?;
            if till_branch.is_some_and(|b| b != branch) {
                return Ok(Err(Refused::ForeignBranch));
            }
        }
        let Some(key) = crate::ledger::key_of(&row.ty, &v) else {
            return Ok(Err(Refused::Malformed));
        };
        let key = crate::ledger::resolve_key(conn, &row.ty, &v, &key)?;
        if crate::ledger::is_protected(conn, &row.ty, &key)? {
            return Ok(Err(Refused::Protected));
        }
        if let Some(m) = crate::ledger::stored_meta(conn, &row.ty, &key)? {
            // This device's own row, before the server answered, or after it
            // acknowledged it and before the feed shows it: its truth.
            if m.srv_seq == 0 && (m.origin == "local" || m.acked) {
                return Ok(Err(Refused::Protected));
            }
            let effective = match m.origin.as_str() {
                "peer" => m.peer_seq.unwrap_or(0).max(m.srv_seq),
                _ => m.srv_seq,
            };
            if row.seq <= effective {
                return Ok(Err(Refused::NotNewer));
            }
        }
        let cloud =
            crate::ledger::stored(conn, &row.ty, &key)?.and_then(|p| match p.origin.as_str() {
                "server" => Some(p.raw),
                _ => p.srv_raw,
            });
        crate::ledger::write_row(
            conn,
            &row.ty,
            &key,
            &v,
            crate::ledger::Origin::Peer(row.seq),
            cloud.as_ref(),
        )?;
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
    let local: Option<(i64, Option<i64>, String)> = conn
        .query_row(
            "SELECT seq, peer_seq, data FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3",
            params![branch, row.ty, row.id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .optional()?;
    if let Some((seq, peer_seq, _)) = &local {
        let effective = if *seq > 0 {
            *seq
        } else {
            peer_seq.unwrap_or(0)
        };
        if row.seq <= effective {
            return Ok(Err(Refused::NotNewer));
        }
    }
    let tomb: Option<i64> = conn
        .query_row(
            "SELECT seq FROM sync_tombstones WHERE branch_id=?1 AND type=?2 AND id=?3",
            params![branch, row.ty, row.id],
            |r| r.get(0),
        )
        .optional()?;
    if tomb.is_some_and(|t| t >= row.seq) {
        return Ok(Err(Refused::NotNewer));
    }
    let local_v: Option<Value> = local.and_then(|(_, _, d)| serde_json::from_str(&d).ok());
    // A row only the cloud may grant spreads only when everything it changes
    // takes something away (coordinator, round 2). One this device never
    // held grants by existing.
    if PEER_REFUSED_TYPES.contains(&row.ty.as_str())
        && !local_v.as_ref().is_some_and(|l| restrictive_only(l, &v))
    {
        return Ok(Err(Refused::CloudOnly));
    }
    let mut data = v;
    if let Some(o) = data.as_object_mut() {
        let mine = |f: &str| local_v.as_ref().and_then(|l| l.get(f)).cloned();
        for (_, f) in PEER_STRIPPED_FIELDS.iter().filter(|(ty, _)| *ty == row.ty) {
            o.remove(*f);
            // Never the peer's balance: the one this device holds stays.
            if let Some(mine) = mine(f) {
                o.insert((*f).to_string(), mine);
            }
        }
        // Never a peer's phone or notes, whatever its release: a peer of this
        // release sends none (left out means unknown here, never empty), and
        // an old peer's are only its copy. The ones this device holds stay;
        // with none, the row is kept without them until this device's own
        // cloud pull brings them (a cloud write always wins over seq 0).
        for (_, f, blank) in PEER_PRIVATE_FIELDS
            .iter()
            .filter(|(ty, _, _)| *ty == row.ty)
        {
            o.remove(*f);
            match mine(f) {
                Some(mine) => {
                    o.insert((*f).to_string(), mine);
                }
                None if *blank == Blank::Empty => {
                    o.insert((*f).to_string(), Value::String(String::new()));
                }
                None => {}
            }
        }
    }
    conn.execute(
        "INSERT INTO sync_rows(type, id, branch_id, seq, data, peer_seq) VALUES(?1,?2,?3,0,?4,?5)
         ON CONFLICT(branch_id,type,id) DO UPDATE SET
           srv_seq = CASE WHEN sync_rows.seq > 0 THEN sync_rows.seq ELSE sync_rows.srv_seq END,
           srv_data = CASE WHEN sync_rows.seq > 0 THEN sync_rows.data ELSE sync_rows.srv_data END,
           seq=0, data=excluded.data, peer_seq=excluded.peer_seq",
        params![row.ty, row.id, branch, data.to_string(), row.seq],
    )?;
    Ok(Ok(()))
}

/// Fields a cloud-only row may change over the LAN, and only from `true` to
/// `false`: an item or option sold out, a teller, method, discount or deal
/// switched off (coordinator, review round 2).
const TOWARD_FALSE: &[&str] = &["is_active", "is_available", "available", "active"];
/// ... only from `false` to `true`: a device out of its plan.
const TOWARD_TRUE: &[&str] = &["plan_inactive"];
/// The channel switches inside a deal's or combo's `sell` (`pos`, `qr`, …).
const CHANNEL_SWITCHES: &str = "sell";
/// A payment-method list: a method taken off is restrictive, one added grants.
const SUBSET_ONLY: &[&str] = &["payment_method_ids"];
/// Bookkeeping that changes with every version of a row.
const BOOKKEEPING: &[&str] = &["updated_at"];

/// Does a peer's version of a cloud-only row change only restrictive fields,
/// each toward restrictive? Prices, discount values, permissions and every
/// other field must equal this device's copy.
pub(crate) fn restrictive_only(mine: &Value, theirs: &Value) -> bool {
    fn walk(key: Option<&str>, parent: Option<&str>, a: &Value, b: &Value) -> bool {
        if a == b {
            return true;
        }
        let named = |list: &[&str]| key.is_some_and(|k| list.contains(&k));
        match (a, b) {
            (Value::Object(x), Value::Object(y)) => {
                x.len() == y.len()
                    && x.iter()
                        .all(|(k, av)| y.get(k).is_some_and(|bv| walk(Some(k), key, av, bv)))
            }
            (Value::Bool(true), Value::Bool(false)) => {
                named(TOWARD_FALSE) || parent == Some(CHANNEL_SWITCHES)
            }
            (Value::Bool(false), Value::Bool(true)) => named(TOWARD_TRUE),
            (Value::Array(x), Value::Array(y)) if named(SUBSET_ONLY) => {
                y.iter().all(|v| x.contains(v))
            }
            (Value::Array(x), Value::Array(y)) => {
                x.len() == y.len() && x.iter().zip(y).all(|(av, bv)| walk(None, key, av, bv))
            }
            _ => named(BOOKKEEPING),
        }
    }
    walk(None, None, mine, theirs)
}

/// Apply one peer tombstone (never over a newer or held row).
pub(crate) fn apply_peer_tombstone(
    conn: &Connection,
    branch: &str,
    t: &Tombstone,
) -> CoreResult<Result<bool, Refused>> {
    if !crate::sync_pull::SYNCED_TYPES.contains(&t.ty.as_str()) {
        return Ok(Err(Refused::UnknownType));
    }
    if t.seq <= 0 || t.id.len() > MAX_KEY_BYTES {
        return Ok(Err(Refused::Malformed));
    }
    // A removal takes something away, so it spreads (round 2), except where
    // the row's absence grants (review S8: the forged DELETE).
    if PEER_TOMB_REFUSED.contains(&t.ty.as_str()) {
        return Ok(Err(Refused::CloudOnly));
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
        return Ok(Err(Refused::Protected));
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
            let effective = if origin == "peer" {
                peer.unwrap_or(0).max(srv)
            } else {
                srv
            };
            if origin != "local"
                && effective < t.seq
                && !crate::ledger::is_protected(conn, &t.ty, &key)?
            {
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
                changed = conn.execute(
                    "DELETE FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3",
                    params![branch, t.ty, t.id],
                )? > 0;
            }
        }
    }
    conn.execute(
        "INSERT INTO sync_tombstones(branch_id, type, id, seq, peer, recorded_at) VALUES(?1,?2,?3,?4,1,?5)
         ON CONFLICT(branch_id,type,id) DO UPDATE SET seq=MAX(seq, excluded.seq)",
        params![branch, t.ty, t.id, t.seq, crate::ledger::now_ms()],
    )?;
    Ok(Ok(changed))
}

/// A delete the CLOUD feed applied (kept for peers).
pub(crate) fn record_tombstone(
    conn: &Connection,
    branch: &str,
    ty: &str,
    id: &str,
    seq: i64,
) -> CoreResult<()> {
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
    // A peer's copy of a row the server confirmed here: the server's version
    // comes back (review round 2, B2), never a hole.
    let mut n = conn.execute(
        "UPDATE sync_rows SET seq=srv_seq, data=srv_data, peer_seq=NULL, srv_seq=NULL, srv_data=NULL
          WHERE branch_id=?1 AND seq=0 AND peer_seq IS NOT NULL AND srv_seq IS NOT NULL AND srv_data IS NOT NULL
            AND (peer_seq <= ?2 OR peer_seq > ?3)
            AND NOT EXISTS (SELECT 1 FROM outbox x WHERE x.entity_type=sync_rows.type AND x.entity_id=sync_rows.id
                              AND x.status IN ('pending','inflight','dead'))",
        params![branch, cursor, forged],
    )? as u32;
    n += conn.execute(
        "DELETE FROM sync_rows WHERE branch_id=?1 AND seq=0 AND peer_seq IS NOT NULL AND (peer_seq <= ?2 OR peer_seq > ?3)
           AND NOT EXISTS (SELECT 1 FROM outbox x WHERE x.entity_type=sync_rows.type AND x.entity_id=sync_rows.id
                             AND x.status IN ('pending','inflight','dead'))",
        params![branch, cursor, forged],
    )? as u32;
    for (table, kcol, ty, branch_filter) in [
        ("ledger_orders", "okey", "order", "branch_id=?1"),
        (
            "ledger_cash",
            "ckey",
            "cash_movement",
            "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)",
        ),
        (
            "ledger_refunds",
            "rkey",
            "refund",
            "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)",
        ),
        (
            "ledger_method_payouts",
            "pkey",
            "method_payout",
            "till_id IN (SELECT id FROM ledger_tills WHERE branch_id=?1)",
        ),
        ("ledger_tills", "id", "till", "branch_id=?1"),
    ] {
        let unconfirmed = format!(
            "{branch_filter} AND origin='peer' AND (peer_seq <= ?2 OR peer_seq > ?3)
               AND NOT EXISTS (SELECT 1 FROM outbox x WHERE x.entity_type='{ty}' AND x.entity_id={table}.{kcol}
                                 AND x.status IN ('pending','inflight','dead'))"
        );
        let held: Vec<(String, String, i64)> = conn
            .prepare(&format!("SELECT {kcol}, srv_raw, srv_seq FROM {table} WHERE srv_raw IS NOT NULL AND {unconfirmed}"))?
            .query_map(params![branch, cursor, forged], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
            .collect::<Result<_, _>>()?;
        for (key, raw, seq) in held {
            let Ok(server) = serde_json::from_str::<Value>(&raw) else {
                continue;
            };
            crate::ledger::write_row(
                conn,
                ty,
                &key,
                &server,
                crate::ledger::Origin::Feed(seq),
                None,
            )?;
            n += 1;
        }
        n += conn.execute(
            &format!("DELETE FROM {table} WHERE srv_raw IS NULL AND {unconfirmed}"),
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
pub(crate) fn handle(
    store: &Store,
    branch: &str,
    body: &SyncBody,
    now_ms: i64,
) -> CoreResult<Outcome> {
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
                // After a range ended short of a held row, not again until the
                // backoff is over (round 3).
                let retry_at = kv_get(tx, &format!("{K_RETRY}{branch}"))?
                    .and_then(|v| v.split_once(':').and_then(|(at, _)| at.parse::<i64>().ok()))
                    .unwrap_or(0);
                if *theirs > ours && now_ms >= retry_at {
                    let asked_key = format!("{K_ASKED}{branch}");
                    let asked = kv_get(tx, &asked_key)?.and_then(|v| v.parse::<i64>().ok()).unwrap_or(0);
                    if *theirs > asked {
                        kv_set(tx, &asked_key, &theirs.to_string())?;
                    }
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
                // The lowest seq held back for a reason that can change: this
                // device is not complete through it (review round 2, B2). A row
                // refused by rule is skipped past (round 3).
                let mut hole: Option<i64> = None;
                let mut note = |seq: i64| hole = Some(hole.map_or(seq, |h| h.min(seq)));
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
                        Err(why) => {
                            out.refused += 1;
                            if why != Refused::NotNewer && !refused_by_rule(why) {
                                note(r.seq);
                            }
                        }
                    }
                }
                for t in tombstones {
                    if t.seq <= *since || t.seq > *until {
                        out.refused += 1;
                        continue;
                    }
                    match apply_peer_tombstone(tx, branch, t)? {
                        Ok(true) => {
                            out.rows_applied += 1;
                            seen_tables.insert(crate::changes::table_for_sync_type(&t.ty));
                        }
                        Ok(false) => {}
                        Err(why) => {
                            out.refused += 1;
                            if why != Refused::NotNewer && !refused_by_rule(why) {
                                note(t.seq);
                            }
                        }
                    }
                }
                touched.extend(seen_tables);
                // The range's hole so far, across its pages.
                let hole_key = format!("{K_HOLE}{branch}");
                let earlier: Option<i64> = tx
                    .query_row("SELECT v FROM kv WHERE k=?1", [&hole_key], |r| r.get::<_, String>(0))
                    .optional()?
                    .and_then(|v| v.split_once(':').and_then(|(f, h)| (f.parse() == Ok(*from)).then(|| h.parse().ok()).flatten()));
                let hole = match (earlier, hole) {
                    (Some(a), Some(b)) => Some(a.min(b)),
                    (a, b) => a.or(b),
                };
                if *done {
                    tx.execute("DELETE FROM kv WHERE k=?1", [&hole_key])?;
                    // A range delivered in full, starting inside what we already
                    // held completely, extends it, up to the first row held back,
                    // and never past what a peer advertised (round 3).
                    let ours = complete_through(tx, branch)?;
                    let asked = kv_get(tx, &format!("{K_ASKED}{branch}"))?.and_then(|v| v.parse::<i64>().ok()).unwrap_or(0);
                    let reach = hole.map_or(*until, |h| (h - 1).min(*until)).min(asked);
                    if *from <= ours && reach > ours {
                        kv_set(tx, &format!("{K_COMPLETE}{branch}"), &reach.to_string())?;
                    }
                    let retry_key = format!("{K_RETRY}{branch}");
                    if hole.is_some() {
                        let tries = kv_get(tx, &retry_key)?
                            .and_then(|v| v.split_once(':').and_then(|(_, n)| n.parse::<u32>().ok()))
                            .unwrap_or(0);
                        let wait = RETRY_BASE_MS.saturating_mul(1i64 << tries.min(16)).min(RETRY_MAX_MS);
                        kv_set(tx, &retry_key, &format!("{}:{}", now_ms.saturating_add(wait), tries + 1))?;
                    } else {
                        tx.execute("DELETE FROM kv WHERE k=?1", [&retry_key])?;
                    }
                } else {
                    if let Some(h) = hole {
                        tx.execute(
                            "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                             ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                            params![hole_key, format!("{from}:{h}"), madar_time::OffsetDateTime::now_utc().rfc3339()],
                        )?;
                    }
                    if *next_since > *since && *next_since < *until {
                        out.replies.push(SyncBody::RowsWant { from: *from, since: *next_since, until: *until });
                    }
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
    if e.replay_op
        .as_ref()
        .is_some_and(|r| r.len() > MAX_ITEM_BYTES)
    {
        return false;
    }
    // A write's identity is DERIVED from its envelope: a peer cannot file an op
    // under another op's key (which would suppress the real one here).
    match &e.replay_op {
        Some(r) => {
            serde_json::from_str::<Value>(r)
                .ok()
                .and_then(|v| op_key(&v))
                .as_deref()
                == Some(e.key.as_str())
        }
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
        assert_eq!(
            rows.iter().map(|r| r.ty.as_str()).collect::<Vec<_>>(),
            vec!["customer"]
        );

        caught_up
            .with_conn(|c| {
                for r in &rows {
                    assert_eq!(apply_peer_row(c, "B", r)?, Ok(()));
                }
                Ok(())
            })
            .unwrap();
        let held = crate::sync_pull::rows_of_type(&caught_up, "B", "customer");
        // …without the phone (privacy step, 2026-12-28: the till's own cloud
        // pull brings it, `lan_privacy_tests`), and it is FOUND there by name.
        let mut mona_on_the_lan = mona.clone();
        mona_on_the_lan.as_object_mut().unwrap().remove("phone");
        mona_on_the_lan.as_object_mut().unwrap().remove("phone_key");
        assert_eq!(held, vec![mona_on_the_lan]);
        assert_eq!(crate::customers::search_rows(&held, "Mona").len(), 1);

        // The customer erased (or merged away) upstream leaves the peer too.
        let gone = Tombstone {
            ty: "customer".into(),
            id: "c-1".into(),
            seq: 9,
        };
        assert_eq!(
            caught_up
                .with_conn(|c| apply_peer_tombstone(c, "B", &gone))
                .unwrap(),
            Ok(true)
        );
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
        let data =
            serde_json::json!({"id": id, "name": id, "role": "teller", "permissions": perms})
                .to_string();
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
                let mut st =
                    c.prepare("SELECT author, cell, reason FROM lan_authz_flags ORDER BY author")?;
                let v = st
                    .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok(v)
            })
            .unwrap()
    }

    #[test]
    fn a_void_by_someone_without_the_grant_is_kept_and_flagged() {
        let store = Store::open("").unwrap();
        teller(&store, "sara", &["orders:create"]);
        teller(&store, "mona", &["orders:create", "orders:delete"]);
        let void = |by: &str| serde_json::json!({"id": format!("o-{by}"), "status": "voided", "voided_by": by, "teller_id": by});
        store
            .with_conn(|c| {
                flag_unauthorized_author(c, "B", crate::ledger::T_ORDER, "o-sara", &void("sara"))?;
                flag_unauthorized_author(c, "B", crate::ledger::T_ORDER, "o-mona", &void("mona"))?;
                flag_unauthorized_author(
                    c,
                    "B",
                    crate::ledger::T_REFUND,
                    "r1",
                    &serde_json::json!({"id": "r1", "issued_by": "ghost"}),
                )?;
                Ok(())
            })
            .unwrap();
        assert_eq!(
            flags(&store),
            vec![
                (
                    "ghost".into(),
                    "refunds:create".into(),
                    "unknown_author".into()
                ),
                ("sara".into(), "orders:delete".into(), "not_granted".into()),
            ]
        );
    }

    #[test]
    fn no_staff_rows_means_no_basis_to_flag() {
        let store = Store::open("").unwrap();
        store
            .with_conn(|c| {
                flag_unauthorized_author(
                    c,
                    "B",
                    crate::ledger::T_CASH,
                    "c1",
                    &serde_json::json!({"id": "c1", "moved_by": "x"}),
                )
            })
            .unwrap();
        assert!(flags(&store).is_empty());
    }
}

#[cfg(test)]
mod sweep_kitchen_tests {
    //! Sweep 2026-12 (T6): one age rule for every LAN intake (CORE-W2-1,
    //! CORE-U1) and what a peer may hand over (CORE-U3).
    use super::*;

    /// Does this build sync `ty`? The separate edition has fewer types (no
    /// kitchen tickets, deliveries or deals); what it has obeys the same rules.
    fn synced(ty: &str) -> bool {
        crate::sync_pull::SYNCED_TYPES.contains(&ty)
    }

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
        assert_eq!(
            exchange(&a, &b, later),
            0,
            "B's copy is refused: it is older than the window"
        );
        assert!(!a.with_conn(|c| log_has(c, "m-1")).unwrap());
    }

    /// An event is aged by when it was SENT, on every device, so a copy that
    /// arrived late (catch-up a day after) is not kept a day longer.
    #[test]
    fn an_event_is_aged_by_when_it_was_sent_not_when_it_arrived() {
        let s = Store::open("").unwrap();
        s.with_conn(|c| log_insert(c, "B", &fire("late", T0), T0 + 30 * 3_600_000))
            .unwrap();
        s.with_conn(|c| prune(c, T0 + LOG_WINDOW_MS + 3_600_000 + 1))
            .unwrap();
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
                assert!(
                    madar_sync::ALL_TYPES.contains(ty),
                    "{ty} is a real synced type"
                );
                let why = if synced(ty) {
                    Refused::CloudOnly
                } else {
                    Refused::UnknownType
                };
                assert_eq!(apply_peer_row(c, "B", &row(ty, "x"))?, Err(why), "{ty}");
            }
            for ty in [
                "category",
                "open_ticket",
                "kitchen_ticket",
                "booking",
                "floor_table",
                "customer",
            ] {
                let takes = if synced(ty) {
                    Ok(())
                } else {
                    Err(Refused::UnknownType)
                };
                assert_eq!(apply_peer_row(c, "B", &row(ty, "y"))?, takes, "{ty}");
            }
            Ok(())
        })
        .unwrap();
        // Review S9 (coordinator): prices and the money rules come from the
        // server only (the price-bearing menu rows too).
        for ty in [
            "teller",
            "device",
            "branch_settings",
            "payment_method",
            "payment_availability",
            "discount",
            "deal_rule",
            "menu_item",
            "addon_item",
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
        c.execute(
            "DELETE FROM lan_log WHERE received_at_ms < ?1",
            [now - LOG_WINDOW_MS],
        )
        .unwrap();
    }

    fn offered_keys(frames: &[SyncBody]) -> Vec<String> {
        frames
            .iter()
            .filter_map(|f| match f {
                SyncBody::Offer { entries } => {
                    Some(entries.iter().map(|e| e.key.clone()).collect::<Vec<_>>())
                }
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
        let want = SyncBody::Want {
            keys: vec!["m-aged".into()],
        };
        assert!(
            offered_keys(&handle(&new, "B", &want, now).unwrap().replies).is_empty(),
            "never offered once aged"
        );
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
        old.with_conn(|c| log_insert(c, "B", &e, T0 + 5 * 3_600_000))
            .unwrap();
        let now = T0 + LOG_WINDOW_MS + 30 * 60_000;
        new.with_conn(|c| prune(c, now)).unwrap();
        old.with_conn(|c| {
            old_prune(c, now);
            Ok(())
        })
        .unwrap();
        assert!(
            old.with_conn(|c| log_has(c, "m-late")).unwrap(),
            "the old device still holds it"
        );
        assert!(
            !new.with_conn(|c| log_has(c, "m-late")).unwrap(),
            "the new device let it go at the same window"
        );
        // The old device offers it (its code has no age check).
        let offer = SyncBody::Offer {
            entries: vec![e.clone()],
        };
        let out = handle(&new, "B", &offer, now).unwrap();
        assert!(out.accepted.is_empty(), "refused: older than the window");
        // Next digest: the new device does not ask for it again…
        let old_have = SyncBody::Have {
            buckets: (0..BUCKETS as u8).collect(),
            keys: old
                .with_conn(|c| keys_in_buckets(c, "B", &(0..BUCKETS).collect()))
                .unwrap(),
        };
        let replies = handle(&new, "B", &old_have, now).unwrap().replies;
        assert!(
            !replies.iter().any(
                |r| matches!(r, SyncBody::Want { keys } if keys.iter().any(|k| k == "m-late"))
            ),
            "not wanted again: {replies:?}"
        );
        assert!(offered_keys(&replies).is_empty());
        // …and the two digests agree, so the exchange stops.
        assert_eq!(
            new.with_conn(|c| digest(c, "B")).unwrap(),
            old.with_conn(|c| digest(c, "B")).unwrap()
        );
    }

    /// S8, refined in review round 2: a removal is restrictive (a teller, a
    /// method, a discount or an item gone), so it spreads; but a peer may not
    /// remove a row whose absence GRANTS: a branch's payment-method list (no
    /// list is every method) or the branch settings.
    #[test]
    fn a_peer_tombstone_cannot_remove_a_row_whose_removal_grants() {
        let s = Store::open("").unwrap();
        s.with_conn(|c| {
            for ty in PEER_TOMB_REFUSED {
                assert!(PEER_REFUSED_TYPES.contains(ty), "{ty}");
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES ('B', ?1, 'r1', 5, '{\"id\":\"r1\"}')",
                    [ty],
                )?;
                let t = Tombstone { ty: ty.to_string(), id: "r1".into(), seq: 1_000_000_000 };
                assert!(apply_peer_tombstone(c, "B", &t)?.is_err(), "{ty}");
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
            data: serde_json::json!({ "id": "c-9", "name": "Omar", "points_balance": 99999, "visits_balance": 500,
                "track_balances": [{ "balance": 40 }] })
                .to_string(),
        };
        s.with_conn(|c| {
            assert_eq!(apply_peer_row(c, "B", &row)?, Ok(()));
            Ok(())
        })
        .unwrap();
        let held = crate::sync_pull::rows_of_type(&s, "B", "customer");
        assert_eq!(held[0]["name"], "Omar");
        assert!(
            held[0]["points_balance"].is_null()
                && held[0]["visits_balance"].is_null()
                && held[0]["track_balances"].is_null(),
            "{held:?}"
        );
    }

    // ── Review round 2 ───────────────────────────────────────────────────────

    fn cloud_row(c: &Connection, ty: &str, id: &str, seq: i64, v: Value) {
        c.execute(
            "INSERT OR REPLACE INTO sync_rows (branch_id, type, id, seq, data) VALUES ('B', ?1, ?2, ?3, ?4)",
            params![ty, id, seq, v.to_string()],
        )
        .unwrap();
    }

    fn peer_row(ty: &str, id: &str, seq: i64, v: Value) -> PeerRow {
        PeerRow {
            ty: ty.into(),
            id: id.into(),
            seq,
            data: v.to_string(),
        }
    }

    /// `(seq, data)` as this device holds the row.
    fn held(c: &Connection, ty: &str, id: &str) -> Option<(i64, Value)> {
        c.query_row(
            "SELECT seq, data FROM sync_rows WHERE branch_id='B' AND type=?1 AND id=?2",
            params![ty, id],
            |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    serde_json::from_str(&r.get::<_, String>(1)?).unwrap(),
                ))
            },
        )
        .optional()
        .unwrap()
    }

    fn set_cursor(c: &Connection, n: i64) {
        c.execute(
            "INSERT OR REPLACE INTO kv(k, v, updated_at) VALUES(?1, ?2, '')",
            params![format!("{}B", crate::sync_pull::K_NEXT), n.to_string()],
        )
        .unwrap();
    }

    fn order(okey: &str, status: &str, total: i64) -> Value {
        serde_json::json!({
            "id": format!("srv-{okey}"), "idempotency_key": okey, "branch_id": "B", "till_id": "till-1",
            "status": status, "total_amount": total, "payment_method": "cash", "teller_id": "t-1",
            "created_at": "2026-12-12T10:00:00Z"
        })
    }

    /// The order as this device holds it: `(raw.status, srv_seq, origin)`.
    fn held_order(c: &Connection, okey: &str) -> (String, i64, String) {
        c.query_row(
            "SELECT raw, srv_seq, origin FROM ledger_orders WHERE okey=?1",
            [okey],
            |r| {
                let raw: Value = serde_json::from_str(&r.get::<_, String>(0)?).unwrap();
                Ok((
                    raw["status"].as_str().unwrap_or("").to_string(),
                    r.get(1)?,
                    r.get(2)?,
                ))
            },
        )
        .unwrap()
    }

    /// The giver's digest reaches the asker, and the two answer each other
    /// until nothing is left (the direction a device that is behind learns in).
    fn catch_up(asker: &Store, giver: &Store, now: i64) {
        let digest = giver.with_conn(|c| digest(c, "B")).unwrap();
        let mut to_giver: Vec<SyncBody> = handle(asker, "B", &digest, now).unwrap().replies;
        for _ in 0..16 {
            let mut to_asker = Vec::new();
            for f in to_giver.drain(..) {
                to_asker.extend(handle(giver, "B", &f, now).unwrap().replies);
            }
            for f in to_asker {
                to_giver.extend(handle(asker, "B", &f, now).unwrap().replies);
            }
            if to_giver.is_empty() {
                break;
            }
        }
    }

    /// B2: a device that is behind holds older cloud versions of most rows a
    /// peer hands over, and round 1 refused every one of them. A peer's newer
    /// version replaces it again (unconfirmed), and a pull that passes it
    /// without confirming it puts the server's version back.
    #[test]
    fn a_peers_newer_cloud_version_updates_a_row_this_device_holds() {
        let s = Store::open("").unwrap();
        let types = [
            "open_ticket",
            "floor_table",
            "table_occupancy",
            "kitchen_ticket",
            "booking",
            "delivery",
        ]
        .into_iter()
        .filter(|ty| synced(ty))
        .collect::<Vec<_>>();
        s.with_conn(|c| {
            for ty in types.iter().copied() {
                cloud_row(
                    c,
                    ty,
                    "r1",
                    50,
                    serde_json::json!({ "id": "r1", "v": "old" }),
                );
                let newer = peer_row(ty, "r1", 80, serde_json::json!({ "id": "r1", "v": "new" }));
                assert_eq!(apply_peer_row(c, "B", &newer)?, Ok(()), "{ty}");
                assert_eq!(held(c, ty, "r1").unwrap().1["v"], "new", "{ty}");
                // The same copy again is not newer.
                assert_eq!(
                    apply_peer_row(c, "B", &newer)?,
                    Err(Refused::NotNewer),
                    "{ty}"
                );
            }
            // The pull went past seq 80 and did not bring it: the server's back.
            purge_unconfirmed(c, "B", 100)?;
            for ty in types.iter().copied() {
                assert_eq!(
                    held(c, ty, "r1"),
                    Some((50, serde_json::json!({ "id": "r1", "v": "old" }))),
                    "{ty}"
                );
            }
            Ok(())
        })
        .unwrap();
    }

    /// B2 with S10 kept: a forged seq over a server-confirmed row is taken
    /// as unconfirmed, and the caught-up pull's purge restores the server's
    /// version (never deletes it), through any number of peer copies.
    #[test]
    fn a_forged_peer_version_of_a_cloud_row_is_rolled_back_by_the_next_pull() {
        let s = Store::open("").unwrap();
        s.with_conn(|c| {
            cloud_row(
                c,
                "open_ticket",
                "t1",
                50,
                serde_json::json!({ "id": "t1", "v": "cloud" }),
            );
            let copy = |seq: i64, v: &str| {
                peer_row(
                    "open_ticket",
                    "t1",
                    seq,
                    serde_json::json!({ "id": "t1", "v": v }),
                )
            };
            assert_eq!(apply_peer_row(c, "B", &copy(70, "peer"))?, Ok(()));
            assert_eq!(
                apply_peer_row(c, "B", &copy(1_000_000_000, "forged"))?,
                Ok(())
            );
            assert_eq!(held(c, "open_ticket", "t1").unwrap().1["v"], "forged");
            // A pull that caught up to 60: the forged one is far past the feed.
            purge_unconfirmed(c, "B", 60)?;
            assert_eq!(
                held(c, "open_ticket", "t1"),
                Some((50, serde_json::json!({ "id": "t1", "v": "cloud" })))
            );
            // A feed row confirms a peer copy the usual way.
            assert_eq!(apply_peer_row(c, "B", &copy(80, "peer"))?, Ok(()));
            crate::sync_pull::upsert_row(
                c,
                "B",
                "open_ticket",
                "t1",
                80,
                &serde_json::json!({ "id": "t1", "v": "peer" }),
                false,
            )?;
            purge_unconfirmed(c, "B", 100)?;
            assert_eq!(
                held(c, "open_ticket", "t1"),
                Some((80, serde_json::json!({ "id": "t1", "v": "peer" })))
            );
            Ok(())
        })
        .unwrap();
    }

    /// B2, the ledger: a sale voided on the till that has the internet reaches
    /// a LAN-only till that holds the sale from the cloud; an unconfirmed void
    /// is rolled back to the server's sale by the next pull, and a refund the
    /// device never saw lands.
    #[test]
    fn a_peers_void_of_a_sale_this_device_holds_from_the_cloud_lands() {
        let s = Store::open("").unwrap();
        s.with_conn(|c| {
            crate::ledger::write_row(c, crate::ledger::T_ORDER, "o-1", &order("o-1", "completed", 5_000), crate::ledger::Origin::Feed(50), None)?;
            let void = peer_row("order", "srv-o-1", 80, order("o-1", "voided", 5_000));
            assert_eq!(apply_peer_row(c, "B", &void)?, Ok(()));
            assert_eq!(held_order(c, "o-1"), ("voided".into(), 50, "peer".into()));
            assert_eq!(apply_peer_row(c, "B", &void)?, Err(Refused::NotNewer));
            let refund = peer_row(
                "refund",
                "srv-r-1",
                81,
                serde_json::json!({ "id": "srv-r-1", "client_ref": "r-1", "order_id": "srv-o-1", "till_id": "till-1",
                                    "amount": 1_000, "method": "cash", "issued_at": "2026-12-12T10:05:00Z" }),
            );
            assert_eq!(apply_peer_row(c, "B", &refund)?, Ok(()));
            // A forged void far past the feed is rolled back to the sale.
            let forged = peer_row("order", "srv-o-1", 1_000_000_000, order("o-1", "voided", 0));
            assert_eq!(apply_peer_row(c, "B", &forged)?, Ok(()));
            purge_unconfirmed(c, "B", 60)?;
            assert_eq!(held_order(c, "o-1"), ("completed".into(), 50, "server".into()));
            Ok(())
        })
        .unwrap();
    }

    /// B2 (scenario 1 and 2): till A has the internet and pulled the last
    /// hour; this tablet slept through it, or never had the internet, and
    /// already held the older versions. One catch-up brings every bill,
    /// table, ticket (a closed one leaves), void, refund, booking and
    /// delivery up to date, and the tablet is complete through A's horizon.
    #[test]
    fn a_device_that_is_behind_catches_up_on_rows_it_already_holds() {
        let (tablet, till_a) = (Store::open("").unwrap(), Store::open("").unwrap());
        let rows = [
            ("open_ticket", "bill-5"),
            ("floor_table", "table-5"),
            ("table_occupancy", "occ-5"),
            ("kitchen_ticket", "kt-1"),
            ("booking", "bk-1"),
            ("delivery", "dl-1"),
        ]
        .into_iter()
        .filter(|(ty, _)| synced(ty))
        .collect::<Vec<_>>();
        // A row the giver has since removed: a closed kitchen ticket, or a
        // table taken off the plan where the build has no kitchen.
        let gone = if synced("kitchen_ticket") {
            "kitchen_ticket"
        } else {
            "floor_table"
        };
        tablet
            .with_conn(|c| {
                for (n, (ty, id)) in rows.iter().enumerate() {
                    cloud_row(
                        c,
                        ty,
                        id,
                        10 + n as i64,
                        serde_json::json!({ "id": id, "v": "an hour ago" }),
                    );
                }
                cloud_row(
                    c,
                    gone,
                    "kt-done",
                    17,
                    serde_json::json!({ "id": "kt-done" }),
                );
                crate::ledger::write_row(
                    c,
                    crate::ledger::T_ORDER,
                    "o-1",
                    &order("o-1", "completed", 5_000),
                    crate::ledger::Origin::Feed(18),
                    None,
                )?;
                set_cursor(c, 20);
                Ok(())
            })
            .unwrap();
        till_a
            .with_conn(|c| {
                for (n, (ty, id)) in rows.iter().enumerate() {
                    cloud_row(c, ty, id, 30 + n as i64, serde_json::json!({ "id": id, "v": "now" }));
                }
                crate::ledger::write_row(c, crate::ledger::T_ORDER, "o-1", &order("o-1", "voided", 5_000), crate::ledger::Origin::Feed(37), None)?;
                crate::ledger::write_row(
                    c,
                    crate::ledger::T_TILL,
                    "till-1",
                    &serde_json::json!({ "id": "till-1", "branch_id": "B", "teller_id": "t-1", "status": "open",
                                         "opening_cash": 0, "opened_at": "2026-12-12T08:00:00Z" }),
                    crate::ledger::Origin::Feed(36),
                    None,
                )?;
                crate::ledger::write_row(
                    c,
                    crate::ledger::T_REFUND,
                    "r-1",
                    &serde_json::json!({ "id": "srv-r-1", "client_ref": "r-1", "order_id": "srv-o-2", "till_id": "till-1",
                                         "amount": 1_000, "method": "cash", "issued_at": "2026-12-12T10:05:00Z" }),
                    crate::ledger::Origin::Feed(38),
                    None,
                )?;
                c.execute(
                    "INSERT INTO sync_tombstones(branch_id, type, id, seq, peer, recorded_at) VALUES('B',?1,'kt-done',39,0,0)",
                    [gone],
                )?;
                set_cursor(c, 40);
                Ok(())
            })
            .unwrap();
        catch_up(&tablet, &till_a, T0);
        tablet
            .with_conn(|c| {
                for (ty, id) in rows {
                    assert_eq!(held(c, ty, id).unwrap().1["v"], "now", "{ty}");
                }
                assert!(
                    held(c, gone, "kt-done").is_none(),
                    "the closed ticket left the board"
                );
                assert_eq!(
                    held_order(c, "o-1").0,
                    "voided",
                    "the void reached the tablet's till figures"
                );
                let refunds: i64 = c.query_row(
                    "SELECT COUNT(*) FROM ledger_refunds WHERE rkey='r-1'",
                    [],
                    |r| r.get(0),
                )?;
                assert_eq!(refunds, 1, "the refund landed");
                assert_eq!(complete_through(c, "B")?, 40);
                Ok(())
            })
            .unwrap();
    }

    /// Round 3: a row refused BY RULE (here a price change only the cloud may
    /// make) is final for this device until its own pull, so it is skipped
    /// past: re-asking for it every 10 s cost a full re-send of the range.
    /// A row held for a reason that can change (this device's own queued op)
    /// still keeps the device from claiming it, and is asked for again with a
    /// backoff, not at every digest.
    #[test]
    fn a_row_refused_by_rule_is_skipped_past_and_a_held_one_is_re_asked_with_backoff() {
        let (tablet, till_a) = (Store::open("").unwrap(), Store::open("").unwrap());
        let latte = |price: i64| serde_json::json!({ "id": "m1", "sizes": [{ "id": "s1", "price": price, "is_available": true }] });
        tablet
            .with_conn(|c| {
                cloud_row(c, "menu_item", "m1", 2, latte(5_000));
                Ok(())
            })
            .unwrap();
        till_a
            .with_conn(|c| {
                cloud_row(c, "open_ticket", "t1", 1, serde_json::json!({ "id": "t1" }));
                cloud_row(c, "menu_item", "m1", 3, latte(4_000));
                cloud_row(c, "open_ticket", "t2", 4, serde_json::json!({ "id": "t2" }));
                cloud_row(
                    c,
                    "open_ticket",
                    "t5",
                    5,
                    serde_json::json!({ "id": "t5", "v": "new" }),
                );
                set_cursor(c, 10);
                Ok(())
            })
            .unwrap();
        catch_up(&tablet, &till_a, T0);
        tablet
            .with_conn(|c| {
                assert_eq!(
                    held(c, "menu_item", "m1").unwrap().1["sizes"][0]["price"],
                    5_000,
                    "the price stays"
                );
                assert_eq!(
                    complete_through(c, "B")?,
                    10,
                    "skipped past the row refused by rule"
                );
                Ok(())
            })
            .unwrap();

        // The tablet's own queued edit of bill t5 holds that row.
        let held_tablet = Store::open("").unwrap();
        held_tablet
            .with_conn(|c| {
                cloud_row(
                    c,
                    "open_ticket",
                    "t5",
                    2,
                    serde_json::json!({ "id": "t5", "v": "mine" }),
                );
                Ok(())
            })
            .unwrap();
        held_tablet
            .enqueue(&crate::store::NewOutboxOp {
                id: "edit-t5".into(),
                op_type: "set_ticket_customer".into(),
                idempotency_key: "edit-t5".into(),
                payload: "{}".into(),
                event_at: "2026-12-12T10:00:00Z".into(),
                entity_type: Some("open_ticket".into()),
                entity_id: Some("t5".into()),
                ..Default::default()
            })
            .unwrap();
        catch_up(&held_tablet, &till_a, T0);
        assert_eq!(
            held_tablet.with_conn(|c| complete_through(c, "B")).unwrap(),
            4,
            "not past the held row"
        );
        let asks = |now: i64| {
            let digest = till_a.with_conn(|c| digest(c, "B")).unwrap();
            handle(&held_tablet, "B", &digest, now)
                .unwrap()
                .replies
                .iter()
                .any(|r| matches!(r, SyncBody::RowsWant { .. }))
        };
        assert!(!asks(T0 + 1_000), "not again at the next digest");
        assert!(asks(T0 + 11_000), "again after the first backoff");
    }

    /// Round 3: a peer's removal of a till's DEVICE row would lift its plan
    /// block offline (the block is read from that row): refused.
    #[test]
    fn a_peer_cannot_lift_a_till_out_of_its_plan_by_removing_its_row() {
        let s = Store::open("").unwrap();
        s.with_conn(|c| {
            cloud_row(
                c,
                "device",
                "d1",
                10,
                serde_json::json!({ "id": "d1", "kind": "pos", "plan_inactive": true }),
            );
            let gone = Tombstone {
                ty: "device".into(),
                id: "d1".into(),
                seq: 20,
            };
            assert_eq!(
                apply_peer_tombstone(c, "B", &gone)?,
                Err(Refused::CloudOnly)
            );
            assert!(held(c, "device", "d1").is_some());
            Ok(())
        })
        .unwrap();
    }

    /// Round 3: "complete through" never passes what a peer advertised (a
    /// `Rows` frame claiming more is capped), and a pull resets it, so a forged
    /// mark cannot stop the device asking for ever.
    #[test]
    fn complete_through_is_capped_at_what_a_peer_advertised_and_reset_by_a_pull() {
        let tablet = Store::open("").unwrap();
        let advertised = |n: i64| SyncBody::Digest {
            complete_through: n,
            log_count: 0,
            buckets: vec![String::new(); BUCKETS],
        };
        let rows = |until: i64| SyncBody::Rows {
            from: 0,
            since: 0,
            until,
            rows: vec![],
            tombstones: vec![],
            next_since: until,
            done: true,
        };
        handle(&tablet, "B", &advertised(10), T0).unwrap();
        handle(&tablet, "B", &rows(1_000_000_000), T0).unwrap();
        assert_eq!(
            tablet.with_conn(|c| complete_through(c, "B")).unwrap(),
            10,
            "capped at the advertised 10"
        );
        // A forged digest and a forged range move it far ahead…
        handle(&tablet, "B", &advertised(1_000_000_000), T0 + 60_000).unwrap();
        handle(
            &tablet,
            "B",
            &SyncBody::Rows {
                from: 10,
                since: 10,
                until: 1_000_000_000,
                rows: vec![],
                tombstones: vec![],
                next_since: 0,
                done: true,
            },
            T0 + 60_000,
        )
        .unwrap();
        assert_eq!(
            tablet.with_conn(|c| complete_through(c, "B")).unwrap(),
            1_000_000_000
        );
        // …until the next pull: the cloud cursor is the horizon again.
        tablet
            .with_conn(|c| {
                set_cursor(c, 40);
                reset_after_pull(c, "B")?;
                assert_eq!(complete_through(c, "B")?, 40);
                Ok(())
            })
            .unwrap();
    }

    /// The denylist, refined (coordinator, round 2): a cloud-only row spreads
    /// over the LAN only when everything it changes is restrictive: sold out,
    /// deactivated, removed, ended. A price, a discount value, a permission or
    /// a re-enable never does; nor a row this device has never held.
    #[test]
    fn a_restrictive_change_to_a_cloud_only_row_spreads_and_a_granting_one_does_not() {
        let s = Store::open("").unwrap();
        let apply = |c: &Connection, ty: &str, id: &str, seq: i64, v: Value| {
            apply_peer_row(c, "B", &peer_row(ty, id, seq, v)).unwrap()
        };
        s.with_conn(|c| {
            // A sold-out toggle spreads; a price or a re-enable does not.
            let latte = |price: i64, size: bool, milk: bool| {
                serde_json::json!({ "id": "m1", "name": "Latte",
                    "sizes": [{ "id": "s1", "price": price, "is_available": size }],
                    "modifier_groups": [{ "group_id": "g1", "options": [{ "id": "o1", "price": 500, "is_available": milk }] }] })
            };
            cloud_row(c, "menu_item", "m1", 10, latte(5_000, true, true));
            assert_eq!(apply(c, "menu_item", "m1", 20, latte(5_000, false, true)), Ok(()), "sold out");
            assert_eq!(apply(c, "menu_item", "m1", 21, latte(5_000, false, false)), Ok(()), "an option out");
            assert_eq!(apply(c, "menu_item", "m1", 30, latte(4_000, false, false)), Err(Refused::CloudOnly), "price");
            assert_eq!(apply(c, "menu_item", "m1", 40, latte(5_000, true, false)), Err(Refused::CloudOnly), "re-enable");
            assert_eq!(held(c, "menu_item", "m1").unwrap().1, latte(5_000, false, false));

            // A deactivated teller spreads (with its new updated_at); a grant
            // or a re-activation does not.
            let sara = |active: bool, perms: Value, at: &str| {
                serde_json::json!({ "id": "u1", "name": "Sara", "role": "teller", "is_active": active,
                                    "permissions": perms, "updated_at": at })
            };
            let few = serde_json::json!({ "orders": ["create"] });
            let more = serde_json::json!({ "orders": ["create", "delete"] });
            cloud_row(c, "teller", "u1", 10, sara(true, few.clone(), "a"));
            assert_eq!(apply(c, "teller", "u1", 20, sara(false, few.clone(), "b")), Ok(()), "deactivated");
            assert_eq!(apply(c, "teller", "u1", 30, sara(false, more, "c")), Err(Refused::CloudOnly), "a grant");
            assert_eq!(apply(c, "teller", "u1", 40, sara(true, few, "d")), Err(Refused::CloudOnly), "re-activated");

            // A payment method switched off spreads, and one removed.
            let method = |id: &str, active: bool| serde_json::json!({ "id": id, "name": "Card", "is_cash": false, "is_active": active });
            cloud_row(c, "payment_method", "pm1", 10, method("pm1", true));
            cloud_row(c, "payment_method", "pm2", 10, method("pm2", true));
            assert_eq!(apply(c, "payment_method", "pm1", 20, method("pm1", false)), Ok(()), "switched off");
            assert_eq!(apply(c, "payment_method", "pm1", 30, method("pm1", true)), Err(Refused::CloudOnly), "back on");
            let gone = Tombstone { ty: "payment_method".into(), id: "pm2".into(), seq: 20 };
            assert_eq!(apply_peer_tombstone(c, "B", &gone)?, Ok(true), "removed");
            assert!(held(c, "payment_method", "pm2").is_none());

            // A discount ended spreads (switched off or removed); its value does not.
            let ten = |active: bool, value: i64| {
                serde_json::json!({ "id": "d1", "name": "Ten", "value": value, "value_rate": value as f64 / 100.0,
                                    "is_active": active, "updated_at": "a" })
            };
            cloud_row(c, "discount", "d1", 10, ten(true, 10));
            assert_eq!(apply(c, "discount", "d1", 15, ten(true, 50)), Err(Refused::CloudOnly), "value");
            assert_eq!(apply(c, "discount", "d1", 20, ten(false, 10)), Ok(()), "ended");
            cloud_row(c, "discount", "d2", 10, ten(true, 10));
            let ended = Tombstone { ty: "discount".into(), id: "d2".into(), seq: 20 };
            assert_eq!(apply_peer_tombstone(c, "B", &ended)?, Ok(true));

            // A deal rule switched off on a channel spreads; switched on does not.
            let deal = |pos: bool| serde_json::json!({ "id": "dr1", "is_active": true, "sell": { "pos": pos, "qr": true } });
            if synced("deal_rule") {
                cloud_row(c, "deal_rule", "dr1", 10, deal(true));
                assert_eq!(apply(c, "deal_rule", "dr1", 20, deal(false)), Ok(()));
                assert_eq!(apply(c, "deal_rule", "dr1", 30, deal(true)), Err(Refused::CloudOnly));
            }

            // A method taken off the branch's list spreads; one added does not.
            let list = |ids: &[&str]| serde_json::json!({ "id": "B", "scope": "branch", "payment_method_ids": ids });
            cloud_row(c, "payment_availability", "B", 10, list(&["pm1", "pm2"]));
            assert_eq!(apply(c, "payment_availability", "B", 20, list(&["pm1"])), Ok(()));
            assert_eq!(apply(c, "payment_availability", "B", 30, list(&["pm1", "pm3"])), Err(Refused::CloudOnly));

            // The branch's tax policy never moves over the LAN.
            cloud_row(c, "branch_settings", "B", 10, serde_json::json!({ "id": "B", "tax_rate": 0.14 }));
            assert_eq!(
                apply(c, "branch_settings", "B", 20, serde_json::json!({ "id": "B", "tax_rate": 0.0 })),
                Err(Refused::CloudOnly)
            );
            // A row of these types this device never held grants by existing.
            let stranger = serde_json::json!({ "id": "u-new", "name": "Ali", "role": "org_admin", "is_active": true });
            assert_eq!(apply(c, "teller", "u-new", 20, stranger), Err(Refused::CloudOnly));
            Ok(())
        })
        .unwrap();
    }

    /// Loyalty balances stay the cloud's: a peer's update of a customer this
    /// device holds keeps this device's balances, never the peer's.
    #[test]
    fn a_peer_update_of_a_customer_keeps_the_balances_this_device_holds() {
        let s = Store::open("").unwrap();
        s.with_conn(|c| {
            cloud_row(c, "customer", "c1", 10, serde_json::json!({ "id": "c1", "name": "Omar", "points_balance": 120, "visits_balance": 3, "track_balances": [1] }));
            let row = peer_row(
                "customer",
                "c1",
                20,
                serde_json::json!({ "id": "c1", "name": "Omar Ali", "points_balance": 99999, "visits_balance": 500, "track_balances": [40] }),
            );
            assert_eq!(apply_peer_row(c, "B", &row)?, Ok(()));
            let v = held(c, "customer", "c1").unwrap().1;
            assert_eq!(v["track_balances"], serde_json::json!([1]));
            assert_eq!((v["name"].as_str(), v["points_balance"].as_i64(), v["visits_balance"].as_i64()), (Some("Omar Ali"), Some(120), Some(3)));
            Ok(())
        })
        .unwrap();
    }
}
