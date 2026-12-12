//! The resumable upload of a sealed dump to a request the owner opened.
//!
//! Start (or resume) an upload, send the file in the server's chunk size from
//! wherever the server says it stands, then complete. A transport failure is
//! retried a few times inside this one call; nothing here runs on a timer.

use std::io::{Read, Seek, SeekFrom};
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

use serde::{Deserialize, Serialize};

use crate::{seal::hash_file, Identity, Meta, MAX_DUMP_BYTES};

/// Waits between the attempts of one request (so four attempts in all).
const RETRY_WAITS: [Duration; 3] = [
    Duration::from_secs(1),
    Duration::from_secs(2),
    Duration::from_secs(4),
];
/// A claim longer than this is cut: the server stores claims, it never trusts them.
const CLAIM_MAX: usize = 200;
/// The server's chunk size, kept within sane bounds whatever it says.
const CHUNK_MAX: u64 = 16 * 1024 * 1024;

/// What proves who the device is, when it can. All optional: a device with no
/// valid token still uploads, against a request opened for its branch or for
/// anyone.
#[derive(Debug, Clone, Default)]
pub struct Auth {
    pub device_id: Option<String>,
    pub device_token: Option<String>,
    pub bearer: Option<String>,
}

/// What the device says about itself. Recorded beside the dump as claims.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct Claims {
    pub app: String,
    pub app_version: String,
    pub platform: String,
    pub os_version: String,
    pub device_model: String,
    pub install_id: String,
    pub capture: String,
    pub device_id: Option<String>,
    pub device_code: Option<String>,
    pub org_id: Option<String>,
    pub branch_id: Option<String>,
}

fn cap(s: &str) -> String {
    s.chars().take(CLAIM_MAX).collect()
}

impl Claims {
    pub fn from(meta: &Meta, identity: &Identity) -> Claims {
        let opt = |v: &Option<String>| v.as_deref().map(cap);
        Claims {
            app: cap(&meta.app),
            app_version: cap(&meta.app_version),
            platform: cap(&meta.platform),
            os_version: cap(&meta.os_version),
            device_model: cap(&meta.device_model),
            install_id: cap(&meta.install_id),
            capture: cap(&meta.capture),
            device_id: opt(&identity.device_id),
            device_code: opt(&identity.device_code),
            org_id: opt(&identity.org_id),
            branch_id: opt(&identity.branch_id),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum UploadError {
    #[error("this build cannot send diagnostics")]
    NotConfigured,
    #[error("no diagnostics request is open for this device")]
    NoRequest,
    #[error("the dump is too large to send")]
    TooLarge,
    #[error("the server has no room for the dump right now")]
    ServerFull,
    #[error("too many dumps were sent; try again later")]
    Quota,
    #[error("could not reach the server: {0}")]
    Offline(String),
    #[error("the server refused the dump: {0}")]
    Refused(String),
}

#[derive(Serialize)]
struct Start<'a> {
    size: u64,
    sha256: &'a str,
    claims: &'a Claims,
}

#[derive(Deserialize)]
struct Started {
    upload_id: String,
    chunk_size: u64,
    received: u64,
}

#[derive(Deserialize)]
struct Received {
    received: Option<u64>,
}

#[derive(Deserialize)]
struct Completed {
    dump_id: String,
}

#[derive(Deserialize, Default)]
struct ErrorBody {
    error: Option<String>,
    code: Option<String>,
    received: Option<u64>,
}

fn tls_config() -> rustls::ClientConfig {
    let mut roots = rustls::RootCertStore::empty();
    roots.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    rustls::ClientConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .with_safe_default_protocol_versions()
        .expect("ring provider supports rustls' default protocol versions")
        .with_root_certificates(roots)
        .with_no_client_auth()
}

/// A finished HTTP exchange: the status and the body text.
struct Reply {
    status: u16,
    body: String,
}

impl Reply {
    fn error(&self) -> ErrorBody {
        serde_json::from_str(&self.body).unwrap_or_default()
    }

    fn json<T: serde::de::DeserializeOwned>(&self) -> Result<T, UploadError> {
        serde_json::from_str(&self.body)
            .map_err(|_| UploadError::Refused(format!("unexpected reply (HTTP {})", self.status)))
    }

    /// The refusal a non-success status means.
    fn refusal(&self) -> UploadError {
        let e = self.error();
        match self.status {
            404 => UploadError::NoRequest,
            413 => UploadError::TooLarge,
            429 => UploadError::Quota,
            503 if e.code.as_deref() == Some("DIAG_DISK_FULL") => UploadError::ServerFull,
            // A proxy answering for a backend that is down or restarting.
            502..=504 => UploadError::Offline(format!("HTTP {}", self.status)),
            s => UploadError::Refused(e.error.unwrap_or_else(|| format!("HTTP {s}"))),
        }
    }
}

/// Send the request `build` makes, retrying transport failures only.
async fn send(build: impl Fn() -> reqwest::RequestBuilder) -> Result<Reply, UploadError> {
    let mut last = String::new();
    for wait in std::iter::once(None).chain(RETRY_WAITS.iter().map(Some)) {
        if let Some(wait) = wait {
            tokio::time::sleep(*wait).await;
        }
        match build().send().await {
            Ok(resp) => {
                let status = resp.status().as_u16();
                match resp.text().await {
                    Ok(body) => return Ok(Reply { status, body }),
                    Err(e) => last = e.to_string(),
                }
            }
            Err(e) => last = e.to_string(),
        }
    }
    Err(UploadError::Offline(last))
}

/// Upload the sealed dump at `path` and return the server's dump id.
///
/// `release_secret` is this build's diagnostics secret (sent verbatim); a build
/// without one cannot upload. `progress` is told `(sent, total)` as chunks land.
pub async fn upload(
    path: &Path,
    base_url: &str,
    release_secret: &str,
    auth: &Auth,
    claims: &Claims,
    client_header: Option<&str>,
    progress: &(dyn Fn(u64, u64) + Send + Sync),
) -> Result<String, UploadError> {
    let secret = release_secret.trim();
    if secret.is_empty() {
        return Err(UploadError::NotConfigured);
    }
    let (size, sha256) =
        hash_file(path).map_err(|e| UploadError::Refused(format!("cannot read the dump: {e}")))?;
    if size > MAX_DUMP_BYTES {
        return Err(UploadError::TooLarge);
    }
    let http = reqwest::Client::builder()
        .use_preconfigured_tls(tls_config())
        .connect_timeout(Duration::from_secs(15))
        .timeout(Duration::from_secs(60))
        .redirect(same_origin_redirects())
        .build()
        .map_err(|e| UploadError::Offline(e.to_string()))?;
    let base = base_url.trim_end_matches('/');
    let headers = |rb: reqwest::RequestBuilder| {
        let mut rb = rb.header("X-Madar-Diag-Release", secret);
        if let Some(v) = auth.device_id.as_deref().filter(|v| !v.is_empty()) {
            rb = rb.header("X-Madar-Device", v);
        }
        if let Some(v) = auth.device_token.as_deref().filter(|v| !v.is_empty()) {
            rb = rb.header("X-Madar-Device-Token", v);
        }
        if let Some(v) = auth.bearer.as_deref().filter(|v| !v.is_empty()) {
            rb = rb.bearer_auth(v);
        }
        if let Some(v) = client_header.filter(|v| !v.is_empty()) {
            rb = rb.header("X-Madar-Client", v);
        }
        rb
    };

    let start = Start {
        size,
        sha256: &sha256,
        claims,
    };
    let reply = send(|| headers(http.post(format!("{base}/diag/uploads"))).json(&start)).await?;
    if !(200..300).contains(&reply.status) {
        return Err(reply.refusal());
    }
    let started: Started = reply.json()?;
    let chunk = started.chunk_size.clamp(1, CHUNK_MAX);
    let id = started.upload_id;
    let mut received = started.received.min(size);
    let mut file = std::fs::File::open(path)
        .map_err(|e| UploadError::Refused(format!("cannot read the dump: {e}")))?;
    // Bounds the 409 (offset) and incomplete-complete loops a confused server could cause.
    let mut detours = 0;

    loop {
        while received < size {
            progress(received, size);
            let len = chunk.min(size - received) as usize;
            let mut buf = vec![0u8; len];
            file.seek(SeekFrom::Start(received))
                .and_then(|_| file.read_exact(&mut buf))
                .map_err(|e| UploadError::Refused(format!("cannot read the dump: {e}")))?;
            let url = format!("{base}/diag/uploads/{id}?offset={received}");
            let reply = send(|| {
                headers(http.put(&url))
                    .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
                    .body(buf.clone())
            })
            .await?;
            match reply.status {
                200..=299 => {
                    let next = reply
                        .json::<Received>()?
                        .received
                        .unwrap_or(received + len as u64)
                        .min(size);
                    if next <= received {
                        detours += 1;
                        if detours > 8 {
                            return Err(UploadError::Refused(
                                "the server is not taking the dump".into(),
                            ));
                        }
                    }
                    received = next;
                }
                409 if reply.error().code.as_deref() == Some("DIAG_OFFSET") => {
                    detours += 1;
                    if detours > 8 {
                        return Err(UploadError::Refused(
                            "the server keeps moving the offset".into(),
                        ));
                    }
                    received = reply.error().received.unwrap_or(0).min(size);
                }
                _ => return Err(reply.refusal()),
            }
        }
        progress(size, size);
        let url = format!("{base}/diag/uploads/{id}/complete");
        let reply = send(|| headers(http.post(&url))).await?;
        match reply.status {
            200..=299 => return Ok(reply.json::<Completed>()?.dump_id),
            409 if reply.error().code.as_deref() == Some("DIAG_INCOMPLETE") => {
                detours += 1;
                if detours > 8 {
                    return Err(UploadError::Refused(
                        "the server never saw the whole dump".into(),
                    ));
                }
                let url = format!("{base}/diag/uploads/{id}");
                let status = send(|| headers(http.get(&url))).await?;
                if !(200..300).contains(&status.status) {
                    return Err(status.refusal());
                }
                received = status.json::<Received>()?.received.unwrap_or(0).min(size);
            }
            _ => return Err(reply.refusal()),
        }
    }
}

/// Redirects followed only within the server's own origin (scheme, host,
/// port): this upload carries the device credential and the release secret,
/// which reqwest would hand to another host on a cross-host hop (custom
/// headers survive it). The core's API clients use the same rule (madar-core
/// `net::same_origin_redirects`; till trust review round 2, R2-N4).
fn same_origin_redirects() -> reqwest::redirect::Policy {
    reqwest::redirect::Policy::custom(|attempt| {
        let same = attempt
            .previous()
            .first()
            .is_some_and(|first| first.origin() == attempt.url().origin());
        if attempt.previous().len() > 10 {
            attempt.error("too many redirects")
        } else if same {
            attempt.follow()
        } else {
            attempt.stop()
        }
    })
}
