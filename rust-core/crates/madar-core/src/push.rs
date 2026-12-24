//! The till's push token (APP-6 for the POS): hand Firebase's token to the
//! server so it can reach this device when the app is closed, and hand it back
//! on sign-out so a shared till stops ringing for whoever left.
//!
//! Policy lives on the server — which events push, to whom, in what words.
//! This is the registration only, and it needs a connection: a token is worth
//! nothing queued, since it is replaced the moment the app reinstalls.

use serde_json::json;

use crate::{CoreError, MadarCore};

/// Which app the token belongs to, in `push_devices.app`.
pub const APP: &str = "pos";
/// Madar Kitchen's tokens (the server's `push::kitchen::APP`).
pub const KITCHEN_APP: &str = "kds";

impl MadarCore {
    /// Register (or rebind) this till's push token.
    pub async fn set_push_token(
        &self,
        token: String,
        locale: String,
        platform: String,
    ) -> Result<(), CoreError> {
        self.register_push_token(APP, token, locale, platform).await
    }

    /// Register (or rebind) a kitchen screen's push token: the fallback that
    /// reaches it when neither the LAN nor the live stream does.
    pub async fn set_kitchen_push_token(
        &self,
        token: String,
        locale: String,
        platform: String,
    ) -> Result<(), CoreError> {
        self.register_push_token(KITCHEN_APP, token, locale, platform)
            .await
    }

    async fn register_push_token(
        &self,
        app: &str,
        token: String,
        locale: String,
        platform: String,
    ) -> Result<(), CoreError> {
        let token = token.trim();
        if token.is_empty() {
            return Err(CoreError::Validation {
                field: "token".into(),
                detail: "empty push token".into(),
            });
        }
        let locale = if locale.starts_with("ar") { "ar" } else { "en" };
        let body = json!({ "app": app, "token": token, "locale": locale, "platform": platform });
        // The install's activation credential, when it has one: it proves this
        // install, so the server may revoke every other token on it (one
        // install, one live token per app; customer sweep review R5 / F7).
        let credential = self.device_credential();
        self.api
            .send_with_header(
                reqwest::Method::PUT,
                "/push/token",
                &body,
                &credential_header(credential.as_deref()),
            )
            .await
            .map(|_| ())
    }

    /// Forget this device's token (sign-out, or the person switching tills).
    pub async fn clear_push_token(&self, token: String) -> Result<(), CoreError> {
        let token = token.trim();
        if token.is_empty() {
            return Ok(());
        }
        let credential = self.device_credential();
        self.api
            .send_with_header(
                reqwest::Method::DELETE,
                "/push/token",
                &json!({ "app": APP, "token": token }),
                &credential_header(credential.as_deref()),
            )
            .await
            .map(|_| ())
    }
}

/// `X-Madar-Device-Token`, when the install holds a credential.
fn credential_header(credential: Option<&str>) -> Vec<(&'static str, &str)> {
    credential
        .map(|t| vec![(crate::net::header::DEVICE_TOKEN, t)])
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use crate::testkit::{self, Stub, StubResponse};
    use serde_json::json;

    #[tokio::test]
    async fn the_token_goes_up_with_the_app_name_and_language() {
        let stub =
            Stub::start(|r| (r.path == "/push/token").then(|| StubResponse::text(204, ""))).await;
        let core = testkit::online_core(&stub.base, "").await;

        core.set_push_token(" fcm-abc ".into(), "ar-EG".into(), "android".into())
            .await
            .unwrap();
        assert_eq!(
            stub.requests("/push/token")[0].json(),
            json!({ "app": "pos", "token": "fcm-abc", "locale": "ar", "platform": "android" })
        );

        core.clear_push_token("fcm-abc".into()).await.unwrap();
        let sent = stub.requests("/push/token");
        assert_eq!(sent[1].method, "DELETE");
        assert_eq!(sent[1].json(), json!({ "app": "pos", "token": "fcm-abc" }));

        // Nothing to say, nothing sent.
        core.clear_push_token("  ".into()).await.unwrap();
        assert_eq!(stub.requests("/push/token").len(), 2);
        assert!(core
            .set_push_token("".into(), "en".into(), "ios".into())
            .await
            .is_err());
        assert_eq!(
            sent[0].header("x-madar-device-token"),
            None,
            "no credential, none sent"
        );
    }

    /// Review R5 / F7: an activated install proves itself on the push
    /// registration (and its clear), so the server keeps one live token per
    /// install and app.
    #[tokio::test]
    async fn an_activated_install_sends_its_credential_with_the_token() {
        let stub =
            Stub::start(|r| (r.path == "/push/token").then(|| StubResponse::text(204, ""))).await;
        let core = testkit::online_core(&stub.base, "").await;
        core.store
            .kv_put(crate::K_DEVICE_CREDENTIAL, "cred-7")
            .unwrap();
        core.set_kitchen_push_token("fcm-k".into(), "en".into(), "android".into())
            .await
            .unwrap();
        core.clear_push_token("fcm-k".into()).await.unwrap();
        for r in stub.requests("/push/token") {
            assert_eq!(r.header("x-madar-device-token").as_deref(), Some("cred-7"));
            assert!(r.header("x-madar-device").is_some());
        }
    }
}
