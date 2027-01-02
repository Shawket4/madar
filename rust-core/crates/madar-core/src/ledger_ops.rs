//! The money screens' reads on `MadarCore`: the ledger rows, and nothing else.
//!
//! No read here waits on the network. A read returns what this device holds at
//! once; when the device does not hold a till completely (a past till from
//! before its first snapshot, a till opened on another device that has not been
//! pulled yet) the rows are filled IN THE BACKGROUND, under a short timeout, and
//! a table change re-reads the screen. The one exception is a sale this device
//! has never seen (its detail, its refunds): there is nothing local to show, so
//! it is fetched online under [`FETCH_TIMEOUT`] or refused offline.

use madar_time::ext::*;
use std::time::Duration;

use madar_api::apis::{orders_api, refunds_api, tills_api};

use crate::approvals::ApprovalView;
use crate::error::CoreError;
use crate::ledger::views;
use crate::{changes, net, orders, parity, till, MadarCore};

/// The longest a screen read's own network call may take: a sale never seen
/// here, and the reads that are online by nature (a points balance, a search
/// across tills). The HTTP client's own limit is 20 s; no screen waits that.
pub(crate) const FETCH_TIMEOUT: Duration = Duration::from_secs(5);

/// A screen read's network call under [`FETCH_TIMEOUT`]: the server's answer,
/// its error, or `Offline` when it did not answer in time.
pub(crate) async fn within<T, E>(
    call: impl std::future::Future<Output = Result<T, madar_api::apis::Error<E>>>,
) -> Result<T, CoreError> {
    match tokio::time::timeout(FETCH_TIMEOUT, call).await {
        Ok(r) => r.map_err(net::map_api_error),
        Err(_) => Err(CoreError::Offline {
            detail: "the server did not answer in time".into(),
        }),
    }
}
/// The longest a background fill of a till may take before it is abandoned.
pub(crate) const FILL_TIMEOUT: Duration = Duration::from_secs(15);
/// The server's answer where the shop hides a closed till's expected cash from
/// the person asking (`till_close_report`, owner 2026-12-29).
const FIGURES_HIDDEN: &str = "TILL_FIGURES_HIDDEN";

fn report_withheld<E>(e: &madar_api::apis::Error<E>) -> bool {
    matches!(e, madar_api::apis::Error::ResponseError(r)
        if net::extract_error_code(&r.content).as_deref() == Some(FIGURES_HIDDEN))
}

/// What a fill of a till brought.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Fill {
    /// Its sales and its report.
    Done,
    /// Its sales; the server keeps the report from this person.
    Withheld,
    Failed,
}

/// How often one till may be filled in the background.
pub(crate) const FILL_EVERY_MS: i64 = 30_000;
const K_FILL_ASKED: &str = "ledger:fill_asked:";
/// The one check of [`MadarCore::confirm_till_soon`], among the fills.
const CONFIRMING: &str = "confirming";
/// How long before each try of it.
const CONFIRM_WAITS: [Duration; 4] = if cfg!(test) {
    waits([0, 100, 200, 400])
} else {
    waits([0, 5_000, 15_000, 45_000])
};
const fn waits(ms: [u64; 4]) -> [Duration; 4] {
    [
        Duration::from_millis(ms[0]),
        Duration::from_millis(ms[1]),
        Duration::from_millis(ms[2]),
        Duration::from_millis(ms[3]),
    ]
}

impl MadarCore {
    pub(crate) fn online(&self) -> bool {
        self.current_session().map(|s| s.online).unwrap_or(false)
    }

    fn held_current_till(&self) -> Result<till::TillView, CoreError> {
        till::current(&self.store)?.ok_or_else(|| CoreError::Validation {
            field: "till".into(),
            detail: "no till".into(),
        })
    }

    /// Fill a till this device does not hold completely from the server — its
    /// sales and its report — in the background, abandoned after
    /// [`FILL_TIMEOUT`]. The screens re-read on the table change it emits. A
    /// no-op offline and for a complete till. A filled till is filled again only
    /// once the FEED has moved it since (a refund or a drawer movement against it
    /// arrived): an unchanged till is never asked twice. A failed fill may be
    /// tried again after [`FILL_EVERY_MS`], and only when a screen asks.
    pub(crate) fn fill_till_soon(&self, till_id: &str) {
        let newest = views::newest_seq(&self.store, till_id).unwrap_or(0);
        if views::till_complete(&self.store, till_id)
            || !self.online()
            || self
                .scheduler
                .manual
                .load(std::sync::atomic::Ordering::SeqCst)
            || self.branch_fills.till_filled(till_id, newest)
            || self.report_kept_from_me(till_id, newest)
        {
            return;
        }
        let key = format!("{K_FILL_ASKED}{till_id}");
        let now = madar_time::OffsetDateTime::now_utc().unix_millis();
        let last = self
            .store
            .kv_get(&key)
            .ok()
            .flatten()
            .and_then(|v| v.parse::<i64>().ok())
            .unwrap_or(0);
        // The gate spaces RETRIES of a fill that failed; a till the feed moved
        // since its last good fill is filled again at once.
        if now - last < FILL_EVERY_MS && !self.branch_fills.till_ever_filled(till_id) {
            return;
        }
        let (Some(me), Ok(handle)) = (self.self_arc(), tokio::runtime::Handle::try_current())
        else {
            return;
        };
        if !self.branch_fills.begin_fill(till_id) {
            return;
        }
        let _ = self.store.kv_put(&key, &now.to_string());
        let till_id = till_id.to_string();
        handle.spawn(async move {
            me.fill_till_within(&till_id, FILL_TIMEOUT).await;
            me.branch_fills.end_fill(&till_id);
        });
    }

    /// Someone is looking at a till that has nothing waiting, and the figures
    /// are not confirmed: ask the server now, not at the next ten-minute check.
    /// Never awaited: the caller shows what the rows add up to, and the change
    /// it announces has the screen read again. One check at a time, a few
    /// tries, then none until somebody looks again.
    fn confirm_till_soon(&self, till_id: &str) {
        if !self.can_confirm(till_id)
            || self
                .scheduler
                .manual
                .load(std::sync::atomic::Ordering::SeqCst)
        {
            return;
        }
        let (Some(me), Ok(handle)) = (self.self_arc(), tokio::runtime::Handle::try_current())
        else {
            return;
        };
        if !self.branch_fills.begin_fill(CONFIRMING) {
            return;
        }
        let till_id = till_id.to_string();
        handle.spawn(async move {
            for wait in CONFIRM_WAITS {
                tokio::time::sleep(wait).await;
                if !me.can_confirm(&till_id) {
                    break;
                }
                let _ = tokio::time::timeout(FETCH_TIMEOUT, me.parity_check_till(&till_id)).await;
            }
            me.branch_fills.end_fill(CONFIRMING);
            if matches!(views::server_authority(&me.store, &till_id), Ok(Some(_))) {
                me.store.emit_changes([changes::TILLS]);
            }
        });
    }

    /// Online, everything of the till sent and seen in the feed, and the
    /// server's report of it neither here already nor kept from this person.
    fn can_confirm(&self, till_id: &str) -> bool {
        let newest = views::newest_seq(&self.store, till_id).unwrap_or(0);
        self.online()
            && !self.report_kept_from_me(till_id, newest)
            && views::figures(&self.store, till_id)
                .ok()
                .flatten()
                .is_some_and(|f| f.complete && f.unsynced == 0 && f.unconfirmed == 0)
            && !matches!(views::server_authority(&self.store, till_id), Ok(Some(_)))
    }

    /// Did the server already keep this till's report from the signed-in
    /// person? Asked again once the feed moves the till or their rule.
    fn report_kept_from_me(&self, till_id: &str, newest: i64) -> bool {
        let rule = self.till_close_report();
        self.current_session().is_some_and(|s| {
            self.branch_fills
                .till_withheld(till_id, &s.user_id, newest, &rule)
        })
    }

    async fn fill_till_within(&self, till_id: &str, limit: Duration) {
        // What the feed holds for the till as the fill starts: a move that
        // lands while it runs is newer, and asks for one more fill.
        let at = views::newest_seq(&self.store, till_id).unwrap_or(0);
        let person = self.current_session().map(|s| s.user_id);
        match tokio::time::timeout(limit, self.fill_till(till_id)).await {
            Ok(Fill::Done) => self.branch_fills.mark_till_filled(till_id, at),
            Ok(Fill::Withheld) => {
                if let Some(p) = person {
                    self.branch_fills.mark_till_withheld(
                        till_id,
                        &p,
                        at,
                        &self.till_close_report(),
                    );
                }
            }
            _ => {}
        }
    }

    /// A past till whose sales never came to this device: fetched now, under
    /// [`FETCH_TIMEOUT`], as a sale never seen here is. `true` when they are
    /// still missing (offline, or the server did not give them).
    async fn past_sales_missing(&self, till_id: &str) -> Result<bool, CoreError> {
        if !views::till_sales_missing(&self.store, till_id)? {
            return Ok(false);
        }
        // Its sales came, none, and only the report is kept back: a till
        // without sales, not one that is not here yet. Said before asking too:
        // a fill tells the screens to read again, and each read would ask.
        let kept = || {
            let newest = views::newest_seq(&self.store, till_id).unwrap_or(0);
            self.report_kept_from_me(till_id, newest)
        };
        if kept() {
            return Ok(false);
        }
        if self.online() {
            self.fill_till_within(till_id, FETCH_TIMEOUT).await;
        }
        if kept() {
            return Ok(false);
        }
        views::till_sales_missing(&self.store, till_id)
    }

    /// The server's report for a till, carrying a one-time manager-PIN unlock
    /// when one is given.
    ///
    /// Since the server enforces the widened `till.cash_spot_check` (owner,
    /// 2026-09-19), an OPEN till's figures are refused to a person without the
    /// grant unless the request carries the unlock the manager just minted
    /// here — the SAME approval the spot view is recorded with, verified
    /// server-side exactly as `POST /tills/{id}/spot-views` verifies it. A
    /// CLOSED till's finished report never needs one: it comes, or it is kept
    /// from this person for good (`TILL_FIGURES_HIDDEN`), which
    /// is why the background mirror and the parity guard pass `None` and are
    /// unaffected for every till they legitimately hold.
    #[allow(
        clippy::result_large_err,
        reason = "the generated API client's own error type, as every call returns it"
    )]
    pub(crate) async fn fetch_till_report(
        &self,
        till_id: &str,
        unlock: Option<&ApprovalView>,
    ) -> Result<
        madar_api::models::TillReportResponse,
        madar_api::apis::Error<tills_api::GetTillReportError>,
    > {
        tills_api::get_till_report(
            &self.api.config(),
            tills_api::GetTillReportParams {
                till_id: till_id.to_string(),
                x_madar_approval: unlock.map(|a| crate::approvals::approval_wire(a).to_string()),
            },
        )
        .await
    }

    /// The fill itself: every page of the till's sales into rows, and the
    /// server's report stored for it. A report stored before is never touched
    /// by one the server keeps back.
    pub(crate) async fn fill_till(&self, till_id: &str) -> Fill {
        let Ok(branch) = self.session_branch_id() else {
            return Fill::Failed;
        };
        let mut done = Fill::Done;
        if let Some(list) = self.fetch_shift_order_models(&branch, till_id).await {
            let rows: Vec<serde_json::Value> = list
                .iter()
                .filter_map(|o| serde_json::to_value(o).ok())
                .map(|mut v| {
                    v["till_id"] = serde_json::json!(till_id);
                    v
                })
                .collect();
            if views::store_fetched_orders(&self.store, &rows).is_ok() {
                self.store.emit_changes([changes::ORDERS]);
            }
        } else {
            done = Fill::Failed;
        }
        match self.fetch_till_report(till_id, None).await {
            Ok(report) => {
                crate::timefmt::remember_payload_tz(&self.store, &report.timezone);
                if views::put_till_report(&self.store, till_id, &report).is_ok() {
                    self.store.emit_changes([changes::TILLS]);
                }
            }
            Err(e) if done == Fill::Done && report_withheld(&e) => done = Fill::Withheld,
            Err(_) => done = Fill::Failed,
        }
        done
    }

    /// The current till's sales — queued, failed and synced — newest first.
    pub async fn list_till_orders(&self) -> Result<Vec<orders::OrderSummaryView>, CoreError> {
        let t = till::current(&self.store)?.ok_or_else(|| CoreError::Validation {
            field: "shift".into(),
            detail: "no shift".into(),
        })?;
        self.fill_till_soon(&t.id);
        views::till_orders(&self.store, &t.id)
    }

    /// A past till's sales (the history expansion). Sales that never came here
    /// are an error, not a till without sales.
    pub async fn list_orders_for_till(
        &self,
        till_id: String,
    ) -> Result<Vec<orders::OrderSummaryView>, CoreError> {
        if self.past_sales_missing(&till_id).await? {
            let detail = "this till's sales are not on this device yet".into();
            return Err(if self.online() {
                CoreError::Transient { detail }
            } else {
                CoreError::Offline { detail }
            });
        }
        self.fill_till_soon(&till_id);
        views::till_orders(&self.store, &till_id)
    }

    /// A sale's full record: stored locally (every sale this device rang, every
    /// sale in the feed's window, every sale opened here before), else fetched
    /// online under [`FETCH_TIMEOUT`] and stored. Offline, a sale never seen here
    /// has no record to show, and the error says so.
    pub(crate) async fn order_full_for(
        &self,
        order_id: &str,
    ) -> Result<madar_api::models::OrderFull, CoreError> {
        if let Some(full) = views::order_full(&self.store, order_id)? {
            return Ok(full);
        }
        let not_here = || CoreError::Offline {
            detail: "this sale is not on this device yet — open it once online".into(),
        };
        if !self.online() {
            return Err(not_here());
        }
        let config = self.api.config();
        let o = within(orders_api::get_order(
            &config,
            orders_api::GetOrderParams {
                order_id: order_id.to_string(),
            },
        ))
        .await?;
        crate::timefmt::remember_tz(
            &self.store,
            o.timezone.clone().flatten().as_deref().unwrap_or(""),
        );
        if let Ok(v) = serde_json::to_value(crate::api_compat::order_full(o.clone())) {
            let _ = self
                .store
                .with_conn(|c| crate::ledger::fold::put_order_detail(c, order_id, &v));
        }
        Ok(o)
    }

    /// The report a till's rows give, whether or not the device holds it all:
    /// the server's when it is the authority, the stored server report for a
    /// till not held completely, else what the rows add up to.
    fn report_now(&self, till_id: &str) -> Result<Option<till::TillReportView>, CoreError> {
        let mut report = self.report_as_held(till_id)?;
        if let Some(r) = report.as_mut() {
            self.mark_report_payouts(till_id, r)?;
        }
        Ok(report)
    }

    fn report_as_held(&self, till_id: &str) -> Result<Option<till::TillReportView>, CoreError> {
        let label = |m: &str| self.payment_method_label(m.to_string());
        if views::till_complete(&self.store, till_id) {
            return Ok(views::till_report(&self.store, till_id, &label)?
                .map(|r| self.with_server_authority(till_id, r)));
        }
        self.fill_till_soon(till_id);
        if let Some(report) = views::stored_till_report(&self.store, till_id) {
            // The server's figures for a till not held here, plus what this
            // device has not sent yet (the server's copy cannot hold it). They
            // are the server's while online with nothing queued; otherwise they
            // are the last ones it gave.
            let queued_cash = crate::checkout::queued_cash_total_for(&self.store, till_id)?;
            let queued = self.queued_movement_lines(till_id)?;
            return Ok(Some(
                if self.online() && queued_cash == 0 && queued.is_empty() {
                    till::report_view(&report, 0, &label)
                } else {
                    till::cached_report_view(&report, queued_cash, queued, &label)
                },
            ));
        }
        // A closed till's rows here are not all of it: its drawer movements and
        // refunds may be missing, and a verdict on the count would be wrong.
        if views::till_report_missing(&self.store, till_id)? {
            return Ok(None);
        }
        views::till_report_rows(&self.store, till_id, &label)
    }

    /// Drawer movements of a till still in the outbox, as report lines.
    fn queued_movement_lines(
        &self,
        till_id: &str,
    ) -> Result<Vec<till::TillReportCashLine>, CoreError> {
        let teller = self
            .current_session()
            .map(|s| s.display_name)
            .unwrap_or_default();
        Ok(self
            .store
            .list_active_for_till(till_id)?
            .into_iter()
            .filter(|i| i.status != "dead")
            .filter_map(|i| {
                if i.op_type == crate::giveback::PAY_OUT {
                    return self.queued_pay_out(&i, &teller);
                }
                if i.op_type != "cash_movement" {
                    return None;
                }
                serde_json::from_str::<till::CashMovementCommand>(&i.payload)
                    .ok()
                    .map(|cmd| till::TillReportCashLine {
                        id: i.id.clone(),
                        payout: None,
                        cash_minor: cmd.request.amount,
                        legs: Vec::new(),
                        amount_minor: cmd.request.amount,
                        note: cmd.request.note,
                        moved_by_name: teller.clone(),
                        created_at: i.event_at.clone(),
                        payout_type: cmd.request.payout_type.flatten().map(|t| t.to_string()),
                        payout_item_name: cmd.request.payout_item_id.flatten().and_then(|u| {
                            crate::pay_out::feed_item_name(&self.store, &u.to_string())
                        }),
                    })
            })
            .collect())
    }

    /// The current till's Z report (drives the close count).
    pub async fn till_report(&self) -> Result<till::TillReportView, CoreError> {
        let t = self.held_current_till()?;
        self.report_or_why(&t.id).await
    }

    /// A till's report. One not here yet is waited for online, under
    /// [`FETCH_TIMEOUT`]; without it the error says why: hidden from this
    /// person (`Forbidden`), or not on this device yet.
    async fn report_or_why(&self, till_id: &str) -> Result<till::TillReportView, CoreError> {
        let kept = || {
            let newest = views::newest_seq(&self.store, till_id).unwrap_or(0);
            self.report_kept_from_me(till_id, newest)
        };
        let hide = self.till_close_report() == "hide";
        // Refused before, though this device's rule says "show": the server's
        // may be "show" again by now, so a person who asks is answered by it.
        if views::till_report_missing(&self.store, till_id)? && self.online() && !(hide && kept()) {
            self.fill_till_within(till_id, FETCH_TIMEOUT).await;
        }
        if let Some(report) = self.report_now(till_id)? {
            return Ok(report);
        }
        if views::till_report_missing(&self.store, till_id)? && (hide || kept()) {
            return Err(self.figures_hidden());
        }
        Err(CoreError::Validation {
            field: "till".into(),
            detail: "this till is not on this device yet".into(),
        })
    }

    /// Any till's Z report (the history reprint).
    pub async fn till_report_for(
        &self,
        till_id: String,
    ) -> Result<till::TillReportView, CoreError> {
        self.report_or_why(&till_id).await
    }

    /// The current till's drawer movements.
    pub async fn list_cash_movements(&self) -> Result<Vec<till::CashMovementView>, CoreError> {
        let t = self.held_current_till()?;
        self.fill_till_soon(&t.id);
        let mut rows = views::cash_movements(&self.store, &t.id)?;
        self.mark_payouts(&t.id, &mut rows)?;
        Ok(rows)
    }

    /// What closing will check: every method used, the cash line carrying the
    /// drawer — computed from the rows, so it is the same figure offline.
    pub async fn close_till_preview(&self) -> Result<till::CloseTillPreviewView, CoreError> {
        let t = till::current(&self.store)?
            .filter(|t| t.is_open)
            .ok_or_else(|| CoreError::Validation {
                field: "till".into(),
                detail: "no open till".into(),
            })?;
        self.fill_till_soon(&t.id);
        self.confirm_till_soon(&t.id);
        let label = |m: &str| self.payment_method_label(m.to_string());
        let Some((expected, methods, confirmed)) =
            views::close_methods(&self.store, &t.id, &label)?
        else {
            return Err(CoreError::Validation {
                field: "till".into(),
                detail: "this till is not on this device yet".into(),
            });
        };
        let lan_others = self
            .lan
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
            .map(|r| {
                r.branch_open_tills()
                    .iter()
                    .filter(|(_, bt)| bt.till_id != t.id)
                    .count()
            })
            .unwrap_or(0);
        let others = views::other_open_tills(&self.store, &t.branch_id, &t.id)? + lan_others;
        let notice = self.local_open_bills_notice(&t.branch_id);
        let warning = till::last_till_warning(
            others,
            notice.as_ref().map(|n| n.open_bills_count).unwrap_or(0),
            notice
                .as_ref()
                .map(|n| n.open_bills_amount_minor)
                .unwrap_or(0),
            notice.as_ref().map(|n| n.seated_tables_count).unwrap_or(0),
        );
        let authority = views::till_complete(&self.store, &t.id)
            && matches!(views::server_authority(&self.store, &t.id), Ok(Some(_)));
        Ok(till::CloseTillPreviewView {
            till: t,
            expected_cash_minor: expected,
            methods,
            last_till_warning: warning,
            // The figures are this device's; they are the server's only when the
            // stored server report is the authority for the till.
            from_server: confirmed && authority,
            figures_hidden: false,
        })
    }

    /// Past tills at the branch, newest first.
    pub async fn list_tills(&self) -> Result<Vec<till::TillSummaryView>, CoreError> {
        let branch = self.session_branch_id()?;
        let mut list = views::tills(&self.store, &branch)?;
        // The feed's till rows leave the branch name out (the feed IS one
        // branch); every till listed here is this branch's.
        if let Some(name) = self.branch_name_local(&branch) {
            for t in list.iter_mut().filter(|t| t.branch_name.is_none()) {
                t.branch_name = Some(name.clone());
            }
        }
        Ok(list)
    }

    /// What has been given back against one sale. A sale held here is read from
    /// the rows. A sale this device has never seen (a search result from
    /// another till) is asked of the server under [`FETCH_TIMEOUT`], with this
    /// device's queued refunds taken off; offline it cannot be answered.
    pub async fn list_order_refunds(
        &self,
        order_id: String,
    ) -> Result<orders::OrderRefundsView, CoreError> {
        if let Some(v) = views::order_refunds(&self.store, &order_id)? {
            return Ok(self.combos_whole(v));
        }
        if !self.online() {
            return Err(CoreError::Offline {
                detail: "this sale is not on this device yet — its refunds need a connection"
                    .into(),
            });
        }
        let config = self.api.config();
        let r = within(refunds_api::list_order_refunds(
            &config,
            refunds_api::ListOrderRefundsParams { order_id },
        ))
        .await?;
        Ok(self.combos_whole(self.with_pending_refunds(orders::order_refunds_view(&r))))
    }

    /// The server books a combo's units as its header for nothing and each part
    /// for its share; here it is one line again, as it was sold.
    fn combos_whole(&self, mut v: orders::OrderRefundsView) -> orders::OrderRefundsView {
        if v.refunds.iter().any(|r| r.lines.len() > 1) {
            if let Ok(Some(full)) = views::order_full(&self.store, &v.order_id) {
                for r in &mut v.refunds {
                    orders::combos_in_one(&full, &mut r.lines);
                }
            }
        }
        v
    }

    /// The sale's lines and how many units of each may still be refunded —
    /// the refund sheet's item picker. Earlier refunds, queued ones included,
    /// are taken off.
    pub async fn refundable_lines(
        &self,
        order_id: String,
    ) -> Result<Vec<orders::RefundableLineView>, CoreError> {
        if let Some((row, lines)) = self.waiting_sale(&order_id)? {
            let refunds = self.list_order_refunds(order_id).await?;
            return Ok(orders::refundable_unsent(&row, lines, &refunds));
        }
        let full = self.order_full_for(&order_id).await?;
        let refunds = self.list_order_refunds(order_id).await?;
        Ok(orders::refundable_lines(
            &full,
            &refunds,
            &self.current_locale(),
        ))
    }

    /// Every refund issued from a till's drawer.
    pub async fn list_till_refunds(
        &self,
        till_id: String,
    ) -> Result<orders::TillRefundsView, CoreError> {
        self.fill_till_soon(&till_id);
        views::till_refunds(&self.store, &till_id)
    }

    /// The branch's name as this device holds it: the synced branch settings,
    /// else the name the device was bound with.
    pub(crate) fn branch_name_local(&self, branch: &str) -> Option<String> {
        crate::sync_pull::rows_of_type(&self.store, branch, "branch_settings")
            .into_iter()
            .find(|v| v.get("id").and_then(serde_json::Value::as_str) == Some(branch))
            .and_then(|v| {
                v.get("name")
                    .and_then(serde_json::Value::as_str)
                    .map(str::to_string)
            })
            .or_else(|| crate::device::load(&self.store).branch_name)
            .filter(|n| !n.trim().is_empty())
    }

    /// The notice of the bills on this till's own board: the synced rows with
    /// the work waiting here applied (no network).
    pub(crate) fn local_open_bills_notice(
        &self,
        branch: &str,
    ) -> Option<till::OpenBillsNoticeView> {
        let bills: Vec<till::LocalBill> = self
            .bills_waiting()
            .and_then(|w| {
                self.lay_over(w, &crate::feed_reads::open_ticket_rows(&self.store, branch))
            })
            .unwrap_or_default()
            .into_iter()
            .map(|t| till::LocalBill {
                opened_at: t.opened_at,
                amount_minor: t.subtotal_minor,
            })
            .collect();
        let seated = self
            .floor_layout()
            .map(|l| l.tables.iter().filter(|t| t.status == "seated").count() as i64)
            .unwrap_or(0);
        let hours = crate::sync_pull::old_bill_hours(&self.store, branch);
        till::local_open_bills_notice(
            &bills,
            seated,
            hours,
            None,
            madar_time::OffsetDateTime::now_utc(),
        )
    }

    /// Once per branch, after its first complete snapshot: bring the past tills
    /// the snapshot window does not reach into rows (the history list and its
    /// reprints then work offline). Online, best-effort, never blocks.
    pub(crate) async fn backfill_till_history(&self, branch: &str) {
        let flag = format!("ledger:history_backfilled:{branch}");
        // Once per snapshot: each one starts the rows over at its own window
        // (a long sleep, "Rebuild from server").
        let snapshot = self
            .store
            .kv_get(&format!("{}{branch}", crate::sync_pull::K_LAST_FULL))
            .ok()
            .flatten()
            .unwrap_or_default();
        if self.store.kv_get(&flag).ok().flatten().as_deref() == Some(snapshot.as_str()) {
            return;
        }
        // One attempt per person and session: a failed backfill waits for the
        // next launch rather than riding every pull.
        let who = self
            .current_session()
            .map(|s| s.user_id)
            .unwrap_or_default();
        if !self
            .branch_fills
            .first_attempt(&format!("{flag}:{who}:{snapshot}"))
        {
            return;
        }
        let Ok(page) = tills_api::list_tills(
            &self.api.config(),
            tills_api::ListTillsParams {
                branch_id: branch.to_string(),
                status: None,
                teller_id: None,
                device_id: None,
                flagged: None,
                from: None,
                to: None,
                page: None,
                per_page: None,
            },
        )
        .await
        else {
            return;
        };
        let _ = self.store.with_tx_touch(|tx, touched| {
            use crate::ledger::{self as l, T_TILL};
            for t in &page.data {
                let id = t.id.to_string();
                let mut v = serde_json::to_value(till::TillRecord::from_api(t))?;
                if let Some(held) = l::stored(tx, T_TILL, &id)? {
                    // Only the figures of a closed till whose row was brought
                    // here by somebody the shop hides them from.
                    if !l::fold::figures_missing(&held.raw)
                        || l::fold::figures_missing(&v)
                        || l::is_protected(tx, T_TILL, &id)?
                    {
                        continue;
                    }
                    v = l::fold::with_figures(held.raw, &v);
                }
                l::write_row(tx, T_TILL, &id, &v, l::Origin::Fetch, None)?;
            }
            touched.push(changes::TILLS);
            Ok(())
        });
        // A teller is shown their own tills only: the others still come with the
        // first person who sees every till. The same for the figures of closed
        // tills, left out for a person the shop hides them from.
        if self.can(madar_authz::Cap::TillReadBranch.key().to_string())
            && self.till_close_report() != "hide"
        {
            let _ = self.store.kv_put(&flag, &snapshot);
        }
    }

    /// Production money parity (OFFLINE_B_DESIGN §7): when the current till is
    /// held completely and nothing of it is on its way, the device's figures must
    /// be the server's. At most once every [`PARITY_EVERY_MS`], online, only for a
    /// till whose rows changed since its last check, after a
    /// pull; a difference is logged (diagnostics + Sentry, amounts only) and the
    /// server's report is stored for the till.
    /// Serve the server's report when it is the authority for this till
    /// (`views::server_authority`), logging every field where the device's own
    /// figures differ; otherwise the local report. No network.
    pub(crate) fn with_server_authority(
        &self,
        till_id: &str,
        local: till::TillReportView,
    ) -> till::TillReportView {
        let label = |m: &str| self.payment_method_label(m.to_string());
        match views::server_authority(&self.store, till_id) {
            Ok(Some(report)) => {
                let server = till::report_view(&report, 0, &label);
                self.report_divergence(
                    "money",
                    parity::diff_keyed(
                        &format!("till {till_id} server vs local"),
                        &parity::report_keyed(&server),
                        &parity::report_keyed(&local),
                    ),
                );
                server
            }
            // The rows' own figures. The server's report arrives only with a
            // fill (a till not held here) or the parity guard, never per read.
            _ => {
                self.confirm_till_soon(till_id);
                local
            }
        }
    }

    pub(crate) async fn money_parity_check(&self) {
        let now = madar_time::OffsetDateTime::now_utc().unix_millis();
        let last = self
            .store
            .kv_get(K_PARITY_AT)
            .ok()
            .flatten()
            .and_then(|v| v.parse::<i64>().ok())
            .unwrap_or(0);
        // The edition confirms a till that just closed at once; only the open
        // ones keep to the beat.
        let due = now - last >= PARITY_EVERY_MS;
        if !(due || crate::EDITION) || !self.online() {
            return;
        }
        if due {
            let _ = self.store.kv_put(K_PARITY_AT, &now.to_string());
        }
        for till_id in views::tills_to_check(&self.store, !due).unwrap_or_default() {
            // A till whose rows have not moved since its last check has nothing
            // new to compare: an idle till asks the server nothing.
            let newest = views::newest_seq(&self.store, &till_id).unwrap_or(0);
            let key = format!("{K_PARITY_SEQ}{till_id}");
            let checked = self
                .store
                .kv_get(&key)
                .ok()
                .flatten()
                .and_then(|v| v.parse::<i64>().ok());
            if checked == Some(newest) {
                continue;
            }
            // Kept from this person: nothing to compare, and not asked again
            // at every pull. Whoever may see it signs in and it is checked.
            if self.report_kept_from_me(&till_id, newest) {
                continue;
            }
            self.parity_check_till(&till_id).await;
            if self.report_kept_from_me(&till_id, newest) {
                continue;
            }
            // The edition asks again at the next pull while the server's report
            // has not come: its till reads "not confirmed yet" until then.
            if crate::EDITION
                && !matches!(views::server_authority(&self.store, &till_id), Ok(Some(_)))
            {
                continue;
            }
            let _ = self.store.kv_put(&key, &newest.to_string());
        }
    }

    /// Compare one till's report field by field with the server's, storing the
    /// server's (so `with_server_authority` serves it whenever it is the
    /// authority). Returns the divergence lines (tests read them).
    pub(crate) async fn parity_check_till(&self, till_id: &str) -> Vec<String> {
        let label = |m: &str| self.payment_method_label(m.to_string());
        let ready = |store: &crate::store::Store| {
            views::figures(store, till_id)
                .ok()
                .flatten()
                .is_some_and(|f| f.complete && f.unsynced == 0 && f.unconfirmed == 0)
        };
        if !ready(&self.store) {
            return Vec::new();
        }
        let at = views::newest_seq(&self.store, till_id).unwrap_or(0);
        let person = self.current_session().map(|s| s.user_id);
        let report = match self.fetch_till_report(till_id, None).await {
            Ok(r) => r,
            Err(e) => {
                if let Some(p) = person.filter(|_| report_withheld(&e)) {
                    self.branch_fills.mark_till_withheld(
                        till_id,
                        &p,
                        at,
                        &self.till_close_report(),
                    );
                }
                return Vec::new();
            }
        };
        let _ = views::put_till_report(&self.store, till_id, &report);
        // The feed may have moved while the report was computed: compare only
        // when the report is the authority for what the device now holds.
        if !matches!(views::server_authority(&self.store, till_id), Ok(Some(_))) {
            return Vec::new();
        }
        let Ok(Some(local)) = views::till_report(&self.store, till_id, &label) else {
            return Vec::new();
        };
        let server = till::report_view(&report, 0, &label);
        let lines = parity::diff_keyed(
            &format!("till {till_id} server vs local"),
            &parity::report_keyed(&server),
            &parity::report_keyed(&local),
        );
        self.report_divergence("money", lines.clone());
        if crate::EDITION || !lines.is_empty() {
            self.store.emit_changes([changes::TILLS]);
        }
        lines
    }
}

const K_PARITY_AT: &str = "ledger:parity_checked_at";
/// The newest row seq of a till when the parity guard last compared it.
const K_PARITY_SEQ: &str = "ledger:parity_seq:";
/// How often the production parity guard may ask the server (and only for a
/// till whose rows moved since it last did).
pub(crate) const PARITY_EVERY_MS: i64 = 10 * 60 * 1000;
