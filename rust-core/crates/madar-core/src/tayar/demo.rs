//! A made-up evening: how a shop sees Tayar before it has it, and how Apple's
//! reviewer gets in. The orders, the people and their numbers are invented;
//! nothing here touches the network.
//!
//! The shop and three of the doors are corners of 6th of October City, inside
//! the small map the app carries for this. The roads to them are real ones.

use madar_delivery::api::{RiderStop, RiderStopCustomer, RiderStopLine, RiderStopPay};
use madar_delivery::app::{AppCount, AppMethod, AppOrder, AppState, DoorWord, Outcome};
use madar_time::{Duration, OffsetDateTime};
use uuid::Uuid;

use super::{unpack, TayarRoad};

const SHOP: (f64, f64) = (29.971293, 30.948686);

/// A door on the map, and the road to it from the shop as OSRM found it
/// (© OpenStreetMap), in Google's encoding.
struct Place {
    at: (f64, f64),
    line: &'static str,
    meters: f64,
    seconds: f64,
}

/// To D41, D43 and D44.
const PLACES: [Place; 3] = [
    Place {
        at: (29.96905, 30.9433),
        line: r#"qw|uDit{{Dy@sAtAmAjAeA|ApCHJJRb@x@lBdDBF@F@H@J?H?PaExCQLQLQN?D?F?DBD@DBBDBD@D?xCmC~@w@HCJ?J?H@JDFDDDXf@t@rAj@`AfAtBmC~Bb@|@LRFHN\NVd@|@_DbCGBEF"#,
        meters: 1359.7,
        seconds: 168.2,
    },
    Place {
        at: (29.97745, 30.93325),
        line: r#"qw|uDit{{Dy@sAtAmAjAeA|ApCHJJRb@x@lBdDBF@F@H@J?H?PaExCQLQLQNONQRKJUTMNQPQPST{AjAc@ZUN[FY@[ASE{AcCeJcP_KoQs@qAyAkCYg@kC{EaAgBGSGUCUQGG?E@GBCFAFAF@FHVJHLJlBdDd@x@bAhBzB`Et@rAjFhJlCxEQPDHTb@lBjDNd@AJCJGHOLINOLs@r@GD_@^SP{AnAIFg@^gBtAGDG@GBG?GAIAG?I?I?G@j@bAnBhDjAnBi@d@z@|AEFAPAPCPENCLGJEHGJGHw@p@C@c@^eAx@gAz@KJ_@XOFOBIFGFGLIRa@Zo@h@UPKHo@h@k@b@IJ_@b@SXGNGJM\U|@M`AAj@AVDj@Fx@F^H^L^L\Rd@Zf@jArB`@p@R^z@zARd@CLELGHGHcEdDKJLR^p@\j@R\HIh@g@DCXW@ADAB?D@BBDFXf@"#,
        meters: 4983.1,
        seconds: 412.4,
    },
    Place {
        at: (29.96345, 30.93585),
        line: r#"qw|uDit{{Dy@sAtAmAjAeA|ApCHJJRb@x@lBdDBF@F@H@J?H?PaExCQLQLQN?D?F?DBD@DBBDBD@D?xCmC~@w@HCJ?J?H@JDFDDDXf@t@rAj@`AfAtBZj@~@`B~CpFf@z@n@r@`AbATRPPbCjCXXXZXZ\j@Zj@\j@Zf@p@jAvA|B}BdBgA~@MLFLvA|BhAvBgB~At@pA^l@n@lAT^"#,
        meters: 2308.3,
        seconds: 252.4,
    },
];

/// No phone in Egypt begins with 019: a demo rings nobody.
const SHOP_PHONE: &str = "01900000010";

fn pays(name: &str) -> RiderStopPay {
    let m = methods().into_iter().find(|m| m.name == name);
    RiderStopPay {
        name: name.into(),
        en: m.as_ref().and_then(|m| m.en.clone()),
        ar: m.as_ref().and_then(|m| m.ar.clone()),
    }
}

fn methods() -> Vec<AppMethod> {
    [
        ("cash", "Cash", "كاش", true),
        ("instapay", "InstaPay", "إنستاباي", false),
        ("card", "Card", "فيزا", false),
    ]
    .into_iter()
    .map(|(name, en, ar, is_cash)| AppMethod {
        name: name.into(),
        en: Some(en.into()),
        ar: Some(ar.into()),
        is_cash,
    })
    .collect()
}

/// Order `n`, not paid yet: `D{n}`, for `said` of this much.
fn order(
    n: u8,
    customer: RiderStopCustomer,
    said: &str,
    total: i64,
    lines: &[(i64, &str)],
    out_at: OffsetDateTime,
) -> AppOrder {
    AppOrder {
        stop: RiderStop {
            order_id: Uuid::from_u128(u128::from(n)),
            number: format!("D{n}"),
            cancelled: false,
            customer: Some(customer),
            lines: lines
                .iter()
                .map(|(qty, name)| RiderStopLine {
                    qty: *qty,
                    name: (*name).into(),
                })
                .collect(),
            collect: total,
            pays_by: Some(pays(said)),
        },
        out_at,
        total,
        prepaid: None,
        said: Some(said.into()),
        door: None,
        door_at: None,
        door_n: 0,
    }
}

fn customer(n: u8, name: &str, street: &str) -> RiderStopCustomer {
    RiderStopCustomer {
        name: name.into(),
        phone: format!("0190000{n:04}"),
        address_line: Some(street.into()),
        place_name: None,
        floor: None,
        unit_number: None,
        landmark: None,
        lat: None,
        lng: None,
        note: None,
    }
}

fn placed(place: &Place, customer: RiderStopCustomer) -> RiderStopCustomer {
    RiderStopCustomer {
        lat: Some(place.at.0),
        lng: Some(place.at.1),
        ..customer
    }
}

/// Five orders that left together, one of them delivered already, and what was
/// handed in earlier today.
pub(super) fn evening(lang: &str, now: OffsetDateTime) -> AppState {
    let own = |en: &str, ar: &str| {
        let words = if crate::i18n::is_arabic(lang) { ar } else { en };
        words.to_string()
    };
    let ago = |minutes| now - Duration::minutes(minutes);
    let left = ago(18);
    let on_the_map = order(
        41,
        RiderStopCustomer {
            floor: Some("3".into()),
            unit_number: Some("8".into()),
            landmark: Some("Next to the green gate".into()),
            ..placed(
                &PLACES[0],
                customer(
                    41,
                    "Omar Adel",
                    "Building 14, Abdel Hakim Haggag Street, Neighborhood 1",
                ),
            )
        },
        "cash",
        18_500,
        &[(2, "Latte · Large"), (1, "Chocolate croissant")],
        left,
    );
    // Taken by phone, so no place on the map.
    let with_a_note = order(
        42,
        RiderStopCustomer {
            floor: Some("4".into()),
            unit_number: Some("12".into()),
            landmark: Some("فوق الصيدلية".into()),
            note: Some("الجرس عطلان. رن على الموبايل لما توصل.".into()),
            ..customer(42, "هبة سامي", "عمارة 118، المجاورة 2")
        },
        "cash",
        31_000,
        &[(2, "كابتشينو · وسط"), (1, "تشيز كيك"), (1, "مياه")],
        left,
    );
    let mut paid = order(
        43,
        RiderStopCustomer {
            landmark: Some("Opposite the school".into()),
            ..placed(
                &PLACES[1],
                customer(43, "Nour Hassan", "Building 6, Street 22, Neighborhood 3"),
            )
        },
        "instapay",
        23_500,
        &[(3, "Iced latte · Large")],
        left,
    );
    paid.stop.collect = 0;
    paid.prepaid = Some("instapay".into());
    let by_transfer = order(
        44,
        RiderStopCustomer {
            landmark: Some("البوابة الخضرا".into()),
            ..placed(
                &PLACES[2],
                customer(44, "محمود الشريف", "عمارة 31، شارع 2، المجاورة 1"),
            )
        },
        "instapay",
        42_000,
        &[(3, "كلوب ساندوتش"), (2, "سموزي مانجو · كبير")],
        left,
    );
    let mut delivered = order(
        45,
        RiderStopCustomer {
            floor: Some("1".into()),
            unit_number: Some("2".into()),
            ..customer(45, "Salma Fouad", "Building 40, Neighborhood 2")
        },
        "cash",
        26_500,
        &[(1, "Club sandwich"), (2, "Orange juice")],
        left,
    );
    delivered.door = Some(DoorWord {
        outcome: "delivered".into(),
        method: Some("cash".into()),
        cash: None,
        reason: None,
    });
    delivered.door_at = Some(ago(6));

    // Earlier today, also for somebody who looks just after midnight.
    let zone = madar_time::DEFAULT_ZONE;
    let (midnight, _) = madar_time::day_bounds(zone, madar_time::today_in(zone, now));

    AppState {
        rider_name: own("Karim", "كريم"),
        shop_name: own("Madar Café", "كافيه مدار"),
        branch_name: own("October", "أكتوبر"),
        shop_phone: Some(SHOP_PHONE.into()),
        shop_lat: Some(SHOP.0),
        shop_lng: Some(SHOP.1),
        currency: "EGP".into(),
        timezone: madar_time::DEFAULT_ZONE_NAME.into(),
        server_time: now,
        methods: methods(),
        orders: vec![on_the_map, with_a_note, paid, by_transfer, delivered],
        counts: vec![AppCount {
            id: Uuid::from_u128(1),
            at: ago(95).max(midnight),
            by: own("Mona", "منى"),
            orders: 4,
            cash_expected: 64_000,
            cash_counted: 64_000,
            short: None,
        }],
        map: None,
        newer: None,
    }
}

/// The road to a door that has a place on the map: whole, from the shop,
/// wherever the phone is. A reviewer's is in California. An order that was not
/// delivered goes back the same way, as the server draws it.
pub(super) fn road(evening: &AppState, order_id: &str) -> Option<TayarRoad> {
    let same = |o: &&AppOrder| o.stop.order_id.to_string() == order_id;
    let order = evening.orders.iter().find(same)?;
    let door = order.stop.customer.as_ref()?;
    let at = door.lat.zip(door.lng)?;
    let place = PLACES.iter().find(|p| p.at == at)?;
    let mut points = unpack(place.line);
    let said = order.door.as_ref().and_then(|w| Outcome::parse(&w.outcome));
    if said == Some(Outcome::NotDelivered) {
        points.reverse();
    }
    Some(TayarRoad {
        points,
        meters: place.meters,
        seconds: place.seconds,
    })
}
