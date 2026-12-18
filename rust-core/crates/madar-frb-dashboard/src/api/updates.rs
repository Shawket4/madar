//! Windows over-the-air updates (`madar-core/src/updates.rs`), one-line
//! delegations. `update_check` / `update_download` reach the DOWNLOADS host
//! only (the network rule's one timed exception: launch and every 6 h); every
//! other method is local.
use flutter_rust_bridge::frb;
pub use madar_core::updates::UpdateStatusView;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;

#[frb(mirror(UpdateStatusView))]
pub struct _UpdateStatusView {
    /// `off`, `idle`, `checking`, `up_to_date`, `available`, `downloading`,
    /// `ready`, `error`.
    pub state: String,
    pub current_version: String,
    pub current_build: i64,
    pub version: Option<String>,
    pub build: Option<i64>,
    pub notes: String,
    pub mandatory: bool,
    pub server_requires: bool,
    pub downloaded: i64,
    pub total: i64,
    pub detail: Option<String>,
    pub last_result: Option<String>,
    pub last_result_detail: Option<String>,
    pub last_checked_at: Option<String>,
    pub beta: bool,
}

impl MadarBridge {
    /// Who this build is, once after boot. `enabled`: a Windows release build.
    #[frb(sync)]
    pub fn update_configure(
        &self,
        app: String,
        version: String,
        build: i64,
        enabled: bool,
    ) -> UpdateStatusView {
        self.inner.update_configure(app, version, build, enabled)
    }

    #[frb(sync)]
    pub fn update_status(&self) -> UpdateStatusView {
        self.inner.update_status()
    }

    /// The downloads host's signed manifest for this channel.
    pub async fn update_check(&self) -> UpdateStatusView {
        self.inner.update_check().await
    }

    /// Download, check (size, SHA-256) and stage the available release.
    pub async fn update_download(&self) -> UpdateStatusView {
        self.inner.update_download().await
    }

    /// Start the staged build's helper; the app exits right after `Ok`.
    #[frb(sync)]
    pub fn update_apply(&self, restart: bool) -> Result<(), MadarError> {
        self.inner.update_apply(restart).map_err(MadarError::from)
    }

    /// The core is up: the helper's sign that a new build started.
    #[frb(sync)]
    pub fn update_note_boot_ok(&self) {
        self.inner.update_note_boot_ok()
    }

    /// The last attempt's result has been shown.
    #[frb(sync)]
    pub fn update_ack_result(&self) {
        self.inner.update_ack_result()
    }

    /// This till's channel: beta (pre-release tags) or stable.
    #[frb(sync)]
    pub fn update_set_beta(&self, beta: bool) -> UpdateStatusView {
        self.inner.update_set_beta(beta)
    }

    #[frb(sync)]
    pub fn update_log(&self, line: String) {
        self.inner.update_log(line)
    }

    /// A cart holds lines (a sale is being rung up).
    #[frb(sync)]
    pub fn update_order_in_progress(&self) -> bool {
        self.inner.update_order_in_progress()
    }

    /// No order in progress and no till open: "Restart now" may be offered.
    #[frb(sync)]
    pub fn update_safe_to_restart(&self) -> bool {
        self.inner.update_safe_to_restart()
    }
}
