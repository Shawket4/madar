//! The outbox on its own: the table a shop's file holds, what a queued op
//! waits for, and when a write rings the pump. The core's store tests
//! (`madar-core/src/store.rs`) run the same rules through its `Store`.

use std::sync::atomic::{AtomicU32, Ordering::SeqCst};
use std::sync::{Mutex, MutexGuard};

use madar_outbox::queue::{
    install_outbox_hooks, Db, Outbox, DUE_INDEX, MIGRATIONS, POST_MIGRATION_SCHEMA, SCHEMA,
};
use madar_outbox::NewOutboxOp;
use rusqlite::Connection;

struct File {
    conn: Mutex<Connection>,
    locks: AtomicU32,
}

impl Db for File {
    fn lock(&self) -> MutexGuard<'_, Connection> {
        self.locks.fetch_add(1, SeqCst);
        self.conn.lock().unwrap()
    }
}

impl File {
    fn new() -> File {
        let conn = Connection::open_in_memory().unwrap();
        conn.execute_batch(
            "CREATE TABLE id_map (entity_type TEXT NOT NULL, client_temp_id TEXT NOT NULL, \
             server_id TEXT NOT NULL, PRIMARY KEY (entity_type, client_temp_id));",
        )
        .unwrap();
        shape(&conn);
        File {
            conn: Mutex::new(conn),
            locks: AtomicU32::new(0),
        }
    }

    fn q(&self) -> Outbox<'_> {
        Outbox(self)
    }

    /// How many times `f` takes the store's connection.
    fn locks_in(&self, f: impl FnOnce(&Outbox)) -> u32 {
        let before = self.locks.load(SeqCst);
        f(&self.q());
        self.locks.load(SeqCst) - before
    }
}

/// What `Store::open` runs for the outbox, in its order.
fn shape(conn: &Connection) {
    conn.execute_batch(SCHEMA).unwrap();
    for stmt in MIGRATIONS {
        let _ = conn.execute(stmt, []);
    }
    let _ = conn.execute(DUE_INDEX, []);
    conn.execute_batch(POST_MIGRATION_SCHEMA).unwrap();
}

fn op(id: &str, op_type: &str, till: Option<&str>) -> NewOutboxOp {
    NewOutboxOp {
        id: id.into(),
        op_type: op_type.into(),
        idempotency_key: id.into(),
        payload: "{}".into(),
        event_at: "2026-12-29T10:00:00Z".into(),
        till_id: till.map(str::to_string),
        ..Default::default()
    }
}

fn waits(f: &File) -> Vec<(String, bool)> {
    f.q()
        .pending()
        .unwrap()
        .iter()
        .map(|i| (i.id.clone(), f.q().must_wait(i).unwrap()))
        .collect()
}

/// The file is in every shop: SQLite keeps these words, and the diagnostics
/// and nineteen core files read this table by name. The fixture was written
/// from the statements as they stood before the outbox had its own crate.
#[test]
fn the_table_is_to_the_letter_what_every_shop_has() {
    let f = File::new();
    let conn = f.conn.lock().unwrap();
    let mut stmt = conn
        .prepare(
            "SELECT sql FROM sqlite_master WHERE tbl_name='outbox' AND sql IS NOT NULL ORDER BY rowid",
        )
        .unwrap();
    let got: Vec<String> = stmt
        .query_map([], |r| r.get(0))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    // A Windows checkout may write the fixture and the source with CRLF.
    let clean = |s: &str| s.replace('\r', "");
    assert_eq!(
        clean(&(got.join(";\n") + ";\n")),
        clean(include_str!("fixtures/outbox_schema.sql"))
    );
}

#[test]
fn opening_twice_changes_nothing() {
    let f = File::new();
    f.q().enqueue(&op("a", "create_order", None)).unwrap();
    shape(&f.conn.lock().unwrap());
    assert_eq!(f.q().pending_count().unwrap(), 1);
}

#[test]
fn an_op_queued_twice_is_one_row_until_it_is_refused() {
    let f = File::new();
    let a = f.q().enqueue(&op("a", "void_order", None)).unwrap();
    assert_eq!(f.q().enqueue(&op("a", "void_order", None)).unwrap(), a);
    let mut after = op("b", "refund_order", None);
    after.depends_on_seq = Some(a);
    f.q().enqueue(&after).unwrap();
    f.q().mark_dead(a, "no").unwrap();
    let again = f.q().enqueue(&op("a", "void_order", None)).unwrap();
    assert!(again > a, "a refused op done again is a new op");
    let b = &f.q().pending().unwrap()[0];
    assert_eq!((b.id.as_str(), b.depends_on_seq), ("b", Some(again)));
}

#[test]
fn a_till_sends_in_order_and_a_dead_sale_holds_nobody() {
    let f = File::new();
    let q = f.q();
    let first = q.enqueue(&op("t1-a", "create_order", Some("t1"))).unwrap();
    q.enqueue(&op("t1-b", "create_order", Some("t1"))).unwrap();
    q.enqueue(&op("t2-a", "create_order", Some("t2"))).unwrap();
    let is = |v: &[(&str, bool)]| {
        v.iter()
            .map(|(i, w)| (i.to_string(), *w))
            .collect::<Vec<_>>()
    };
    assert_eq!(
        waits(&f),
        is(&[("t1-a", false), ("t1-b", true), ("t2-a", false)])
    );
    q.mark_dead(first, "no").unwrap();
    assert_eq!(waits(&f), is(&[("t1-b", false), ("t2-a", false)]));
}

#[test]
fn a_dead_open_holds_its_whole_till_and_says_so() {
    let f = File::new();
    let q = f.q();
    let open = q.enqueue(&op("open", "open_till", Some("t1"))).unwrap();
    q.enqueue(&op("sale", "create_order", Some("t1"))).unwrap();
    q.mark_dead(open, "no").unwrap();
    assert_eq!(waits(&f), vec![("sale".to_string(), true)]);
    assert_eq!(
        q.blocked_by_dead_root().unwrap(),
        vec![("sale".to_string(), "create_order".to_string())]
    );
}

/// A payment waits for its bill's rounds under either of the bill's two ids.
#[test]
fn a_settle_waits_for_its_bills_round() {
    let f = File::new();
    f.conn
        .lock()
        .unwrap()
        .execute(
            "INSERT INTO id_map VALUES('open_ticket','mine','theirs')",
            [],
        )
        .unwrap();
    let with = |id: &str, ty: &str, bill: &str| NewOutboxOp {
        payload: format!(r#"{{"ticket_id":"{bill}"}}"#),
        ..op(id, ty, None)
    };
    let round = f
        .q()
        .enqueue(&with("r", "ticket_add_round", "mine"))
        .unwrap();
    f.q()
        .enqueue(&with("s", "settle_open_ticket", "theirs"))
        .unwrap();
    assert!(waits(&f)[1].1);
    f.q().mark_dead(round, "no").unwrap();
    assert_eq!(waits(&f), vec![("s".to_string(), false)]);
}

/// The store counts its uses of the connection (an injected fault arms after
/// so many), so these are part of the behaviour the core's fault tests pin.
#[test]
fn the_connection_is_taken_as_often_as_before() {
    let f = File::new();
    let q = f.q();
    let sale = q.enqueue(&op("a", "create_order", Some("t"))).unwrap();
    let item = q.pending().unwrap().remove(0);
    assert_eq!(f.locks_in(|q| drop(q.enqueue(&op("b", "x", None)))), 1);
    assert_eq!(f.locks_in(|q| drop(q.due_for_sync(1, None))), 1);
    // Held, the customer it names, its till.
    assert_eq!(f.locks_in(|q| drop(q.must_wait(&item))), 3);
    assert_eq!(f.locks_in(|q| drop(q.mark_inflight(sale))), 1);
    assert_eq!(f.locks_in(|q| drop(q.mark_acked(sale, None))), 1);
}

#[tokio::test]
async fn a_write_rings_the_pump_and_a_rolled_back_one_does_not() {
    let f = File::new();
    let wake = install_outbox_hooks(&mut f.conn.lock().unwrap()).unwrap();
    let rang = || async {
        tokio::time::timeout(std::time::Duration::from_millis(20), wake.notified())
            .await
            .is_ok()
    };
    assert!(!rang().await);
    let seq = f.q().enqueue(&op("a", "x", None)).unwrap();
    assert!(rang().await, "a queued op");
    f.conn
        .lock()
        .unwrap()
        .execute("INSERT INTO id_map VALUES('a','b','c')", [])
        .unwrap();
    assert!(!rang().await, "another table");
    {
        let mut conn = f.conn.lock().unwrap();
        let tx = conn.transaction().unwrap();
        tx.execute("DELETE FROM outbox WHERE seq=?1", [seq])
            .unwrap();
        tx.rollback().unwrap();
    }
    assert!(!rang().await, "rolled back");
    f.q().mark_retry_no_count(seq, 5).unwrap();
    assert!(rang().await, "a retry set");
}

/// A follower of the queue sees every row once, sent or not, in order, and one
/// that starts late starts at the oldest row that has not gone yet.
#[test]
fn a_follower_starts_at_the_oldest_row_that_has_not_gone() {
    let f = File::new();
    let q = f.q();
    assert_eq!(q.follow_from().unwrap(), 0, "nothing was ever queued");
    let seqs: Vec<i64> = ["a", "b", "c", "d"]
        .iter()
        .map(|id| {
            q.enqueue(&NewOutboxOp {
                id: (*id).into(),
                op_type: "bump_kitchen".into(),
                idempotency_key: (*id).into(),
                payload: "{}".into(),
                event_at: "2026-12-29T10:00:00Z".into(),
                ..Default::default()
            })
            .unwrap()
        })
        .collect();
    let gone = |id: &str| {
        let c = f.conn.lock().unwrap();
        c.execute("UPDATE outbox SET status='acked' WHERE id=?1", [id])
            .unwrap();
    };
    gone("a");
    gone("c");
    assert_eq!(q.follow_from().unwrap(), seqs[1] - 1);
    let ids = |seq, n| -> Vec<String> {
        let rows = q.queued_after(seq, n).unwrap();
        rows.into_iter().map(|r| r.id).collect()
    };
    assert_eq!(ids(seqs[0], 10), ["b", "c", "d"]);
    assert_eq!(ids(seqs[0], 1), ["b"]);
    gone("b");
    gone("d");
    assert_eq!(q.follow_from().unwrap(), seqs[3], "all of it went");
    assert!(ids(seqs[3], 10).is_empty());
}
