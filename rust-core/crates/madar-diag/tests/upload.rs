//! The upload against a small fake of the server's contract.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use madar_diag::{upload, Auth, Claims, UploadError};
use sha2::{Digest, Sha256};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

const SECRET: &str = "4f1c0e9a7b2d3c5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6";
const CHUNK: usize = 1000;

#[derive(Debug, Clone)]
struct Req {
    method: String,
    target: String,
    headers: HashMap<String, String>,
    body: Vec<u8>,
}

enum Resp {
    Reply(u16, serde_json::Value),
    /// A 302 to this location.
    Redirect(String),
    /// Close the connection without answering.
    Drop,
}

type Handler = Arc<dyn Fn(&Req) -> Resp + Send + Sync>;

/// A one-request-per-connection HTTP/1.1 server; returns its base URL.
async fn serve(handler: Handler) -> String {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move {
        loop {
            let Ok((mut sock, _)) = listener.accept().await else {
                return;
            };
            let handler = handler.clone();
            tokio::spawn(async move {
                let mut buf = Vec::new();
                let mut tmp = [0u8; 8192];
                let head_end = loop {
                    let n = sock.read(&mut tmp).await.unwrap_or(0);
                    if n == 0 {
                        return;
                    }
                    buf.extend_from_slice(&tmp[..n]);
                    if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                        break i + 4;
                    }
                };
                let head = String::from_utf8_lossy(&buf[..head_end]).to_string();
                let mut lines = head.split("\r\n");
                let mut first = lines.next().unwrap().split(' ');
                let (method, target) = (
                    first.next().unwrap().to_string(),
                    first.next().unwrap().to_string(),
                );
                let headers: HashMap<String, String> = lines
                    .filter_map(|l| l.split_once(':'))
                    .map(|(k, v)| (k.trim().to_ascii_lowercase(), v.trim().to_string()))
                    .collect();
                let len: usize = headers
                    .get("content-length")
                    .and_then(|v| v.parse().ok())
                    .unwrap_or(0);
                let mut body = buf[head_end..].to_vec();
                while body.len() < len {
                    let n = sock.read(&mut tmp).await.unwrap_or(0);
                    if n == 0 {
                        break;
                    }
                    body.extend_from_slice(&tmp[..n]);
                }
                let req = Req {
                    method,
                    target,
                    headers,
                    body,
                };
                match handler(&req) {
                    Resp::Drop => drop(sock),
                    Resp::Redirect(to) => {
                        let out = format!(
                            "HTTP/1.1 302 X\r\nLocation: {to}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        );
                        let _ = sock.write_all(out.as_bytes()).await;
                        let _ = sock.shutdown().await;
                    }
                    Resp::Reply(status, json) => {
                        let body = json.to_string();
                        let out = format!(
                            "HTTP/1.1 {status} X\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                            body.len()
                        );
                        let _ = sock.write_all(out.as_bytes()).await;
                        let _ = sock.shutdown().await;
                    }
                }
            });
        }
    });
    base
}

/// What the fake server holds for its one upload.
#[derive(Default)]
struct Upload {
    size: u64,
    sha256: String,
    data: Vec<u8>,
    /// Bytes the start reply claims, whatever `data` holds (a stale view).
    start_says: Option<u64>,
    /// Drop this many PUTs before answering any.
    drop_puts: u32,
    /// Lose the tail on the first complete, so it answers DIAG_INCOMPLETE.
    lose_tail_once: bool,
    puts: u32,
    requests: Vec<Req>,
}

/// The contract, faked: start, append-only chunks, complete, status.
fn fake(state: Arc<Mutex<Upload>>) -> Handler {
    Arc::new(move |req: &Req| {
        let mut s = state.lock().unwrap();
        s.requests.push(req.clone());
        if req.headers.get("x-madar-diag-release").map(String::as_str) != Some(SECRET) {
            return Resp::Reply(
                404,
                serde_json::json!({"error": "No open diagnostics request", "code": "DIAG_NO_REQUEST"}),
            );
        }
        match (req.method.as_str(), req.target.as_str()) {
            ("POST", "/diag/uploads") => {
                let v: serde_json::Value = serde_json::from_slice(&req.body).unwrap();
                s.size = v["size"].as_u64().unwrap();
                s.sha256 = v["sha256"].as_str().unwrap().to_string();
                let received = s.start_says.unwrap_or(s.data.len() as u64);
                Resp::Reply(
                    201,
                    serde_json::json!({"upload_id": "u1", "chunk_size": CHUNK, "received": received, "max_size": 1 << 26}),
                )
            }
            ("PUT", t) if t.starts_with("/diag/uploads/u1?offset=") => {
                s.puts += 1;
                if s.drop_puts > 0 {
                    s.drop_puts -= 1;
                    return Resp::Drop;
                }
                let offset: u64 = t.rsplit('=').next().unwrap().parse().unwrap();
                if offset != s.data.len() as u64 {
                    return Resp::Reply(
                        409,
                        serde_json::json!({"error": "offset", "code": "DIAG_OFFSET", "received": s.data.len()}),
                    );
                }
                assert!(req.body.len() <= CHUNK);
                assert_eq!(
                    req.headers.get("content-type").map(String::as_str),
                    Some("application/octet-stream")
                );
                let body = req.body.clone();
                s.data.extend_from_slice(&body);
                Resp::Reply(200, serde_json::json!({"received": s.data.len()}))
            }
            ("POST", "/diag/uploads/u1/complete") => {
                if s.lose_tail_once {
                    s.lose_tail_once = false;
                    let keep = s.data.len() - 500;
                    s.data.truncate(keep);
                }
                let sha: String = Sha256::digest(&s.data)
                    .iter()
                    .map(|b| format!("{b:02x}"))
                    .collect();
                if s.data.len() as u64 == s.size && sha == s.sha256 {
                    Resp::Reply(200, serde_json::json!({"dump_id": "d1"}))
                } else {
                    Resp::Reply(
                        409,
                        serde_json::json!({"error": "incomplete", "code": "DIAG_INCOMPLETE"}),
                    )
                }
            }
            ("GET", "/diag/uploads/u1") => Resp::Reply(
                200,
                serde_json::json!({"received": s.data.len(), "size": s.size, "state": "receiving"}),
            ),
            _ => Resp::Reply(
                400,
                serde_json::json!({"error": "bad request", "code": "BAD"}),
            ),
        }
    })
}

fn dump_file(dir: &tempfile::TempDir, len: usize) -> (PathBuf, Vec<u8>) {
    let bytes: Vec<u8> = (0..len).map(|i| (i * 31 % 251) as u8).collect();
    let path = dir.path().join("dump.age");
    std::fs::write(&path, &bytes).unwrap();
    (path, bytes)
}

fn claims() -> Claims {
    Claims {
        app: "pos".into(),
        capture: "cold".into(),
        device_code: Some("POS3".into()),
        ..Default::default()
    }
}

#[tokio::test]
async fn a_dump_goes_up_in_chunks_with_the_secret_and_the_devices_proof() {
    let tmp = tempfile::tempdir().unwrap();
    let (path, bytes) = dump_file(&tmp, 3500);
    let state = Arc::new(Mutex::new(Upload::default()));
    let base = serve(fake(state.clone())).await;
    let auth = Auth {
        device_id: Some("dev-1".into()),
        device_token: Some("tok".into()),
        bearer: Some("jwt".into()),
    };
    let seen = Arc::new(Mutex::new(Vec::new()));
    let seen2 = seen.clone();
    let progress = move |a: u64, b: u64| seen2.lock().unwrap().push((a, b));

    let id = upload(
        &path,
        &base,
        SECRET,
        &auth,
        &claims(),
        Some("pos/0.21.8 (android)"),
        &progress,
    )
    .await
    .unwrap();

    assert_eq!(id, "d1");
    let s = state.lock().unwrap();
    assert_eq!(s.data, bytes);
    assert_eq!(s.puts, 4);
    let start = &s.requests[0];
    assert_eq!(start.headers["x-madar-device"], "dev-1");
    assert_eq!(start.headers["x-madar-device-token"], "tok");
    assert_eq!(start.headers["authorization"], "Bearer jwt");
    assert_eq!(start.headers["x-madar-client"], "pos/0.21.8 (android)");
    let body: serde_json::Value = serde_json::from_slice(&start.body).unwrap();
    assert_eq!(body["size"], 3500);
    assert_eq!(body["claims"]["device_code"], "POS3");
    assert_eq!(body["claims"]["org_id"], serde_json::Value::Null);
    assert!(s
        .requests
        .iter()
        .all(|r| r.headers["x-madar-diag-release"] == SECRET));
    assert_eq!(seen.lock().unwrap().last(), Some(&(3500, 3500)));
}

#[tokio::test]
async fn it_picks_up_where_the_server_stands() {
    let tmp = tempfile::tempdir().unwrap();
    let (path, bytes) = dump_file(&tmp, 2500);
    // An earlier try left 1000 bytes; the start reply says 0 (stale), the
    // first chunk is told the truth by a 409.
    let state = Arc::new(Mutex::new(Upload {
        data: bytes[..1000].to_vec(),
        start_says: Some(0),
        ..Default::default()
    }));
    let base = serve(fake(state.clone())).await;
    let id = upload(
        &path,
        &base,
        SECRET,
        &Auth::default(),
        &claims(),
        None,
        &|_, _| {},
    )
    .await
    .unwrap();
    assert_eq!(id, "d1");
    let s = state.lock().unwrap();
    assert_eq!(s.data, bytes);
    assert_eq!(
        s.puts, 3,
        "one refused at 0, then 1000..2000 and 2000..2500"
    );
    assert!(
        !s.requests[0].headers.contains_key("x-madar-device"),
        "no proof sent when there is none"
    );
}

#[tokio::test]
async fn a_lost_tail_is_found_and_resent_before_completing() {
    let tmp = tempfile::tempdir().unwrap();
    let (path, bytes) = dump_file(&tmp, 1800);
    let state = Arc::new(Mutex::new(Upload {
        lose_tail_once: true,
        ..Default::default()
    }));
    let base = serve(fake(state.clone())).await;
    assert_eq!(
        upload(
            &path,
            &base,
            SECRET,
            &Auth::default(),
            &claims(),
            None,
            &|_, _| {}
        )
        .await
        .unwrap(),
        "d1"
    );
    assert_eq!(state.lock().unwrap().data, bytes);
}

#[tokio::test]
async fn a_dropped_connection_is_retried() {
    let tmp = tempfile::tempdir().unwrap();
    let (path, bytes) = dump_file(&tmp, 1500);
    let state = Arc::new(Mutex::new(Upload {
        drop_puts: 1,
        ..Default::default()
    }));
    let base = serve(fake(state.clone())).await;
    assert_eq!(
        upload(
            &path,
            &base,
            SECRET,
            &Auth::default(),
            &claims(),
            None,
            &|_, _| {}
        )
        .await
        .unwrap(),
        "d1"
    );
    let s = state.lock().unwrap();
    assert_eq!(s.data, bytes);
    assert_eq!(s.puts, 3, "the dropped chunk was sent again");
}

#[tokio::test]
async fn refusals_are_named() {
    let tmp = tempfile::tempdir().unwrap();
    let (path, _) = dump_file(&tmp, 10);
    let up = |base: String, secret: &'static str| {
        let path = path.clone();
        async move {
            upload(
                &path,
                &base,
                secret,
                &Auth::default(),
                &claims(),
                None,
                &|_, _| {},
            )
            .await
        }
    };

    let state = Arc::new(Mutex::new(Upload::default()));
    let base = serve(fake(state.clone())).await;
    assert_eq!(up(base.clone(), "wrong").await, Err(UploadError::NoRequest));
    assert_eq!(up(base, "  ").await, Err(UploadError::NotConfigured));

    for (status, body, want) in [
        (
            413,
            serde_json::json!({"error": "too big", "code": "DIAG_TOO_LARGE"}),
            UploadError::TooLarge,
        ),
        (
            503,
            serde_json::json!({"error": "full", "code": "DIAG_DISK_FULL"}),
            UploadError::ServerFull,
        ),
        (
            503,
            serde_json::json!({}),
            UploadError::Offline("HTTP 503".into()),
        ),
        (
            429,
            serde_json::json!({"error": "quota", "code": "DIAG_QUOTA"}),
            UploadError::Quota,
        ),
        (
            400,
            serde_json::json!({"error": "Not an age file", "code": "DIAG_NOT_AGE"}),
            UploadError::Refused("Not an age file".into()),
        ),
    ] {
        let base = serve(Arc::new(move |_: &Req| Resp::Reply(status, body.clone()))).await;
        assert_eq!(up(base, SECRET).await, Err(want));
    }

    // Nobody listening: four tries, then offline.
    let dead = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", dead.local_addr().unwrap());
    drop(dead);
    assert!(matches!(
        up(base, SECRET).await,
        Err(UploadError::Offline(_))
    ));

    // Over the cap: refused before any request.
    let big = tmp.path().join("big.age");
    std::fs::File::create(&big)
        .unwrap()
        .set_len(madar_diag::MAX_DUMP_BYTES + 1)
        .unwrap();
    let r = upload(
        &big,
        "http://127.0.0.1:9",
        SECRET,
        &Auth::default(),
        &claims(),
        None,
        &|_, _| {},
    )
    .await;
    assert_eq!(r, Err(UploadError::TooLarge));
}

/// A redirect to another host is not followed: the device's credential and
/// the release secret never reach it (till trust review round 2, R2-N4).
#[tokio::test]
async fn a_redirect_to_another_host_is_not_followed() {
    let tmp = tempfile::tempdir().unwrap();
    let (path, _) = dump_file(&tmp, 500);
    let elsewhere: Arc<Mutex<Vec<Req>>> = Arc::new(Mutex::new(Vec::new()));
    let seen = elsewhere.clone();
    let other = serve(Arc::new(move |r: &Req| {
        seen.lock().unwrap().push(r.clone());
        Resp::Reply(200, serde_json::json!({}))
    }))
    .await;
    let to = other.clone();
    let ours = serve(Arc::new(move |r: &Req| {
        Resp::Redirect(format!("{to}{}", r.target))
    }))
    .await;
    let auth = Auth {
        device_id: Some("dev-1".into()),
        device_token: Some("tok".into()),
        bearer: None,
    };
    let result = upload(&path, &ours, SECRET, &auth, &claims(), None, &|_, _| {}).await;
    assert!(result.is_err(), "{result:?}");
    assert!(
        elsewhere.lock().unwrap().is_empty(),
        "the other host saw nothing"
    );
}
