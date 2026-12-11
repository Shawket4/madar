//! A diagnostics request the owner opened for THIS device rides its `device`
//! feed row (`diag_request: {id, until}`). After a pull the core copies the
//! store with its connection held, seals it to the owner's key (`madar-diag`)
//! and uploads it with the device credential: once per request, in the
//! background, and only in a build the host configured with its release
//! secret. The till is told afterwards (`diag_take_notice`).
use std::path::PathBuf;
use std::sync::RwLock;

use crate::{changes, sync_pull, MadarCore, K_DEVICE_CREDENTIAL};

/// The request this device already answered (or tried to): never twice.
const K_HANDLED: &str = "diag:handled_request";
/// `sent` | `failed`, waiting for the till to show it.
const K_NOTICE: &str = "diag:notice";

/// Who this build is, from the host. Process-wide: one app, one build.
#[derive(Clone)]
struct Host {
    secret: String,
    meta: madar_diag::Meta,
}

static HOST: RwLock<Option<Host>> = RwLock::new(None);

fn host() -> Option<Host> {
    HOST.read().unwrap_or_else(|e| e.into_inner()).clone()
}

/// The open request in this device's feed row, if it is still in time.
fn open_request(row: &serde_json::Value, now: madar_time::OffsetDateTime) -> Option<String> {
    let req = row.get("diag_request")?;
    let id = req.get("id")?.as_str()?;
    let until = madar_time::wire::parse_rfc3339(req.get("until")?.as_str()?)?;
    (until > now && !id.is_empty()).then(|| id.to_string())
}

impl MadarCore {
    /// The host's release secret and who it is, once at boot. A build with no
    /// secret (a debug build) never answers a request.
    pub fn diag_configure(&self, secret: String, mut meta: madar_diag::Meta) {
        meta.capture = "remote".into();
        let host = (!secret.trim().is_empty()).then_some(Host { secret, meta });
        *HOST.write().unwrap_or_else(|e| e.into_inner()) = host;
    }

    /// The notice of a request answered in the background, worded, once.
    pub fn diag_take_notice(&self) -> Option<String> {
        let notice = self.store.kv_get(K_NOTICE).ok().flatten()?;
        let _ = self.store.kv_delete(K_NOTICE);
        Some(self.tr(format!("diag.remote_{notice}")))
    }

    /// After a pull: answer this device's open request, if there is a new one.
    pub(crate) fn maybe_fill_diag_request(&self) {
        let Some(host) = host() else { return };
        if madar_diag::recipients().is_empty() || self.config.db_path.is_empty() {
            return;
        }
        let Some(branch) = self.sync_branch() else { return };
        let me = self.lan_device_id();
        let Some(id) = sync_pull::rows_of_type(&self.store, &branch, "device")
            .iter()
            .find(|r| r.get("id").and_then(|v| v.as_str()) == Some(me.as_str()))
            .and_then(|r| open_request(r, madar_time::OffsetDateTime::now_utc()))
        else {
            return;
        };
        if self.store.kv_get(K_HANDLED).ok().flatten().as_deref() == Some(id.as_str()) {
            return;
        }
        // Marked before trying: a failure is reported, never retried on its own.
        if self.store.kv_put(K_HANDLED, &id).is_err() {
            return;
        }
        let (Some(core), Ok(rt)) = (self.me.upgrade(), tokio::runtime::Handle::try_current()) else {
            return;
        };
        rt.spawn(async move {
            let sent = core.fill_diag_request(host, me).await;
            let _ = core.store.kv_put(K_NOTICE, if sent { "sent" } else { "failed" });
            core.store.emit_changes([changes::SYNC]);
        });
    }

    async fn fill_diag_request(&self, host: Host, device_id: String) -> bool {
        let Some(store_dir) = PathBuf::from(&self.config.db_path).parent().map(PathBuf::from) else {
            return false;
        };
        let work = store_dir.join("diag-remote");
        let out = work.join("dump.age");
        let (store, meta) = (self.store.clone(), host.meta.clone());
        let sealed = tokio::task::spawn_blocking({
            let (store_dir, work, out) = (store_dir.clone(), work.clone(), out.clone());
            move || {
                // The connection held only for the byte copy (no write lands
                // mid-copy, so it is whole); the slow look inside runs after,
                // on copies, while the till carries on.
                let staged = work.join("staged");
                store.while_quiet(|| madar_diag::copy_store(&store_dir, &staged))?;
                let captured = madar_diag::capture(&staged, &work, true)?;
                let preboot = madar_diag::boot::preboot_dir(&store_dir);
                madar_diag::seal(&captured, preboot.as_deref(), None, &meta, &madar_diag::recipients(), &out)
            }
        })
        .await;
        let sent = match sealed {
            Ok(Ok(sealed)) => {
                let auth = madar_diag::Auth {
                    device_id: Some(device_id),
                    device_token: self.store.kv_get(K_DEVICE_CREDENTIAL).ok().flatten(),
                    bearer: self.api.bearer(),
                };
                let claims = madar_diag::Claims::from(&host.meta, &sealed.identity);
                let header = crate::net::client_header(self.config.app_version.as_deref());
                madar_diag::upload(&sealed.path, &self.config.base_url, &host.secret, &auth, &claims, Some(&header), &|_, _| {})
                    .await
                    .is_ok()
            }
            _ => false,
        };
        let _ = std::fs::remove_dir_all(&work);
        sent
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_request_still_in_time_is_open() {
        let now = crate::time_compat::utc(madar_time::wire::parse_rfc3339("2026-12-05T12:00:00Z").unwrap());
        let row = |v: serde_json::Value| serde_json::json!({ "id": "d1", "diag_request": v });
        let open = row(serde_json::json!({ "id": "r1", "until": "2026-12-05T12:30:00Z" }));
        assert_eq!(open_request(&open, now).as_deref(), Some("r1"));
        let late = row(serde_json::json!({ "id": "r1", "until": "2026-12-05T11:59:59Z" }));
        assert_eq!(open_request(&late, now), None);
        assert_eq!(open_request(&row(serde_json::Value::Null), now), None);
        assert_eq!(open_request(&serde_json::json!({ "id": "d1" }), now), None, "an older server");
        let garbled = row(serde_json::json!({ "id": "r1", "until": "soon" }));
        assert_eq!(open_request(&garbled, now), None);
    }
}
