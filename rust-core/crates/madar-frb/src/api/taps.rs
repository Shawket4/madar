//! Tap to identify at the till: FRB delegation over `madar_core::tap` plus the
//! view mirrors. Binding code only.
//!
//! Nothing here decides anything. The core holds the taps waiting for an
//! answer, refuses an add or a ring-up while one waits, and asks the server
//! only when the teller presses Accept or Ignore. The host shows the question
//! and performs the answer.

use crate::api::bridge::MadarBridge;
use crate::api::customers::CustomerView;
use crate::api::error::MadarError;
use flutter_rust_bridge::frb;

pub use madar_core::tap::{TapAccepted, TapView};

/// A tap as the question shows it.
#[frb(mirror(TapView))]
pub struct _TapView {
    pub tap_id: String,
    /// The stand they tapped ("Counter"), for a branch with more than one.
    pub stand_name: String,
    pub customer_id: String,
    pub name: String,
    /// `•••• 4567`. The whole number never reaches the till with a tap.
    pub phone_hint: String,
    /// `points` or `visits`.
    pub mode: String,
    pub balance: i64,
    pub next_reward_cost: i64,
    /// Rewards the balance has already earned.
    pub rewards_ready: i64,
    /// Whole seconds until it stops waiting (at least 1 while it is listed).
    pub seconds_left: i64,
    /// How long ago the tap was made, in ms (this till's corrected clock).
    pub waited_ms: i64,
}

/// What accepting a tap gives the host: who to put on the sale.
#[frb(mirror(TapAccepted))]
pub struct _TapAccepted {
    pub customer_id: String,
    /// The customer from this till's own list, when it holds the row.
    pub customer: Option<CustomerView>,
}

impl MadarBridge {
    /// The taps waiting for this till's answer, oldest first. Local; no
    /// network. The host re-reads on the `loyalty_taps` table tick and once a
    /// second while one is shown (a tap's time runs out by itself).
    #[frb(sync)]
    pub fn pending_taps(&self) -> Vec<TapView> {
        self.inner.pending_taps()
    }

    /// Is a tap waiting? While one is, the core refuses every add and ring-up
    /// (`answer the customer's tap first`). Local; no network.
    #[frb(sync)]
    pub fn tap_blocks_selling(&self) -> bool {
        self.inner.tap_blocks_selling()
    }

    /// Is tap to identify switched on at this till's branch? Local; no network.
    #[frb(sync)]
    pub fn taps_on(&self) -> bool {
        self.inner.taps_on()
    }

    /// Accept a tap: the customer to put on the sale. Online only; a refusal
    /// (expired, or answered by another till) clears the tap too. Never adds
    /// points.
    pub async fn accept_tap(&self, tap_id: String) -> Result<TapAccepted, MadarError> {
        self.inner
            .accept_tap(tap_id)
            .await
            .map_err(MadarError::from)
    }

    /// Ignore a tap. It leaves this till at once, connection or not.
    pub async fn ignore_tap(&self, tap_id: String) -> Result<(), MadarError> {
        self.inner
            .ignore_tap(tap_id)
            .await
            .map_err(MadarError::from)
    }
}
