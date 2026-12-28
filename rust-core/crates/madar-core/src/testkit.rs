//! Test support: a tiny programmable HTTP server and a signed-in offline core.
//! `#[cfg(test)]` only.

use std::sync::{Arc, Mutex};

use crate::{session, MadarConfig, MadarCore};

/// One request the stub saw.
#[derive(Clone, Debug)]
pub(crate) struct SeenRequest {
    pub method: String,
    /// Path including the query string.
    pub path: String,
    pub body: String,
    /// The raw header lines.
    pub head: String,
}

impl SeenRequest {
    /// A header's value (name case-insensitive).
    pub fn header(&self, name: &str) -> Option<String> {
        let name = name.to_ascii_lowercase();
        // The edition's own header names; a test names the ordinary ones.
        let want = match name.strip_prefix("x-madar-") {
            Some(rest) if crate::EDITION => format!("x-app-{rest}:"),
            _ => format!("{name}:"),
        };
        self.head.lines().find_map(|l| {
            l.to_ascii_lowercase()
                .starts_with(&want)
                .then(|| l[want.len()..].trim().to_string())
        })
    }

    pub fn json(&self) -> serde_json::Value {
        serde_json::from_str(&self.body).unwrap_or(serde_json::Value::Null)
    }
}

/// What the handler answers.
pub(crate) struct StubResponse {
    pub status: u16,
    pub body: String,
    /// Extra response headers (e.g. the staff app's signed `x-dawam-time`).
    pub headers: Vec<(String, String)>,
    /// Wait this long before answering (a slow server).
    pub delay_ms: u64,
    /// Answer an `/auth/` sign-in path too (they hang up unless a test opts
    /// in, so a test core unlocks offline whatever else the stub serves).
    pub serve_auth: bool,
}

impl StubResponse {
    pub fn json(status: u16, v: serde_json::Value) -> Self {
        Self {
            status,
            body: v.to_string(),
            headers: Vec::new(),
            delay_ms: 0,
            serve_auth: false,
        }
    }
    pub fn text(status: u16, body: &str) -> Self {
        Self {
            status,
            body: body.to_string(),
            headers: Vec::new(),
            delay_ms: 0,
            serve_auth: false,
        }
    }
    /// Close the connection without answering (reads as "offline" to the core).
    pub fn hangup() -> Self {
        Self {
            status: 0,
            body: String::new(),
            headers: Vec::new(),
            delay_ms: 0,
            serve_auth: false,
        }
    }
    /// Served on an `/auth/` sign-in path as well (see [`Self::serve_auth`]).
    pub fn on_auth(mut self) -> Self {
        self.serve_auth = true;
        self
    }
    /// The same answer, given only after `ms`.
    pub fn after_ms(mut self, ms: u64) -> Self {
        self.delay_ms = ms;
        self
    }
    /// The same answer carrying one more header (a test names the ordinary
    /// ones; the edition's server sends its own names).
    pub fn with_header(mut self, name: &str, value: &str) -> Self {
        let name = match name.strip_prefix("x-madar-") {
            Some(rest) if crate::EDITION => format!("x-app-{rest}"),
            _ => name.to_string(),
        };
        self.headers.push((name, value.to_string()));
        self
    }
}

type Handler = dyn Fn(&SeenRequest) -> Option<StubResponse> + Send + Sync;

/// A local HTTP/1.1 server answering from `handler` (`None` = 404).
pub(crate) struct Stub {
    pub base: String,
    pub seen: Arc<Mutex<Vec<SeenRequest>>>,
}

impl Stub {
    pub async fn start(
        handler: impl Fn(&SeenRequest) -> Option<StubResponse> + Send + Sync + 'static,
    ) -> Stub {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let seen: Arc<Mutex<Vec<SeenRequest>>> = Arc::new(Mutex::new(Vec::new()));
        let sink = seen.clone();
        let handler: Arc<Handler> = Arc::new(handler);
        tokio::spawn(async move {
            loop {
                let Ok((mut sock, _)) = listener.accept().await else {
                    return;
                };
                let sink = sink.clone();
                let handler = handler.clone();
                tokio::spawn(async move {
                    let mut buf = Vec::new();
                    let mut chunk = vec![0u8; 65536];
                    let (head_end, len) = loop {
                        let n = sock.read(&mut chunk).await.unwrap_or(0);
                        if n == 0 {
                            return;
                        }
                        buf.extend_from_slice(&chunk[..n]);
                        let text = String::from_utf8_lossy(&buf).to_string();
                        if let Some(h) = text.find("\r\n\r\n") {
                            let len = text[..h]
                                .lines()
                                .find_map(|l| {
                                    l.to_ascii_lowercase()
                                        .strip_prefix("content-length:")
                                        .map(|v| v.trim().parse::<usize>().unwrap_or(0))
                                })
                                .unwrap_or(0);
                            if buf.len() >= h + 4 + len {
                                break (h, len);
                            }
                        }
                    };
                    let text = String::from_utf8_lossy(&buf).to_string();
                    let first = text.lines().next().unwrap_or("").to_string();
                    let mut parts = first.split_whitespace();
                    let req = SeenRequest {
                        method: parts.next().unwrap_or("").to_string(),
                        path: parts.next().unwrap_or("").to_string(),
                        body: text[head_end + 4..head_end + 4 + len].to_string(),
                        head: text[..head_end].to_string(),
                    };
                    sink.lock().unwrap().push(req.clone());
                    // Sign-in always reads as offline, so a test core unlocks with
                    // the cached bundle whatever else the stub serves.
                    // The staff app's sign-in and refresh are the handler's.
                    let resp = if req.path.starts_with("/auth/")
                        && !req.path.starts_with("/auth/staff/")
                    {
                        match handler(&req) {
                            Some(r) if r.serve_auth => r,
                            _ => StubResponse::hangup(),
                        }
                    } else {
                        handler(&req).unwrap_or(StubResponse::text(404, r#"{"error":"not found"}"#))
                    };
                    if resp.delay_ms > 0 {
                        tokio::time::sleep(std::time::Duration::from_millis(resp.delay_ms)).await;
                    }
                    if resp.status == 0 {
                        return;
                    }
                    let extra: String = resp
                        .headers
                        .iter()
                        .map(|(k, v)| format!("{k}: {v}\r\n"))
                        .collect();
                    let out = format!(
                        "HTTP/1.1 {} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\n{extra}connection: close\r\n\r\n{}",
                        resp.status,
                        resp.body.len(),
                        resp.body
                    );
                    let _ = sock.write_all(out.as_bytes()).await;
                });
            }
        });
        Stub {
            base: format!("http://{addr}"),
            seen,
        }
    }

    pub fn requests(&self, path_prefix: &str) -> Vec<SeenRequest> {
        self.seen
            .lock()
            .unwrap()
            .iter()
            .filter(|r| r.path.starts_with(path_prefix))
            .cloned()
            .collect()
    }
}

pub(crate) const ORG: &str = "00000000-0000-0000-0000-0000000000aa";
pub(crate) const TELLER: &str = "00000000-0000-0000-0000-0000000000bb";
pub(crate) const BRANCH: &str = "00000000-0000-0000-0000-000000000001";

/// A core at `base`, signed in offline as teller Sara (PIN 1234) at [`BRANCH`].
/// `db_path` empty = in memory.
pub(crate) async fn offline_core(base: &str, db_path: &str) -> Arc<MadarCore> {
    use argon2::password_hash::SaltString;
    use argon2::{Argon2, PasswordHasher};
    let core = MadarCore::new(MadarConfig {
        base_url: base.to_string(),
        environment: "dev".into(),
        db_path: db_path.to_string(),
        locale: "en".into(),
        app_version: None,
    })
    .unwrap();
    let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
    let phc = Argon2::default()
        .hash_password(b"1234", &salt)
        .unwrap()
        .to_string();
    core.store
        .kv_put(
            session::BUNDLE_KEY,
            &serde_json::json!({
                "org_id": ORG, "generated_at": "2026-06-19T10:00:00Z",
                "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
                "tellers": [{ "user_id": TELLER, "name": "Sara", "role": "teller", "is_active": true, "offline_pin_hash": phc }]
            })
            .to_string(),
        )
        .unwrap();
    core.store
        .kv_put(
            session::ORG_CONFIG_KEY,
            &format!(r#"{{"org_id":"{ORG}","currency_code":"EGP","tax_rate":0.14}}"#),
        )
        .unwrap();
    core.sign_in(session::LoginRequest {
        mode: session::LoginMode::Pin,
        name: Some("Sara".into()),
        pin: Some("1234".into()),
        branch_id: Some(BRANCH.into()),
        email: None,
        password: None,
        org_id: None,
    })
    .await
    .unwrap();
    core
}

/// A zone where it is ten in the morning now: what a test puts an hour or two
/// either side of now is today there, whenever it runs.
pub(crate) fn morning_zone() -> String {
    match madar_time::OffsetDateTime::now_utc().hour() {
        10 => "UTC".into(),
        h @ 0..=9 => format!("Etc/GMT-{}", 10 - h),
        h @ 11..=22 => format!("Etc/GMT+{}", h - 10),
        _ => "Etc/GMT-11".into(),
    }
}

/// [`offline_core`] holding a bearer, so it drains and pulls.
pub(crate) async fn online_core(base: &str, db_path: &str) -> Arc<MadarCore> {
    let core = offline_core(base, db_path).await;
    core.api.set_bearer(Some("test-token".into()));
    core
}
