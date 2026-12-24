use std::error;
use std::fmt;

#[derive(Debug, Clone)]
pub struct ResponseContent<T> {
    pub status: reqwest::StatusCode,
    pub content: String,
    pub entity: Option<T>,
}

#[derive(Debug)]
pub enum Error<T> {
    Reqwest(reqwest::Error),
    Serde(serde_json::Error),
    Io(std::io::Error),
    ResponseError(ResponseContent<T>),
}

impl<T> fmt::Display for Error<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let (module, e) = match self {
            Error::Reqwest(e) => ("reqwest", e.to_string()),
            Error::Serde(e) => ("serde", e.to_string()),
            Error::Io(e) => ("IO", e.to_string()),
            Error::ResponseError(e) => ("response", format!("status code {}", e.status)),
        };
        write!(f, "error in {}: {}", module, e)
    }
}

impl<T: fmt::Debug> error::Error for Error<T> {
    fn source(&self) -> Option<&(dyn error::Error + 'static)> {
        Some(match self {
            Error::Reqwest(e) => e,
            Error::Serde(e) => e,
            Error::Io(e) => e,
            Error::ResponseError(_) => return None,
        })
    }
}

impl<T> From<reqwest::Error> for Error<T> {
    fn from(e: reqwest::Error) -> Self {
        Error::Reqwest(e)
    }
}

impl<T> From<serde_json::Error> for Error<T> {
    fn from(e: serde_json::Error) -> Self {
        Error::Serde(e)
    }
}

impl<T> From<std::io::Error> for Error<T> {
    fn from(e: std::io::Error) -> Self {
        Error::Io(e)
    }
}

/// Encode everything in path param, except unreserved characters.
/// RFC3986 refers (src: https://www.rfc-editor.org/info/rfc3986/#section-2.3).
const PATH_ENCODING_SET: &percent_encoding::AsciiSet = &percent_encoding::NON_ALPHANUMERIC
    .remove(b'-')
    .remove(b'.')
    .remove(b'_')
    .remove(b'~');

pub fn urlencode<T: AsRef<str>>(s: T) -> String {
    percent_encoding::utf8_percent_encode(s.as_ref(), PATH_ENCODING_SET).to_string()
}

pub fn parse_deep_object(prefix: &str, value: &serde_json::Value) -> Vec<(String, String)> {
    if let serde_json::Value::Object(object) = value {
        let mut params = vec![];

        for (key, value) in object {
            match value {
                serde_json::Value::Object(_) => params.append(&mut parse_deep_object(
                    &format!("{}[{}]", prefix, key),
                    value,
                )),
                serde_json::Value::Array(array) => {
                    for (i, value) in array.iter().enumerate() {
                        params.append(&mut parse_deep_object(
                            &format!("{}[{}][{}]", prefix, key, i),
                            value,
                        ));
                    }
                }
                serde_json::Value::String(s) => {
                    params.push((format!("{}[{}]", prefix, key), s.clone()))
                }
                _ => params.push((format!("{}[{}]", prefix, key), value.to_string())),
            }
        }

        return params;
    }

    unimplemented!("Only objects are supported with style=deepObject")
}

/// Internal use only
/// A content type supported by this client.
#[allow(dead_code)]
enum ContentType {
    Json,
    Text,
    Unsupported(String),
}

impl From<&str> for ContentType {
    fn from(content_type: &str) -> Self {
        if content_type.starts_with("application") && content_type.contains("json") {
            return Self::Json;
        } else if content_type.starts_with("text/plain") {
            return Self::Text;
        } else {
            return Self::Unsupported(content_type.to_string());
        }
    }
}

pub mod accounting_api;
pub mod admin_api;
pub mod ai_api;
pub mod assets_api;
pub mod auth_api;
pub mod authz_api;
pub mod bookings_api;
pub mod bookings_public_api;
pub mod branch_plan_api;
pub mod branches_api;
pub mod costing_api;
pub mod customers_api;
pub mod delivery_api;
pub mod delivery_public_api;
pub mod devices_api;
pub mod diagnostics_api;
pub mod discounts_api;
pub mod exports_api;
pub mod floor_api;
pub mod floor_transfers_api;
pub mod insights_api;
pub mod integrations_api;
pub mod inventory_api;
pub mod kitchen_api;
pub mod loyalty_api;
pub mod loyalty_public_api;
pub mod menu_api;
pub mod metrics_api;
pub mod open_tickets_api;
pub mod order_flow_api;
pub mod order_flow_public_api;
pub mod order_now_api;
pub mod orders_api;
pub mod orgs_api;
pub mod payables_api;
pub mod payment_methods_api;
pub mod permissions_api;
pub mod production_api;
pub mod prospects_api;
pub mod public_api;
pub mod purchasing_api;
pub mod push_api;
pub mod qr_api;
pub mod realtime_api;
pub mod recipes_api;
pub mod refunds_api;
pub mod reports_api;
pub mod reservations_api;
pub mod rider_app_api;
pub mod rider_page_api;
pub mod riders_api;
pub mod shifts_api;
pub mod signup_api;
pub mod staff_api;
pub mod staff_auth_api;
pub mod staff_pool_api;
pub mod stocktakes_api;
pub mod sync_api;
pub mod tills_api;
pub mod uploads_api;
pub mod users_api;
pub mod whatsapp_api;

pub mod configuration;
