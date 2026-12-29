//! Deserializes every golden backend response captured under
//! MadarRust/tests/fixtures/legacy_till_api/ (and, for the field releases,
//! MadarRust/tests/fixtures/field_till_api/) into THIS release's generated
//! models — the exact types the old POS core decodes them into. Passing means a
//! field the old client requires is still present with a compatible type.
//!
//! GOLDEN_DIRS (`:`-separated) or GOLDEN_DIR must point at the fixture
//! directories (the script sets them). Each holds a `manifest.json` listing
//! every golden with the model it must decode into (`model`; a field release
//! reads `field_model` instead when an entry names one) and the releases that
//! call it (`clients`).

use madar_api::models;
use serde_json::Value;

/// The `clients` label this build checks.
const RELEASE: &str = if cfg!(any(feature = "v050", feature = "v051")) {
    "v0.5.1"
} else if cfg!(feature = "v061") {
    "v0.6.1"
} else if cfg!(feature = "v060") {
    "v0.6.0"
} else if cfg!(feature = "v0191") {
    "v0.19.1"
} else if cfg!(feature = "v0201") {
    "v0.20.1"
} else if cfg!(feature = "v0203") {
    "v0.20.3"
} else if cfg!(feature = "v0217") {
    "v0.21.7"
} else if cfg!(feature = "v0221") {
    "v0.22.1"
} else if cfg!(feature = "v0230") {
    "v0.23.0"
} else if cfg!(feature = "v0241") {
    "v0.24.1"
} else if cfg!(feature = "v0250") {
    "v0.25.0"
} else if cfg!(feature = "v0260") {
    "v0.26.0"
} else if cfg!(feature = "v0270") {
    "v0.27.0"
} else if cfg!(feature = "v0280") {
    "v0.28.0"
} else if cfg!(feature = "v0300") {
    "v0.30.0"
} else if cfg!(feature = "v0310") {
    "v0.31.0"
} else {
    "none"
};

/// A field release (v0.19+): the POS builds in the field today.
const FIELD: bool = cfg!(feature = "field");

fn parse(model: &str, v: Value) -> Result<(), String> {
    macro_rules! p {
        ($t:ty) => {
            serde_json::from_value::<$t>(v).map(|_| ()).map_err(|e| e.to_string())
        };
    }
    match model {
        // Shifts-era models (v0.5 / v0.6 read them from the legacy routes).
        #[cfg(feature = "till")]
        "ShiftPreFill" => p!(models::ShiftPreFill),
        #[cfg(feature = "till")]
        "Shift" => p!(models::Shift),
        #[cfg(feature = "till")]
        "PaginatedShifts" => p!(models::PaginatedShifts),
        #[cfg(feature = "till")]
        "ShiftReportResponse" => p!(models::ShiftReportResponse),
        #[cfg(feature = "till")]
        "CloseShiftResponse" => p!(models::CloseShiftResponse),
        #[cfg(feature = "till")]
        "ShiftSummary" => p!(models::ShiftSummary),
        #[cfg(any(feature = "v060", feature = "v061"))]
        "ShiftRefunds" => p!(models::ShiftRefunds),
        // In every checked release.
        "CashMovement" => p!(models::CashMovement),
        "Vec<CashMovement>" => p!(Vec<models::CashMovement>),
        "Vec<Till>" => p!(Vec<models::Till>),
        "OrderFull" => p!(models::OrderFull),
        "PaginatedOrders" => p!(models::PaginatedOrders),
        "Order" => p!(models::Order),
        "OpenTicketView" => p!(models::OpenTicketView),
        "Vec<OpenTicketView>" => p!(Vec<models::OpenTicketView>),
        "FinalizeResponse" => p!(models::FinalizeResponse),
        "DeliveryOrder" => p!(models::DeliveryOrder),
        "Vec<DeliveryOrder>" => p!(Vec<models::DeliveryOrder>),
        #[cfg(any(feature = "v060", feature = "v061", feature = "field"))]
        "OrderRefunds" => p!(models::OrderRefunds),
        #[cfg(any(feature = "v060", feature = "v061", feature = "field"))]
        "RefundIssued" => p!(models::RefundIssued),
        // What a field release reads through its generated client
        // (madar-core's `*_api::` calls and its typed decodes of raw bodies).
        #[cfg(feature = "field")]
        "TillReportResponse" => p!(models::TillReportResponse),
        #[cfg(feature = "field")]
        "PaginatedTills" => p!(models::PaginatedTills),
        #[cfg(feature = "field")]
        "TillPreFill" => p!(models::TillPreFill),
        #[cfg(feature = "field")]
        "Till" => p!(models::Till),
        #[cfg(feature = "field")]
        "CloseTillResponse" => p!(models::CloseTillResponse),
        #[cfg(feature = "field")]
        "Branch" => p!(models::Branch),
        #[cfg(feature = "field")]
        "Vec<Branch>" => p!(Vec<models::Branch>),
        #[cfg(feature = "field")]
        "LoginResponse" => p!(models::LoginResponse),
        #[cfg(feature = "field")]
        "MeResponse" => p!(models::MeResponse),
        #[cfg(feature = "field")]
        "ApproverResponse" => p!(models::ApproverResponse),
        #[cfg(feature = "field")]
        "OfflineAuthBundle" => p!(models::OfflineAuthBundle),
        #[cfg(feature = "field")]
        "AuthPermissionsResponse" => p!(models::AuthPermissionsResponse),
        #[cfg(feature = "field")]
        "MyAuthz" => p!(models::MyAuthz),
        #[cfg(feature = "field")]
        "Device" => p!(models::Device),
        #[cfg(feature = "field")]
        "ScanResult" => p!(models::ScanResult),
        #[cfg(feature = "field")]
        "LoyaltySettings" => p!(models::LoyaltySettings),
        #[cfg(feature = "field")]
        "AwardResult" => p!(models::AwardResult),
        #[cfg(feature = "field")]
        "Vec<Category>" => p!(Vec<models::Category>),
        #[cfg(feature = "field")]
        "Vec<Discount>" => p!(Vec<models::Discount>),
        #[cfg(feature = "field")]
        "Vec<OrgPaymentMethod>" => p!(Vec<models::OrgPaymentMethod>),
        #[cfg(feature = "field")]
        "Vec<FloorTable>" => p!(Vec<models::FloorTable>),
        #[cfg(feature = "field")]
        "Vec<FloorSection>" => p!(Vec<models::FloorSection>),
        // `POST /sync/pull`: the generated `PullResponse` (sync_pull.rs
        // `decode_pull`), and every menu / add-on row in it through the
        // release's madar-catalog readers.
        #[cfg(feature = "field")]
        "PullResponse" => field::pull(v),
        // `GET /menu-items?full=true&shape=compact`: the compact body put back
        // into the plain array (compact_menu.rs `rows_to_store`), then every
        // row's `pricing` through `madar_catalog::feed::item_of`.
        #[cfg(feature = "field")]
        "MenuItemsFull" => field::menu_items(v),
        // `GET /addon-items`: every row's `pricing` through `option_of`.
        #[cfg(feature = "field")]
        "AddonItems" => field::addon_items(v),
        // An error answer: every old build shows the `{ "error": "…" }`
        // sentence (net.rs `server_message`), so that is what must survive.
        "ErrorEnvelope" => match v.get("error").and_then(|x| x.as_str()) {
            Some(e) if !e.is_empty() => Ok(()),
            _ => Err("no top-level string error".into()),
        },
        // A coded refusal: a field build reads `code` (net.rs
        // `extract_error_code`) to decide what to do, beside the sentence. A
        // 403 without the envelope is read as a blocked network, not our server.
        "CodedError" => match (
            v.get("error").and_then(|x| x.as_str()),
            v.get("code").and_then(|x| x.as_str()),
        ) {
            (Some(e), Some(c)) if !e.is_empty() && !c.is_empty() => Ok(()),
            _ => Err("no top-level string error and code".into()),
        },
        // The drain only needs a JSON object with a top-level string `id`.
        "ReplayCreateOrderAck" | "ReplayIdAck" => match v.get("id").and_then(|x| x.as_str()) {
            Some(_) => Ok(()),
            None => Err("no top-level string id".into()),
        },
        // Any other replay op: a JSON object acks it (lib.rs
        // `replay_backend_object`); anything else keeps it queued.
        "ReplayObject" => {
            if v.is_object() {
                Ok(())
            } else {
                Err("not a JSON object".into())
            }
        }
        other => Err(format!("harness does not know model {other}")),
    }
}

#[cfg(feature = "field")]
mod field {
    use serde_json::Value;

    /// A menu row the release would drop from its prices: one that carries a
    /// `pricing` its madar-catalog cannot read.
    fn item_row(row: &Value, at: &str) -> Result<(), String> {
        if row.get("pricing").is_none_or(Value::is_null) {
            return Ok(());
        }
        madar_catalog::feed::item_of(row)
            .map(|_| ())
            .ok_or_else(|| format!("{at}: madar_catalog::feed::item_of cannot read its pricing"))
    }

    fn addon_row(row: &Value, at: &str) -> Result<(), String> {
        if row.get("pricing").is_none_or(Value::is_null) {
            return Ok(());
        }
        madar_catalog::feed::option_of(row)
            .map(|_| ())
            .ok_or_else(|| format!("{at}: madar_catalog::feed::option_of cannot read its pricing"))
    }

    /// A kitchen ticket the release would drop from its boards: one its own
    /// `KitchenTicketView` cannot read (feed_reads.rs skips such a row). A
    /// counter cart sent ahead (`source_type: "cart"`, Release C.1) must read.
    fn kitchen_row(row: &Value, at: &str) -> Result<(), String> {
        serde_json::from_value::<madar_api::models::KitchenTicketView>(row.clone())
            .map(|_| ())
            .map_err(|e| format!("{at}: KitchenTicketView: {e}"))
    }

    fn row(ty: &str, data: &Value, at: &str) -> Result<(), String> {
        match ty {
            "menu_item" => item_row(data, at),
            "addon_item" => addon_row(data, at),
            "kitchen_ticket" => kitchen_row(data, at),
            _ => Ok(()),
        }
    }

    pub fn pull(v: Value) -> Result<(), String> {
        // decode_pull: the top-level `data` is read apart from the rest.
        let mut top = match v {
            Value::Object(m) => m,
            _ => return Err("the pull answer is not an object".into()),
        };
        let data = top.remove("data");
        let rest: madar_api::models::PullResponse =
            serde_json::from_value(Value::Object(top)).map_err(|e| format!("PullResponse: {e}"))?;
        let mut errs = Vec::new();
        for (i, c) in rest.changes.iter().flatten().enumerate() {
            if c.op == "upsert" {
                if let Err(e) = row(&c.r#type, &c.data, &format!("changes[{i}] {} {}", c.r#type, c.id)) {
                    errs.push(e);
                }
            }
        }
        // A full answer: `data` maps each type to its rows.
        if let Some(Value::Object(types)) = data {
            for (ty, rows) in types {
                for (i, r) in rows.as_array().into_iter().flatten().enumerate() {
                    if let Err(e) = row(&ty, r, &format!("data.{ty}[{i}]")) {
                        errs.push(e);
                    }
                }
            }
        }
        if errs.is_empty() {
            Ok(())
        } else {
            Err(errs.join("; "))
        }
    }

    /// compact_menu.rs `expand`: each group's options put back from
    /// `group_options`.
    fn expand(mut doc: Value) -> Result<Vec<Value>, String> {
        match doc.get("shape").and_then(Value::as_str) {
            Some("compact-1") => {}
            Some(other) => return Err(format!("unknown menu shape {other:?} (the till falls back to the plain array)")),
            None => return Err("a menu object without a shape".into()),
        }
        let options = match doc.get_mut("group_options").map(Value::take) {
            Some(Value::Object(m)) => m,
            _ => return Err("a compact menu without group_options".into()),
        };
        let mut items = match doc.get_mut("items").map(Value::take) {
            Some(Value::Array(items)) => items,
            _ => return Err("a compact menu without items".into()),
        };
        for item in &mut items {
            let Some(groups) = item.pointer_mut("/pricing/groups").and_then(Value::as_array_mut) else {
                continue;
            };
            for group in groups {
                let id = group
                    .get("id")
                    .and_then(Value::as_str)
                    .ok_or("a pricing group without an id")?
                    .to_string();
                let opts = options
                    .get(&id)
                    .filter(|o| o.is_array())
                    .ok_or_else(|| format!("group {id} is not in group_options"))?
                    .clone();
                group["options"] = opts;
            }
        }
        Ok(items)
    }

    pub fn menu_items(v: Value) -> Result<(), String> {
        let rows = match v {
            Value::Array(rows) => rows,
            doc @ Value::Object(_) => expand(doc)?,
            _ => return Err("the menu answer is neither an array nor an object".into()),
        };
        let errs: Vec<String> = rows
            .iter()
            .enumerate()
            .filter_map(|(i, r)| item_row(r, &format!("[{i}] {}", r["id"])).err())
            .collect();
        if errs.is_empty() {
            Ok(())
        } else {
            Err(errs.join("; "))
        }
    }

    pub fn addon_items(v: Value) -> Result<(), String> {
        let rows = v.as_array().ok_or("the add-on answer is not an array")?;
        let errs: Vec<String> = rows
            .iter()
            .enumerate()
            .filter_map(|(i, r)| addon_row(r, &format!("[{i}] {}", r["id"])).err())
            .collect();
        if errs.is_empty() {
            Ok(())
        } else {
            Err(errs.join("; "))
        }
    }
}

#[test]
fn golden_responses_parse_into_old_models() {
    let dirs = std::env::var("GOLDEN_DIRS")
        .or_else(|_| std::env::var("GOLDEN_DIR"))
        .expect("GOLDEN_DIRS / GOLDEN_DIR not set");
    let mut checked = 0;
    let mut failures = vec![];
    for dir in dirs.split(':').filter(|d| !d.is_empty()) {
        let Ok(text) = std::fs::read_to_string(format!("{dir}/manifest.json")) else {
            eprintln!("{dir}: no manifest.json, skipped");
            continue;
        };
        let manifest: Value = serde_json::from_str(&text).unwrap();
        for entry in manifest["files"].as_array().unwrap() {
            let listed = entry["clients"].as_array().unwrap().iter().any(|c| c.as_str() == Some(RELEASE));
            if !listed {
                continue;
            }
            let file = entry["file"].as_str().unwrap();
            let model = entry
                .get("field_model")
                .filter(|_| FIELD)
                .and_then(Value::as_str)
                .unwrap_or_else(|| entry["model"].as_str().unwrap());
            let body: Value = serde_json::from_str(&std::fs::read_to_string(format!("{dir}/{file}")).unwrap())
                .unwrap_or_else(|e| panic!("{file}: not JSON: {e}"));
            // Captures are wrapped: { "request": {...}, "status": N, "body": ... }.
            let payload = body.get("body").cloned().unwrap_or(body);
            if let Err(e) = parse(model, payload) {
                failures.push(format!("{dir}/{file} as {model}: {e}"));
            }
            checked += 1;
        }
    }
    assert!(checked > 0, "the manifests list nothing for {RELEASE}");
    assert!(failures.is_empty(), "{RELEASE}: {} failures:\n{}", failures.len(), failures.join("\n"));
    eprintln!("{RELEASE}: {checked} golden responses parsed");
}
