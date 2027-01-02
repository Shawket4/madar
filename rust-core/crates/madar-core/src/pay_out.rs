//! What a pay-out was for (owner, 2026-12-12): the cash sheet asks the type
//! of every pay-out (Expense, Stock purchase, Owner withdrawal, Staff
//! payment, Bank deposit) and, for a stock purchase, optionally the
//! inventory item bought. LABELS for the pay-outs analytics and the movement
//! list only: nothing here touches stock, cost or the drawer figures. A
//! pay-out is still `kind = pay_out`, its amount still negative.
//!
//! The label rides the queued `cash_movement` op inside its request
//! (`payout_type`, `payout_item_id`, additive: an untyped movement's wire is
//! unchanged), and the local ledger row, so the movement list and LAN peers
//! show it before the server answers. The item list is the branch feed's
//! inventory items (the waste picker's rows), so it works offline.

use crate::{till, CoreError, MadarCore};

/// One pay-out type the sheet offers, worded in the till's language.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayoutTypeView {
    /// The wire word (`expense`, `stock_purchase`, …).
    pub key: String,
    pub label: String,
}

/// An inventory item a stock purchase may name.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayoutItemView {
    pub id: String,
    pub name: String,
    pub unit: String,
}

/// The i18n key of a pay-out type's word; `None` (not said) is Unspecified.
pub fn payout_type_key(payout_type: Option<&str>) -> String {
    match payout_type.filter(|t| till::PAYOUT_TYPES.contains(t)) {
        Some(t) => format!("cash.payout_type.{t}"),
        None => "cash.payout_type.unspecified".into(),
    }
}

/// How a movement line reads on the Z report and the movement list: a typed
/// pay-out leads with its type (and item), then its note; anything else
/// reads as it always did (the note, else who moved it).
pub fn cash_line_label(
    locale: &str,
    payout_type: Option<&str>,
    item: Option<&str>,
    note: &str,
    moved_by_name: &str,
) -> String {
    let note = note.trim();
    let Some(ty) = payout_type.filter(|t| till::PAYOUT_TYPES.contains(t)) else {
        return if note.is_empty() {
            moved_by_name.to_string()
        } else {
            note.to_string()
        };
    };
    let mut parts = vec![crate::i18n::tr(locale, &payout_type_key(Some(ty)))];
    if let Some(i) = item.map(str::trim).filter(|i| !i.is_empty()) {
        parts.push(i.to_string());
    }
    if !note.is_empty() {
        parts.push(note.to_string());
    }
    parts.join(" · ")
}

/// An inventory item's name from the feed (any branch this device holds),
/// for a peer's stock purchase that names it by id.
pub(crate) fn feed_item_name(store: &crate::store::Store, id: &str) -> Option<String> {
    store
        .with_conn(|c| Ok(feed_item_name_on(c, id)))
        .ok()
        .flatten()
}

/// [`feed_item_name`] on a connection already held (inside a read).
pub(crate) fn feed_item_name_on(c: &rusqlite::Connection, id: &str) -> Option<String> {
    use rusqlite::OptionalExtension as _;
    c.query_row(
        "SELECT data FROM sync_rows WHERE type='ingredient' AND id=?1 LIMIT 1",
        [id],
        |r| r.get::<_, String>(0),
    )
    .optional()
    .ok()
    .flatten()
    .and_then(|d| serde_json::from_str::<serde_json::Value>(&d).ok())
    .and_then(|v| v.get("name").and_then(|n| n.as_str()).map(str::to_string))
}

/// A movement row's label as this till shows it: the type, and a stock
/// purchase's item by its CURRENT name in this device's feed (renamed on
/// the dashboard since the row was written: the server's reports read the
/// new name too), else the name the row carries (review N3).
pub(crate) fn current_label(
    c: &rusqlite::Connection,
    row: &serde_json::Value,
) -> (Option<String>, Option<String>) {
    let (ty, stored) = crate::till::payout_label_of(row);
    let current = (ty.as_deref() == Some("stock_purchase"))
        .then(|| row.get("payout_item_id").and_then(|v| v.as_str()))
        .flatten()
        .and_then(|id| feed_item_name_on(c, id));
    (ty, current.or(stored))
}

impl MadarCore {
    /// [`cash_line_label`] in the till's language: how a movement line reads
    /// on the Z report and in the movement list.
    pub fn cash_line_label(
        &self,
        payout_type: Option<String>,
        item: Option<String>,
        note: String,
        moved_by_name: String,
    ) -> String {
        cash_line_label(
            &self.current_locale(),
            payout_type.as_deref(),
            item.as_deref(),
            &note,
            &moved_by_name,
        )
    }

    /// The pay-out types, in the sheet's order, in the till's language.
    pub fn payout_types(&self) -> Vec<PayoutTypeView> {
        let locale = self.current_locale();
        till::PAYOUT_TYPES
            .iter()
            .map(|t| PayoutTypeView {
                key: (*t).to_string(),
                label: crate::i18n::tr(&locale, &payout_type_key(Some(t))),
            })
            .collect()
    }

    /// The branch's inventory items whose name contains `query`, by name:
    /// what a stock purchase may name. Active, not archived; offline.
    pub fn payout_items(&self, query: String) -> Result<Vec<PayoutItemView>, CoreError> {
        Ok(self
            .waste_ingredients(query)?
            .into_iter()
            .map(|w| PayoutItemView {
                id: w.id,
                name: w.name,
                unit: w.unit,
            })
            .collect())
    }

    /// A pay-out from the cash sheet, saying what it was for. `payout_type` is
    /// one of [`till::PAYOUT_TYPES`]; `item` (a stock purchase only, optional)
    /// is one of [`Self::payout_items`]; `advance_to` tags it as an employee's
    /// expense advance (AV-8). `amount_minor` is positive (the cash that
    /// left). Queued like every movement, so it works offline.
    pub async fn record_pay_out(
        &self,
        amount_minor: i64,
        note: String,
        payout_type: String,
        item: Option<String>,
        advance_to: Option<String>,
    ) -> Result<till::CashMovementView, CoreError> {
        let label = self.pay_out_label(payout_type, item)?;
        self.record_cash_movement_tagged(
            -amount_minor.abs(),
            note,
            Some("pay_out".into()),
            None,
            advance_to,
            label,
        )
        .await
    }

    /// What a pay-out was for, checked.
    pub(crate) fn pay_out_label(
        &self,
        payout_type: String,
        item: Option<String>,
    ) -> Result<till::PayOutLabel, CoreError> {
        let locale = self.current_locale();
        let payout_type = payout_type.trim().to_string();
        if !till::PAYOUT_TYPES.contains(&payout_type.as_str()) {
            return Err(CoreError::Validation {
                field: "payout_type".into(),
                detail: crate::i18n::tr(&locale, "cash.payout_type_required"),
            });
        }
        let item = item.map(|i| i.trim().to_string()).filter(|i| !i.is_empty());
        let item = match item {
            Some(id) if payout_type == "stock_purchase" => {
                uuid::Uuid::parse_str(&id).map_err(|_| CoreError::Validation {
                    field: "payout_item".into(),
                    detail: crate::i18n::tr(&locale, "cash.payout_item_hint"),
                })?;
                let name = feed_item_name(&self.store, &id);
                Some((id, name))
            }
            // Only a stock purchase names an item; any other type drops it.
            _ => None,
        };
        Ok(till::PayOutLabel {
            named: None,
            payout_type: Some(payout_type),
            item,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testkit;
    use serde_json::json;

    const MILK: &str = "00000000-0000-4000-8000-00000000f001";

    fn seed_milk(core: &MadarCore) {
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES('ingredient',?1,?2,1,?3)",
                    rusqlite::params![
                        MILK,
                        testkit::BRANCH,
                        json!({ "id": MILK, "name": "Milk", "unit": "l", "is_active": true }).to_string()
                    ],
                )?;
                Ok(())
            })
            .unwrap();
    }

    fn queued_requests(core: &MadarCore) -> Vec<serde_json::Value> {
        core.store
            .pending()
            .unwrap()
            .into_iter()
            .filter(|i| i.op_type == "cash_movement")
            .map(|i| {
                serde_json::from_str::<serde_json::Value>(&i.payload).unwrap()["request"].clone()
            })
            .collect()
    }

    /// A pay-out from the sheet carries its type and item on the queued op
    /// and the local row: the movement list and the till report show them
    /// offline, and the drawer figures are exactly what they were.
    #[tokio::test]
    async fn a_pay_out_queues_its_label_and_the_figures_do_not_move() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        seed_milk(&core);
        core.open_till(10_000, None).await.unwrap();
        assert_eq!(
            core.payout_types()
                .iter()
                .map(|t| t.key.as_str())
                .collect::<Vec<_>>(),
            till::PAYOUT_TYPES.to_vec()
        );
        assert_eq!(core.payout_items("mil".into()).unwrap()[0].name, "Milk");

        let mv = core
            .record_pay_out(
                3_000,
                "weekly".into(),
                "stock_purchase".into(),
                Some(MILK.into()),
                None,
            )
            .await
            .unwrap();
        assert_eq!((mv.amount_minor, mv.kind.as_str()), (-3_000, "pay_out"));
        assert_eq!(mv.payout_type.as_deref(), Some("stock_purchase"));
        assert_eq!(mv.payout_item_name.as_deref(), Some("Milk"));

        let sent = queued_requests(&core);
        assert_eq!(sent[0]["payout_type"], json!("stock_purchase"));
        assert_eq!(sent[0]["payout_item_id"], json!(MILK));
        assert_eq!(sent[0]["amount"], json!(-3_000));

        let listed = core.list_cash_movements().await.unwrap();
        assert_eq!(listed[0].payout_type.as_deref(), Some("stock_purchase"));
        assert_eq!(listed[0].payout_item_name.as_deref(), Some("Milk"));

        let report = core.till_report().await.unwrap();
        assert_eq!(report.cash_out_minor, 3_000, "cash out is still cash out");
        assert_eq!(report.expected_cash_minor, 7_000);
        assert_eq!(
            report.cash_movements[0].payout_type.as_deref(),
            Some("stock_purchase")
        );
        assert_eq!(
            report.cash_movements[0].payout_item_name.as_deref(),
            Some("Milk")
        );
    }

    /// Review N3: an item renamed on the dashboard reads by its current name
    /// on the till too, as the server's reports read it (the row keeps the
    /// name it was written with only as a fallback).
    #[tokio::test]
    async fn a_renamed_item_reads_by_its_current_name() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        seed_milk(&core);
        core.open_till(0, None).await.unwrap();
        core.record_pay_out(
            500,
            "weekly".into(),
            "stock_purchase".into(),
            Some(MILK.into()),
            None,
        )
        .await
        .unwrap();
        core.store
            .with_conn(|c| {
                c.execute(
                    "UPDATE sync_rows SET data = ?1 WHERE type = 'ingredient' AND id = ?2",
                    rusqlite::params![
                        json!({ "id": MILK, "name": "Whole milk", "unit": "l", "is_active": true })
                            .to_string(),
                        MILK
                    ],
                )?;
                Ok(())
            })
            .unwrap();
        let listed = core.list_cash_movements().await.unwrap();
        assert_eq!(listed[0].payout_item_name.as_deref(), Some("Whole milk"));
        let report = core.till_report().await.unwrap();
        assert_eq!(
            report.cash_movements[0].payout_item_name.as_deref(),
            Some("Whole milk")
        );
    }

    /// A movement that says nothing (a pay-in, the old pay-out call) puts no
    /// label key on the wire: the replay envelope is byte-for-byte today's.
    #[tokio::test]
    async fn an_untyped_movement_sends_exactly_what_it_did() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        core.open_till(0, None).await.unwrap();
        core.record_cash_movement(-500, "ice".into(), Some("pay_out".into()), None)
            .await
            .unwrap();
        core.record_cash_movement(800, "float".into(), Some("pay_in".into()), None)
            .await
            .unwrap();
        for r in queued_requests(&core) {
            let r = r.as_object().unwrap();
            assert!(
                !r.contains_key("payout_type") && !r.contains_key("payout_item_id"),
                "{r:?}"
            );
        }
        let listed = core.list_cash_movements().await.unwrap();
        assert!(listed
            .iter()
            .all(|m| m.payout_type.is_none() && m.payout_item_name.is_none()));
    }

    /// The type is required and must be one of the five; only a stock
    /// purchase keeps an item.
    #[tokio::test]
    async fn the_type_is_required_and_only_a_stock_purchase_names_an_item() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        seed_milk(&core);
        core.open_till(0, None).await.unwrap();
        for bad in ["", "bribe"] {
            let e = core
                .record_pay_out(100, "x".into(), bad.into(), None, None)
                .await
                .unwrap_err();
            assert!(
                matches!(e, CoreError::Validation { ref field, .. } if field == "payout_type"),
                "{bad}: {e:?}"
            );
        }
        assert!(
            queued_requests(&core).is_empty(),
            "nothing refused was queued"
        );
        let mv = core
            .record_pay_out(100, "gas".into(), "expense".into(), Some(MILK.into()), None)
            .await
            .unwrap();
        assert_eq!(
            (mv.payout_type.as_deref(), mv.payout_item_name.as_deref()),
            (Some("expense"), None)
        );
        let sent = queued_requests(&core);
        assert!(sent[0].get("payout_item_id").is_none(), "{:?}", sent[0]);
    }

    /// LAN: a peer's typed pay-out becomes the row it stands for here, with
    /// its label (the item named from this device's own feed).
    #[tokio::test]
    async fn a_peers_typed_pay_out_keeps_its_label_here() {
        let a = testkit::offline_core("http://127.0.0.1:1", "").await;
        let b = testkit::offline_core("http://127.0.0.1:1", "").await;
        seed_milk(&a);
        seed_milk(&b);
        let till = a.open_till(0, None).await.unwrap().till.unwrap();
        a.record_pay_out(
            2_000,
            "shipment".into(),
            "stock_purchase".into(),
            Some(MILK.into()),
            None,
        )
        .await
        .unwrap();
        for item in a
            .store
            .pending()
            .unwrap()
            .into_iter()
            .filter(|i| i.op_type == "cash_movement")
        {
            let (env, _) = a.replay_envelope(&item).map_err(|_| "envelope").unwrap();
            assert_eq!(env["request"]["payout_type"], json!("stock_purchase"));
            crate::mirror_replay_op(&b.store, &env.to_string());
        }
        let raw: String = b
            .store
            .with_conn(|c| {
                Ok(c.query_row(
                    "SELECT raw FROM ledger_cash WHERE till_id=?1",
                    [&till.id],
                    |r| r.get(0),
                )?)
            })
            .unwrap();
        let row: serde_json::Value = serde_json::from_str(&raw).unwrap();
        assert_eq!(
            till::payout_label_of(&row),
            (Some("stock_purchase".into()), Some("Milk".into()))
        );
    }

    /// A server feed row: the label read the same way; a word this till does
    /// not know, or an item on anything but a stock purchase, reads as none.
    #[test]
    fn a_feed_rows_label_reads_only_what_this_till_knows() {
        let label = |v: serde_json::Value| till::payout_label_of(&v);
        assert_eq!(
            label(json!({ "payout_type": "owner_withdrawal", "payout_item_name": null })),
            (Some("owner_withdrawal".into()), None)
        );
        assert_eq!(label(json!({ "payout_type": "a-new-word" })), (None, None));
        assert_eq!(
            label(json!({ "payout_type": "expense", "payout_item_name": "Milk" })),
            (Some("expense".into()), None)
        );
        assert_eq!(
            label(json!({ "amount": -100 })),
            (None, None),
            "an older server's row"
        );
    }

    #[test]
    fn a_typed_line_leads_with_its_type_and_an_untyped_one_reads_as_before() {
        assert_eq!(
            cash_line_label("en", Some("stock_purchase"), Some("Milk"), "weekly", "Mona"),
            "Stock purchase · Milk · weekly"
        );
        assert_eq!(
            cash_line_label("en", Some("owner_withdrawal"), None, " ", "Mona"),
            "Owner withdrawal"
        );
        assert_eq!(
            cash_line_label("ar", Some("bank_deposit"), None, "", "Mona"),
            "إيداع في البنك"
        );
        assert_eq!(cash_line_label("en", None, None, "ice", "Mona"), "ice");
        assert_eq!(cash_line_label("en", None, None, "", "Mona"), "Mona");
        // A word from a newer server never shows raw.
        assert_eq!(
            cash_line_label("en", Some("tips_out"), None, "x", "Mona"),
            "x"
        );
    }

    #[test]
    #[cfg_attr(feature = "edition", ignore = "the edition: it has no pay-out types")]
    fn every_type_has_words_in_both_languages() {
        for t in till::PAYOUT_TYPES.iter().map(|t| Some(*t)).chain([None]) {
            let key = payout_type_key(t);
            for lang in ["en", "ar"] {
                assert_ne!(crate::i18n::tr(lang, &key), key, "{lang} {key}");
            }
            assert_ne!(
                crate::i18n::tr("en", &key),
                crate::i18n::tr("ar", &key),
                "{key}"
            );
        }
        for key in [
            "cash.payout_type",
            "cash.payout_type_required",
            "cash.payout_item",
            "cash.payout_item_hint",
            "cash.payout_item_none",
            "cash.payout_item_search",
            "cash.payout_item_empty",
        ] {
            assert_ne!(
                crate::i18n::tr("ar", key),
                crate::i18n::tr("en", key),
                "{key}"
            );
        }
    }
}
