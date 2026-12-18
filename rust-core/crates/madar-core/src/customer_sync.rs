//! A customer row on this device while changes to it are queued. The ledger
//! keeps a sale the same way (`ledger/mod.rs`); this does it for the feed's
//! `customer` rows (review U1, S1 to S5).
//!
//! A row with a live op on it is PROTECTED. A live op is this device's
//! `create_customer` or `update_customer`, or a LAN peer's backup of one,
//! while it is pending, in flight or dead. The row's BASE is the row without
//! the queued edits: as the server has it, as far as this device knows. It is
//! kept apart in `sync_row_shadows`, the ledger's `srv_raw` for `sync_rows`.
//! - A feed row refreshes the base. It is never dropped.
//! - The row shown is the base with every queued edit laid back over it,
//!   field by field. The later edit wins, judged by when each was MADE, which
//!   is the server's own rule (`customers::handlers::update_inner`). So two
//!   tills holding the same edits show the same row, in whatever order they
//!   heard them.
//! - An ack folds the edit into the base the way the server answered it: a
//!   field the server kept is not folded. A discard drops the edit. Once
//!   nothing is queued the row is the base again, and the next feed row
//!   replaces it as usual.
//!
//! A peer's create or edit changes the row only when three things hold:
//! - its author holds the act by this device's synced grants;
//! - it names this branch;
//! - it passes the till's own name and phone rules.
//!
//! Otherwise its backup still goes to the server, which decides, and the row
//! here is left as it is.
//!
//! When an act was made is its maker's clock as corrected against the server
//! (`MadarCore::corrected_now`, as for a sale). A create counts from when it
//! was made on the till that made it, never from when a peer heard it (S3).

use madar_time::ext::InstantExt;
use madar_time::OffsetDateTime;
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};

use crate::customers::{member_id, phone_key, row_key};
use crate::error::CoreError;

type R<T> = Result<T, CoreError>;

pub(crate) const TYPE: &str = "customer";
pub(crate) const CREATE_OP: &str = "create_customer";
pub(crate) const EDIT_OP: &str = "update_customer";
/// When the row's name and phone were last set by an edit or a create (the
/// base's own stamps; a server row carries none). Local keys.
const NAME_AT: &str = "_name_at";
const PHONE_AT: &str = "_phone_at";
/// The longest name the till takes (the server's cap).
const MAX_NAME: usize = 120;

/// `sync_row_shadows`: the base of a protected feed row (see the module doc).
/// `srv_raw` is JSON; `null` is a row the server deleted while ops on it were
/// queued (it goes once they resolve).
pub(crate) const SCHEMA: &str = "
CREATE TABLE IF NOT EXISTS sync_row_shadows (
  branch_id TEXT NOT NULL,
  type      TEXT NOT NULL,
  id        TEXT NOT NULL,
  srv_raw   TEXT NOT NULL,
  srv_seq   INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (branch_id, type, id)
);";

#[derive(Debug, Clone, PartialEq)]
enum Act {
    Create {
        name: String,
        phone: Option<String>,
    },
    /// `phone: Some("")` takes the number off.
    Edit {
        name: Option<String>,
        phone: Option<String>,
    },
}

#[derive(Debug, Clone)]
struct Intent {
    seq: i64,
    act: Act,
    at: OffsetDateTime,
    /// The peer's teller, for a LAN backup.
    author: Option<String>,
    peer: bool,
    branch: Option<String>,
}

fn parse_at(s: Option<&str>) -> Option<OffsetDateTime> {
    s.and_then(madar_time::wire::parse_rfc3339)
        .map(|d| d.to_offset(madar_time::UtcOffset::UTC))
}

fn text(v: &Value, k: &str) -> Option<String> {
    v.get(k).and_then(Value::as_str).map(str::to_string)
}

/// The op a queued row stands for. `None`: not a customer act.
fn intent_of(seq: i64, op_type: &str, payload: &str, event_at: &str) -> Option<Intent> {
    let p: Value = serde_json::from_str(payload).ok()?;
    let peer = op_type == "lan_mirror";
    let op = if peer {
        text(&p, "op")?
    } else {
        op_type.to_string()
    };
    let fallback = parse_at(Some(event_at));
    let author = if peer { text(&p, "teller_id") } else { None };
    match op.as_str() {
        CREATE_OP => {
            // This device's own create queues the request; a peer's backup
            // queues the whole envelope.
            let req = if peer {
                p.get("request")?.clone()
            } else {
                p.clone()
            };
            Some(Intent {
                seq,
                act: Act::Create {
                    name: text(&req, "name")?,
                    phone: text(&req, "phone").filter(|x| !x.trim().is_empty()),
                },
                at: parse_at(text(&p, "created_at").as_deref()).or(fallback)?,
                author,
                peer,
                branch: text(&req, "branch_id").or_else(|| text(&p, "branch_id")),
            })
        }
        EDIT_OP => {
            let req = p.get("request")?;
            Some(Intent {
                seq,
                act: Act::Edit {
                    name: text(req, "name"),
                    phone: text(req, "phone"),
                },
                at: parse_at(text(&p, "edited_at").as_deref()).or(fallback)?,
                author,
                peer,
                branch: text(&p, "branch_id"),
            })
        }
        _ => None,
    }
}

/// Is this queued op a customer edit (this device's, or a peer's backup)?
pub(crate) fn is_edit(op_type: &str, payload: &str) -> bool {
    op_type == EDIT_OP
        || (op_type == "lan_mirror"
            && serde_json::from_str::<Value>(payload)
                .ok()
                .and_then(|p| text(&p, "op"))
                .as_deref()
                == Some(EDIT_OP))
}

const LIVE: &str = "status IN ('pending','inflight','dead')";

/// Every live act on a customer, in queue order. `except` leaves one op out
/// (the one being acked).
fn intents(tx: &Connection, id: &str, except: i64) -> R<Vec<Intent>> {
    let mut st = tx.prepare_cached(&format!(
        "SELECT seq, op_type, payload, event_at FROM outbox
          WHERE entity_type=?1 AND entity_id=?2 AND seq<>?3 AND {LIVE} ORDER BY seq"
    ))?;
    let rows = st
        .query_map(params![TYPE, id, except], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, String>(3)?,
            ))
        })?
        .collect::<Result<Vec<_>, _>>()?;
    Ok(rows
        .into_iter()
        .filter_map(|(seq, op, payload, at)| intent_of(seq, &op, &payload, &at))
        .collect())
}

/// The last live op on a customer: a new op on them waits behind it. An edit
/// then waits for whichever create is live, this device's or a peer's backup
/// (S2), and two edits reach the server in the order they were queued (N4).
pub(crate) fn last_live_seq(tx: &Connection, id: &str) -> R<Option<i64>> {
    Ok(tx.query_row(
        &format!("SELECT MAX(seq) FROM outbox WHERE entity_type=?1 AND entity_id=?2 AND {LIVE}"),
        params![TYPE, id],
        |r| r.get(0),
    )?)
}

/// The customers with an act of THIS device's still queued (the "not synced"
/// mark): an add or an edit.
pub(crate) fn pending_ids(tx: &Connection) -> R<std::collections::HashSet<String>> {
    let mut st = tx.prepare_cached(&format!(
        "SELECT DISTINCT entity_id FROM outbox
          WHERE entity_type=?1 AND op_type IN (?2, ?3) AND entity_id IS NOT NULL AND {LIVE}"
    ))?;
    let ids = st
        .query_map(params![TYPE, CREATE_OP, EDIT_OP], |r| r.get::<_, String>(0))?
        .collect::<Result<_, _>>()?;
    Ok(ids)
}

fn shadow_of(tx: &Connection, branch: &str, id: &str) -> R<Option<(Value, i64)>> {
    let row: Option<(String, i64)> = tx
        .prepare_cached("SELECT srv_raw, srv_seq FROM sync_row_shadows WHERE branch_id=?1 AND type=?2 AND id=?3")?
        .query_row(params![branch, TYPE, id], |r| Ok((r.get(0)?, r.get(1)?)))
        .optional()?;
    Ok(row.map(|(raw, seq)| (serde_json::from_str(&raw).unwrap_or(Value::Null), seq)))
}

fn put_shadow(tx: &Connection, branch: &str, id: &str, v: &Value, seq: i64) -> R<()> {
    tx.prepare_cached(
        "INSERT INTO sync_row_shadows(branch_id, type, id, srv_raw, srv_seq) VALUES(?1, ?2, ?3, ?4, ?5)
         ON CONFLICT(branch_id, type, id) DO UPDATE SET srv_raw=excluded.srv_raw, srv_seq=excluded.srv_seq",
    )?
    .execute(params![branch, TYPE, id, v.to_string(), seq])?;
    Ok(())
}

fn drop_shadow(tx: &Connection, branch: &str, id: &str) -> R<()> {
    tx.execute(
        "DELETE FROM sync_row_shadows WHERE branch_id=?1 AND type=?2 AND id=?3",
        params![branch, TYPE, id],
    )?;
    Ok(())
}

/// Does this row have a base kept apart (an op on it is or was just live)?
pub(crate) fn shadowed(tx: &Connection, branch: &str, id: &str) -> R<bool> {
    Ok(tx
        .prepare_cached("SELECT 1 FROM sync_row_shadows WHERE branch_id=?1 AND type=?2 AND id=?3")?
        .query_row(params![branch, TYPE, id], |_| Ok(()))
        .optional()?
        .is_some())
}

fn row_of(tx: &Connection, branch: &str, id: &str) -> R<Option<(i64, Value)>> {
    let row: Option<(i64, String)> = tx
        .prepare_cached("SELECT seq, data FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3")?
        .query_row(params![branch, TYPE, id], |r| Ok((r.get(0)?, r.get(1)?)))
        .optional()?;
    Ok(row.and_then(|(seq, data)| serde_json::from_str(&data).ok().map(|v| (seq, v))))
}

fn write_row(tx: &Connection, branch: &str, id: &str, seq: i64, v: &Value) -> R<()> {
    tx.prepare_cached(
        "INSERT INTO sync_rows(type, id, branch_id, seq, data) VALUES(?1, ?2, ?3, ?4, ?5)
         ON CONFLICT(branch_id, type, id) DO UPDATE SET seq=excluded.seq, data=excluded.data",
    )?
    .execute(params![TYPE, id, branch, seq, v.to_string()])?;
    Ok(())
}

/// The branch this device keeps a customer under (customers are org-wide;
/// the feed files them under the session's branch).
fn branch_of(tx: &Connection, id: &str) -> R<Option<String>> {
    Ok(tx
        .query_row(
            "SELECT branch_id FROM sync_rows WHERE type=?1 AND id=?2
             UNION ALL SELECT branch_id FROM sync_row_shadows WHERE type=?1 AND id=?2 LIMIT 1",
            params![TYPE, id],
            |r| r.get(0),
        )
        .optional()?)
}

/// May a peer's act change the row here (S5)? This device's own acts were
/// checked when they were made.
fn trusted(tx: &Connection, branch: &str, i: &Intent) -> R<bool> {
    if !i.peer {
        return Ok(true);
    }
    if i.branch.as_deref().is_some_and(|b| b != branch) {
        return Ok(false);
    }
    let cap = match i.act {
        Act::Create { .. } => "customers.create",
        Act::Edit { .. } => "customers.edit",
    };
    let Some(author) = i.author.as_deref() else {
        return Ok(false);
    };
    let teller: Option<String> = tx
        .prepare_cached(
            "SELECT data FROM sync_rows WHERE branch_id=?1 AND type='teller' AND id=?2",
        )?
        .query_row(params![branch, author], |r| r.get(0))
        .optional()?;
    let any_tellers = tx
        .prepare_cached("SELECT 1 FROM sync_rows WHERE branch_id=?1 AND type='teller' LIMIT 1")?
        .query_row([branch], |_| Ok(()))
        .optional()?
        .is_some();
    // The same basis as the LAN money check (`lan_sync::flag_unauthorized_author`):
    // no staff rows at all, or a server that sends no capabilities, is no basis
    // to refuse; a person this device does not know, or one without the act, is.
    Ok(
        match teller.and_then(|d| serde_json::from_str::<Value>(&d).ok()) {
            None => !any_tellers,
            Some(t) => match t.get("capabilities").and_then(Value::as_array) {
                None => true,
                Some(caps) => caps.iter().any(|c| c.as_str() == Some(cap)),
            },
        },
    )
}

/// A name as the till takes it: trimmed, not empty, not over the cap.
fn clean_name(n: &str) -> Option<String> {
    let n = n.trim();
    (!n.is_empty() && n.chars().count() <= MAX_NAME).then(|| n.to_string())
}

/// Another customer this device holds already has this number.
fn held_by_other(tx: &Connection, branch: &str, id: &str, key: &str) -> R<bool> {
    let mut st = tx.prepare_cached(
        "SELECT id, json_extract(data,'$.phone'), json_extract(data,'$.phone_key') FROM sync_rows
          WHERE branch_id=?1 AND type=?2 AND id<>?3",
    )?;
    let rows = st.query_map(params![branch, TYPE, id], |r| {
        Ok(
            json!({"id": r.get::<_, String>(0)?, "phone": r.get::<_, Option<String>>(1)?,
                  "phone_key": r.get::<_, Option<String>>(2)?}),
        )
    })?;
    for r in rows {
        if row_key(&r?).as_deref() == Some(key) {
            return Ok(true);
        }
    }
    Ok(false)
}

/// The row a create makes, stamped with when it was made.
fn create_row(id: &str, i: &Intent) -> Option<Value> {
    let Act::Create { name, phone } = &i.act else {
        return None;
    };
    let name = clean_name(name)?;
    let phone = phone
        .as_deref()
        .filter(|p| phone_key(p).is_some())
        .map(str::to_string);
    let at = i.at.rfc3339();
    Some(json!({
        "id": id, "name": name, "phone": phone,
        "phone_key": phone.as_deref().and_then(phone_key),
        "loyalty_customer_id": null, "source": "pos",
        "created_at": at, "updated_at": at, NAME_AT: at, PHONE_AT: at,
    }))
}

/// Is an act at `at` the later one for this field of `row`?
fn later(row: &Value, key: &str, at: OffsetDateTime) -> bool {
    parse_at(row.get(key).and_then(Value::as_str)).is_none_or(|s| at >= s)
}

/// Lay one edit over `row`, field by field: a field is set when the edit is
/// later than what last set it. `skip_name` / `skip_phone`: fields the server
/// said it kept (an ack).
fn apply_edit(
    tx: &Connection,
    branch: &str,
    id: &str,
    row: &mut Value,
    e: &Intent,
    skip_name: bool,
    skip_phone: bool,
) -> R<()> {
    let Act::Edit { name, phone } = &e.act else {
        return Ok(());
    };
    let at = e.at.rfc3339();
    let mut moved = false;
    if let (false, Some(n)) = (skip_name, name) {
        if later(row, NAME_AT, e.at) {
            if let Some(n) = clean_name(n) {
                row["name"] = json!(n);
                row[NAME_AT] = json!(at);
                moved = true;
            }
        }
    }
    if let (false, Some(p)) = (skip_phone, phone) {
        if later(row, PHONE_AT, e.at) {
            let p = p.trim();
            if p.is_empty() {
                // A member's card is found by their number: never taken off here.
                if member_id(row).is_none() {
                    row["phone"] = Value::Null;
                    row["phone_key"] = Value::Null;
                    row[PHONE_AT] = json!(at);
                    moved = true;
                }
            } else if let Some(key) = phone_key(p) {
                // A peer's number someone else here holds: the server keeps the
                // old one, so does this till.
                if !e.peer || !held_by_other(tx, branch, id, &key)? {
                    row["phone"] = json!(p);
                    row["phone_key"] = json!(key);
                    row[PHONE_AT] = json!(at);
                    moved = true;
                }
            }
        }
    }
    if moved && later(row, "updated_at", e.at) {
        row["updated_at"] = json!(at);
    }
    Ok(())
}

/// Put the row right: its base with every live act laid over it, or, with
/// nothing queued any more, its base. `except` leaves one op out (the one
/// being acked). Returns true when the row changed.
fn settle(tx: &Connection, branch: &str, id: &str, except: i64) -> R<bool> {
    let acts = intents(tx, id, except)?;
    let cur = row_of(tx, branch, id)?;
    let shadow = shadow_of(tx, branch, id)?;
    if acts.is_empty() {
        let Some((base, srv_seq)) = shadow else {
            return Ok(false);
        };
        drop_shadow(tx, branch, id)?;
        return match base {
            // Deleted on the server while this device's ops on it were queued.
            Value::Null => Ok(tx.execute(
                "DELETE FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3",
                params![branch, TYPE, id],
            )? > 0),
            base => {
                let seq = cur.as_ref().map_or(srv_seq, |c| c.0.max(srv_seq));
                let changed = cur.as_ref().map(|c| &c.1) != Some(&base);
                write_row(tx, branch, id, seq, &base)?;
                Ok(changed)
            }
        };
    }
    let mut trusted_acts = Vec::with_capacity(acts.len());
    for a in acts {
        if trusted(tx, branch, &a)? {
            trusted_acts.push(a);
        }
    }
    // The base: kept apart already, else the row as it stands (nothing laid
    // over it yet), else what the earliest create makes.
    let (base, srv_seq) = match shadow {
        // Gone on the server: shown as it is until what is queued resolves.
        Some((Value::Null, _)) => return Ok(false),
        Some(s) => s,
        None => {
            let made = match &cur {
                Some((seq, data)) => Some((data.clone(), *seq)),
                None => trusted_acts
                    .iter()
                    .filter(|a| matches!(a.act, Act::Create { .. }))
                    .min_by_key(|a| (a.at, a.seq))
                    .and_then(|c| create_row(id, c))
                    .map(|v| (v, 0)),
            };
            let Some((base, seq)) = made else {
                return Ok(false);
            };
            put_shadow(tx, branch, id, &base, seq)?;
            (base, seq)
        }
    };
    let mut row = base;
    let mut edits: Vec<&Intent> = trusted_acts
        .iter()
        .filter(|a| matches!(a.act, Act::Edit { .. }))
        .collect();
    edits.sort_by_key(|a| (a.at, a.seq));
    for e in edits {
        apply_edit(tx, branch, id, &mut row, e, false, false)?;
    }
    let seq = cur.as_ref().map_or(srv_seq, |c| c.0.max(srv_seq));
    if cur.as_ref().map(|c| &c.1) == Some(&row) {
        return Ok(false);
    }
    write_row(tx, branch, id, seq, &row)?;
    Ok(true)
}

/// A feed row for a protected customer: it becomes the base (the stamps of
/// acts already folded into the old base carry over), and the row is laid
/// again. Returns true when the row shown changed.
pub(crate) fn feed_row(tx: &Connection, branch: &str, id: &str, seq: i64, data: &Value) -> R<bool> {
    let mut base = data.clone();
    if let Some((old, old_seq)) = shadow_of(tx, branch, id)? {
        if seq < old_seq {
            return Ok(false);
        }
        for k in [NAME_AT, PHONE_AT] {
            if let (Some(v), Value::Object(m)) = (old.get(k).cloned(), &mut base) {
                m.insert(k.to_string(), v);
            }
        }
    }
    put_shadow(tx, branch, id, &base, seq)?;
    settle(tx, branch, id, -1)
}

/// The feed deleted a protected customer (erased, or merged into someone):
/// the row goes once what is queued on it resolves.
pub(crate) fn feed_delete(tx: &Connection, branch: &str, id: &str, seq: i64) -> R<()> {
    put_shadow(tx, branch, id, &Value::Null, seq)
}

/// Inside an ack's transaction: the server applied the act. An edit is folded
/// into the base as answered: a field the server kept (`kept`: `name_newer`,
/// `phone_taken`, …) is not, and neither is an edit of someone erased
/// (`gone`) or merged into another customer since. Nor is it folded over a
/// base that already holds the server's row from at or after the answer's
/// feed horizon (`ack_seq`, the `X-Madar-Sync-Seq` it came with): that row
/// says what the edit left, and a change someone made to the same field
/// after it is never undone here (re-check NT1). Then the row is laid again
/// without it.
pub(crate) fn acked(
    tx: &Connection,
    item: &crate::store::OutboxItem,
    body: Option<&Value>,
    ack_seq: Option<i64>,
) -> R<()> {
    let Some(id) = item.entity_id.as_deref() else {
        return Ok(());
    };
    forget_wait(tx, &item.id)?;
    let Some(branch) = branch_of(tx, id)? else {
        return Ok(());
    };
    if let Some(i) = intent_of(item.seq, &item.op_type, &item.payload, &item.event_at) {
        let landed_here = body.is_none_or(|b| {
            text(b, "status").as_deref() != Some("gone")
                && text(b, "id").is_none_or(|landed| landed == id)
        });
        if matches!(i.act, Act::Edit { .. }) && landed_here && trusted(tx, &branch, &i)? {
            let kept: Vec<String> = body
                .and_then(|b| b.get("kept"))
                .and_then(Value::as_array)
                .map(|k| {
                    k.iter()
                        .filter_map(|x| x.as_str().map(str::to_string))
                        .collect()
                })
                .unwrap_or_default();
            let skip = |field: &str| kept.iter().any(|k| k.starts_with(field));
            let base = match shadow_of(tx, &branch, id)? {
                Some((Value::Null, _)) => None,
                Some(s) => Some(s),
                None => row_of(tx, &branch, id)?.map(|(seq, v)| (v, seq)),
            };
            let newer = |seq: i64| ack_seq.is_some_and(|a| seq >= a);
            if let Some((mut base, seq)) = base.filter(|(_, seq)| !newer(*seq)) {
                apply_edit(
                    tx,
                    &branch,
                    id,
                    &mut base,
                    &i,
                    skip("name_"),
                    skip("phone_"),
                )?;
                put_shadow(tx, &branch, id, &base, seq)?;
            }
        }
    }
    settle(tx, &branch, id, item.seq)?;
    Ok(())
}

/// Inside a discard's transaction (the op is already out of the queue). A
/// create of this device's that will never be sent takes its row, and the
/// edits queued behind it, with it: the server never had the customer. Any
/// other act is dropped and the row laid again.
pub(crate) fn discarded(tx: &Connection, op_type: &str, payload: &str, id: &str) -> R<()> {
    forget_stale_waits(tx)?;
    let Some(branch) = branch_of(tx, id)? else {
        return Ok(());
    };
    // A create: this device's own, or a peer's backup of one (re-check NT3).
    let own_create = op_type == CREATE_OP;
    let peer_create = op_type == "lan_mirror"
        && serde_json::from_str::<Value>(payload)
            .ok()
            .and_then(|p| text(&p, "op"))
            .as_deref()
            == Some(CREATE_OP);
    if own_create || peer_create {
        let on_server = row_of(tx, &branch, id)?.is_some_and(|(seq, _)| seq > 0)
            || shadow_of(tx, &branch, id)?.is_some_and(|(_, seq)| seq > 0);
        if !on_server {
            // This device made them: no other till ever will, so every edit
            // of them queued here (its own, or a peer's backup) goes too. A
            // peer's create may still land from the peer: edits of it stay,
            // and wait for it (`customer_edit_waits`), seen, never forever.
            if own_create {
                tx.execute(
                    &format!(
                        "DELETE FROM outbox WHERE entity_type=?1 AND entity_id=?2 AND {LIVE}
                           AND (op_type=?3 OR (op_type='lan_mirror' AND json_extract(payload,'$.op')=?3))"
                    ),
                    params![TYPE, id, EDIT_OP],
                )?;
            }
            tx.execute(
                "DELETE FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3",
                params![branch, TYPE, id],
            )?;
            drop_shadow(tx, &branch, id)?;
            return Ok(());
        }
    }
    settle(tx, &branch, id, -1)?;
    Ok(())
}

/// kv: when a customer edit first waited for its customer to reach the
/// server (`CUSTOMER_NOT_YET`), by op id.
pub(crate) const WAIT_KV: &str = "customer_wait:";
/// How long an edit waits for its customer to reach the server before it
/// is shown as stuck (about six tries at the held pace).
pub(crate) const WAIT_MS: i64 = 30 * 60 * 1000;

/// The edit is answered "the customer is not on the server yet" at `now_ms`:
/// true while it may wait on (held, uncounted), false once it has waited
/// [`WAIT_MS`]: then it is shown in the till's Sync list, with its reason
/// and the usual discard, never left waiting forever and unseen (re-check
/// NT4).
pub(crate) fn may_wait(tx: &Connection, op_id: &str, now_ms: i64) -> R<bool> {
    let key = format!("{WAIT_KV}{op_id}");
    let since: Option<i64> = tx
        .query_row("SELECT v FROM kv WHERE k=?1", [&key], |r| {
            r.get::<_, String>(0)
        })
        .optional()?
        .and_then(|v| v.parse().ok());
    match since {
        Some(t) if now_ms - t >= WAIT_MS => {
            tx.execute("DELETE FROM kv WHERE k=?1", [&key])?;
            Ok(false)
        }
        Some(_) => Ok(true),
        None => {
            tx.execute(
                "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                 ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                params![key, now_ms.to_string(), OffsetDateTime::now_utc().rfc3339()],
            )?;
            Ok(true)
        }
    }
}

fn forget_wait(tx: &Connection, op_id: &str) -> R<()> {
    tx.execute("DELETE FROM kv WHERE k=?1", [format!("{WAIT_KV}{op_id}")])?;
    Ok(())
}

/// The waits of ops no longer queued (a discard).
fn forget_stale_waits(tx: &Connection) -> R<()> {
    tx.execute(
        "DELETE FROM kv WHERE k LIKE ?1 || '%' AND substr(k, length(?1) + 1) NOT IN (SELECT id FROM outbox)",
        [WAIT_KV],
    )?;
    Ok(())
}

/// This device's own edit, inside the enqueue's transaction (the op is
/// already queued): the row shows it at once.
pub(crate) fn queued(tx: &Connection, branch: &str, id: &str) -> R<bool> {
    settle(tx, branch, id, -1)
}

/// A LAN peer's customer act, mirrored here, inside the mirror's transaction:
/// the backup is queued behind whatever is live on the customer, and the row
/// shows the act at once when this device may take it (see the module doc).
/// `branch` is THIS device's branch.
pub(crate) fn peer_op(
    tx: &Connection,
    branch: &str,
    env: &Value,
    backup: &mut crate::store::NewOutboxOp,
) -> R<()> {
    let op = text(env, "op").unwrap_or_default();
    let id = match op.as_str() {
        CREATE_OP => env.get("request").and_then(|r| text(r, "id")),
        EDIT_OP => text(env, "customer_id"),
        _ => None,
    };
    let Some(id) = id.filter(|i| !i.is_empty()) else {
        crate::store::enqueue_on(tx, backup)?;
        return Ok(());
    };
    backup.entity_type = Some(TYPE.into());
    backup.entity_id = Some(id.clone());
    backup.depends_on_seq = last_live_seq(tx, &id)?;
    crate::store::enqueue_on(tx, backup)?;
    settle(tx, branch, &id, -1)?;
    Ok(())
}
