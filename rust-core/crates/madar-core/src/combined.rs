//! Combined categories on the Sell screen: a selling shortcut.
//!
//! A manager puts several menu categories under one extra entry of the till's
//! category row ("Drinks" for Hot coffee, Iced coffee and Tea). It opens every
//! item of its member categories, category by category, each under a heading.
//! The real categories keep their own entries, and an item keeps its one real
//! category: nothing here changes a sale, a receipt or a report.
//!
//! **Where they come from.** The server sends this branch's list on the
//! `branch_settings` row the till already holds (`combined_categories`: the
//! organization's that this branch does not hide, then the branch's own). So
//! they are read from the local rows, online or not, and a change reaches the
//! till with the feed. A server older than the feature sends no such key:
//! no combined category, and the row of real categories as it always was.
//!
//! **The rules are madar-shared's** (`madar_catalog::combined`), one copy with
//! the server and both dashboards: which ones a branch is offered, their
//! order, what each contains and in what sequence, when one is hidden (nothing
//! to sell in it), its picture, and where they stand in the row (first). This
//! module only hands the crate what the till holds — the categories and the
//! items of the catalogue snapshot — and finds a picture's file on this
//! device. No rule lives here, and none in the screen.

use madar_catalog::combined as rule;

use crate::error::CoreError;
use crate::menu::{CategoryView, MenuItemView};
use crate::store::Store;
use crate::{sync_pull, MadarCore};

/// The field of the `branch_settings` row that carries this branch's list.
pub(crate) const FIELD: &str = "combined_categories";

/// One member category of a combined category as the Sell screen lays it
/// out: the heading and the items under it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CombinedSectionView {
    pub category_id: String,
    /// The heading: the category's name in the till's language.
    pub name: String,
    /// The items under it, in the order the menu lists them. Never empty.
    pub item_ids: Vec<String>,
}

/// A combined category as the Sell screen shows it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CombinedCategoryView {
    pub id: String,
    /// Its name in the till's language.
    pub name: String,
    /// How many items it opens (the sum of its sections).
    pub item_count: u32,
    /// What it opens, in order. Never empty: one with nothing to sell is not
    /// in the list at all.
    pub sections: Vec<CombinedSectionView>,
    /// Why it shows the picture it does: `override_catalog` (the manager
    /// picked a catalogue kind), `matched` (its name says the kind),
    /// `category` (the picture of one of its member categories) or `none`.
    pub image_source: String,
    /// The built-in catalogue kind to draw (`MadarCore::category_art`).
    pub image_catalog_key: Option<String>,
    /// The picture's file on this device, when it is a member category's
    /// uploaded or item picture and the file is here.
    pub local_image_path: Option<String>,
}

/// One entry of the Sell screen's category row.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CategoryRowEntryView {
    /// `combined` or `category`.
    pub kind: String,
    pub id: String,
}

pub const KIND_COMBINED: &str = "combined";
pub const KIND_CATEGORY: &str = "category";

/// The combined categories the server offers this branch, as the feed's
/// settings row carries them. An entry this build cannot read is skipped, and
/// a row without the key (an older server, or before the first pull) is none.
pub(crate) fn offered(store: &Store, branch: &str) -> Vec<rule::Combined> {
    sync_pull::branch_setting(store, branch, FIELD)
        .and_then(|v| match v {
            serde_json::Value::Array(entries) => Some(entries),
            _ => None,
        })
        .unwrap_or_default()
        .into_iter()
        .filter_map(|entry| serde_json::from_value(entry).ok())
        .collect()
}

/// What the Sell screen shows of `offered` at `branch`, over the categories
/// and the items the till holds: madar-shared's `combined::shown`.
///
/// The views are already in the till's language, so the names pass as they
/// are. An item counts when the grid would show it (`is_active`, exactly the
/// grid's own test), so a combined category opens what its member categories
/// open, no more and no less.
pub(crate) fn shown(
    offered: &[rule::Combined],
    branch: &str,
    categories: &[CategoryView],
    items: &[MenuItemView],
    locale: &str,
) -> Vec<CombinedCategoryView> {
    let cats: Vec<rule::MenuCategory> = categories
        .iter()
        .map(|c| rule::MenuCategory {
            id: c.id.clone(),
            name: c.name.clone(),
            is_active: Some(c.is_active),
            has_picture: Some(c.image_catalog_key.is_some() || c.local_image_path.is_some()),
            ..Default::default()
        })
        .collect();
    let menu: Vec<rule::MenuItem> = items
        .iter()
        .map(|i| rule::MenuItem {
            id: i.id.clone(),
            category_id: i.category_id.clone(),
            is_active: Some(i.is_active),
            ..Default::default()
        })
        .collect();
    rule::shown(offered, Some(branch), &cats, &menu, locale)
        .into_iter()
        .map(|s| {
            // A member category's picture is the one that category shows.
            let lender = s
                .picture
                .category_id
                .as_deref()
                .and_then(|id| categories.iter().find(|c| c.id == id));
            CombinedCategoryView {
                item_count: s.sections.iter().map(|x| x.item_ids.len()).sum::<usize>() as u32,
                image_source: picture_source(s.picture.source).to_string(),
                image_catalog_key: s
                    .picture
                    .catalog_key
                    .or_else(|| lender.and_then(|c| c.image_catalog_key.clone())),
                local_image_path: lender.and_then(|c| c.local_image_path.clone()),
                sections: s
                    .sections
                    .into_iter()
                    .map(|x| CombinedSectionView {
                        category_id: x.category_id,
                        name: x.name,
                        item_ids: x.item_ids,
                    })
                    .collect(),
                id: s.id,
                name: s.name,
            }
        })
        .collect()
}

fn picture_source(source: rule::PictureSource) -> &'static str {
    match source {
        rule::PictureSource::OverrideCatalog => "override_catalog",
        rule::PictureSource::Matched => "matched",
        rule::PictureSource::Category => "category",
        rule::PictureSource::None => "none",
    }
}

/// The Sell screen's category row: the shown combined categories first, then
/// every real category that is on (madar-shared's `combined::row`).
pub(crate) fn row(
    shown: &[CombinedCategoryView],
    categories: &[CategoryView],
) -> Vec<CategoryRowEntryView> {
    let combined: Vec<rule::Shown> = shown
        .iter()
        .map(|s| rule::Shown {
            id: s.id.clone(),
            name: s.name.clone(),
            sections: Vec::new(),
            picture: rule::Picture {
                source: rule::PictureSource::None,
                catalog_key: None,
                category_id: None,
            },
        })
        .collect();
    let real: Vec<String> = categories
        .iter()
        .filter(|c| c.is_active)
        .map(|c| c.id.clone())
        .collect();
    rule::row(&combined, &real)
        .into_iter()
        .map(|e| CategoryRowEntryView {
            kind: match e.kind {
                rule::EntryKind::Combined => KIND_COMBINED,
                rule::EntryKind::Category => KIND_CATEGORY,
            }
            .to_string(),
            id: e.id,
        })
        .collect()
}

impl MadarCore {
    /// The combined categories the Sell screen shows, in order: this
    /// branch's list from the synced settings row, laid out over the menu the
    /// till holds. Local rows only: it answers offline, and never fetches.
    pub fn list_combined_categories(&self) -> Result<Vec<CombinedCategoryView>, CoreError> {
        // No branch in the session (a dashboard-style sign-in): nothing to show.
        let Ok(branch) = self.session_branch_id() else {
            return Ok(Vec::new());
        };
        let offered = offered(&self.store, &branch);
        if offered.is_empty() {
            return Ok(Vec::new());
        }
        let catalog = self.catalog()?;
        // The items the grid shows (a combo is there only while it is on sale).
        let items = self.list_menu_items()?;
        Ok(shown(
            &offered,
            &branch,
            &catalog.categories,
            &items,
            &catalog.locale,
        ))
    }

    /// The Sell screen's category row: every combined category it shows,
    /// then every real category that is on. Local rows only.
    pub fn category_row(&self) -> Result<Vec<CategoryRowEntryView>, CoreError> {
        let shown = self.list_combined_categories()?;
        Ok(row(&shown, &self.catalog()?.categories))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::menu;
    use crate::testkit::{offline_core, BRANCH};

    fn cat(n: u8) -> String {
        format!("00000000-0000-0000-0000-0000000000c{n}")
    }
    fn item(n: u8) -> String {
        format!("00000000-0000-0000-0000-0000000000a{n}")
    }
    fn combined(n: u8) -> String {
        format!("00000000-0000-0000-0000-0000000000d{n}")
    }

    /// A till signed in offline at [`BRANCH`], with no server anywhere: every
    /// read here is the device's own rows.
    async fn core(locale: &str) -> std::sync::Arc<MadarCore> {
        let core = offline_core("http://127.0.0.1:1", "").await;
        core.set_locale(locale.to_string());
        core
    }

    /// Hot coffee (Latte, Espresso), Iced coffee (Iced latte), Tea (Mint tea,
    /// switched off), Cakes (Cheesecake), Pastries (no item), Old (switched
    /// off, one item). The menu lists the items in the order written here.
    fn seed_menu(core: &MadarCore) {
        let category = |n: u8, name: &str, ar: &str, active: bool, extra: &str| {
            format!(
                r#"{{"created_at":"2026-06-19T10:00:00Z","updated_at":"2026-06-19T10:00:00Z",
                "id":"{}","org_id":"00000000-0000-0000-0000-0000000000ff","is_active":{active},
                "name":"{name}","name_translations":{{"ar":"{ar}"}},"deleted_at":null,"display_order":{n}{extra}}}"#,
                cat(n)
            )
        };
        core.store
            .kv_put(
                menu::K_CATEGORIES,
                &format!(
                    "[{}]",
                    [
                        category(1, "Hot coffee", "قهوة ساخنة", true, ""),
                        category(2, "Iced coffee", "قهوة مثلجة", true, ""),
                        category(
                            3,
                            "Tea",
                            "شاي",
                            true,
                            r#","resolved_image":{"source":"matched","catalog_key":"tea"}"#
                        ),
                        category(4, "Cakes", "كيك", true, ""),
                        category(5, "Pastries", "معجنات", true, ""),
                        category(6, "Old", "قديم", false, ""),
                    ]
                    .join(",")
                ),
            )
            .unwrap();
        let menu_item = |n: u8, name: &str, category: u8, active: bool| {
            format!(
                r#"{{"id":"{}","org_id":"00000000-0000-0000-0000-000000000001","category_id":"{}",
                "name":"{name}","name_translations":{{}},"base_price":5000,"is_active":{active},"allowed_addon_ids":[]}}"#,
                item(n),
                cat(category)
            )
        };
        core.store
            .kv_put(
                menu::K_MENU_ITEMS,
                &format!(
                    "[{}]",
                    [
                        menu_item(1, "Latte", 1, true),
                        menu_item(2, "Cheesecake", 4, true),
                        menu_item(3, "Iced latte", 2, true),
                        menu_item(4, "Espresso", 1, true),
                        menu_item(5, "Mint tea", 3, false),
                        menu_item(6, "Relic", 6, true),
                    ]
                    .join(",")
                ),
            )
            .unwrap();
        core.invalidate_catalog_cache();
    }

    /// The branch's settings row, as a pull stored it.
    fn put_settings(core: &MadarCore, row: serde_json::Value) {
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES('branch_settings',?1,?1,1,?2)",
                    rusqlite::params![BRANCH, row.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
    }

    fn entry(n: u8, name: &str, ar: &str, order: i32, members: &[u8]) -> serde_json::Value {
        serde_json::json!({
            "id": combined(n), "name": name, "name_translations": {"en": name, "ar": ar},
            "branch_id": null, "display_order": order,
            "category_ids": members.iter().map(|m| cat(*m)).collect::<Vec<_>>(),
            "image_catalog_key": null,
        })
    }

    /// The owner's example, read from the device's own rows with no server:
    /// combined first, each opening its member categories' items under a
    /// heading per category, in the manager's order.
    #[tokio::test]
    async fn the_sell_screen_reads_them_from_the_local_rows() {
        let core = core("en").await;
        seed_menu(&core);
        put_settings(
            &core,
            serde_json::json!({
                "id": BRANCH, "name": "Main",
                "combined_categories": [
                    entry(2, "Desserts", "حلويات", 1, &[4, 5]),
                    // Iced before Hot: the manager's order, not the menu's.
                    entry(1, "Drinks", "مشروبات", 0, &[2, 1, 3, 6]),
                ],
            }),
        );

        let shown = core.list_combined_categories().unwrap();
        assert_eq!(
            shown.iter().map(|s| s.name.as_str()).collect::<Vec<_>>(),
            ["Drinks", "Desserts"]
        );
        let drinks = &shown[0];
        assert_eq!(
            drinks.sections,
            vec![
                CombinedSectionView {
                    category_id: cat(2),
                    name: "Iced coffee".into(),
                    item_ids: vec![item(3)]
                },
                // The menu's order of items (A to Z): Espresso before Latte.
                CombinedSectionView {
                    category_id: cat(1),
                    name: "Hot coffee".into(),
                    item_ids: vec![item(4), item(1)]
                },
                // Tea's only item is off, and Old is off: neither has a heading.
            ]
        );
        assert_eq!(drinks.item_count, 3);
        // "Drinks" is a kind of the catalogue of category pictures.
        assert_eq!(
            (
                drinks.image_source.as_str(),
                drinks.image_catalog_key.as_deref()
            ),
            ("matched", Some("drinks"))
        );
        let desserts = &shown[1];
        // Pastries has no item: no empty heading.
        assert_eq!(
            desserts.sections,
            vec![CombinedSectionView {
                category_id: cat(4),
                name: "Cakes".into(),
                item_ids: vec![item(2)]
            }]
        );

        // The row: combined first, then every real category that is on (the
        // member categories keep their own entries; Old is off).
        let row = core.category_row().unwrap();
        let entries: Vec<(&str, String)> = row
            .iter()
            .map(|e| (e.kind.as_str(), e.id.clone()))
            .collect();
        assert_eq!(
            entries,
            vec![
                ("combined", combined(1)),
                ("combined", combined(2)),
                ("category", cat(1)),
                ("category", cat(2)),
                ("category", cat(3)),
                ("category", cat(4)),
                ("category", cat(5)),
            ]
        );
    }

    /// An Arabic till reads the name and the headings in Arabic.
    #[tokio::test]
    async fn an_arabic_till_reads_arabic() {
        let core = core("ar").await;
        seed_menu(&core);
        put_settings(
            &core,
            serde_json::json!({"id": BRANCH, "combined_categories": [entry(1, "Drinks", "مشروبات", 0, &[1, 2])]}),
        );
        let shown = core.list_combined_categories().unwrap();
        assert_eq!(shown[0].name, "مشروبات");
        assert_eq!(
            shown[0]
                .sections
                .iter()
                .map(|s| s.name.as_str())
                .collect::<Vec<_>>(),
            ["قهوة ساخنة", "قهوة مثلجة"]
        );
    }

    /// Nothing to sell in it: it is not shown, and the row is the real
    /// categories alone. The same for a server that predates the feature, a
    /// till that has not pulled yet, and a key this build cannot read.
    #[tokio::test]
    async fn nothing_to_show_is_the_row_as_it_always_was() {
        let core = core("en").await;
        seed_menu(&core);
        let real: Vec<(String, String)> =
            (1..=5).map(|n| ("category".to_string(), cat(n))).collect();
        let row = |core: &MadarCore| -> Vec<(String, String)> {
            core.category_row()
                .unwrap()
                .into_iter()
                .map(|e| (e.kind, e.id))
                .collect()
        };
        // Before the first pull: no settings row at all.
        assert!(core.list_combined_categories().unwrap().is_empty());
        assert_eq!(row(&core), real);
        // An older server: the row has no such key.
        put_settings(&core, serde_json::json!({"id": BRANCH, "name": "Main"}));
        assert!(core.list_combined_categories().unwrap().is_empty());
        assert_eq!(row(&core), real);
        // A shape this build does not expect.
        for odd in [
            serde_json::json!("soon"),
            serde_json::json!({"a": 1}),
            serde_json::json!(null),
        ] {
            put_settings(
                &core,
                serde_json::json!({"id": BRANCH, "combined_categories": odd}),
            );
            assert!(core.list_combined_categories().unwrap().is_empty());
            assert_eq!(row(&core), real);
        }
        // Only members with nothing to sell (Pastries: no item; Tea: its item
        // is off; Old: off; a category this till has never heard of).
        put_settings(
            &core,
            serde_json::json!({"id": BRANCH, "combined_categories": [
                entry(1, "Empty", "فارغ", 0, &[5, 3, 6, 9]),
                // One entry this build cannot read is skipped; the next one stands.
                {"id": 7, "name": ["not", "a", "name"]},
                entry(2, "Cakes only", "كيك فقط", 1, &[4]),
            ]}),
        );
        let shown = core.list_combined_categories().unwrap();
        assert_eq!(
            shown.iter().map(|s| s.name.as_str()).collect::<Vec<_>>(),
            ["Cakes only"]
        );
        let mut with_one = vec![("combined".to_string(), combined(2))];
        with_one.extend(real);
        assert_eq!(row(&core), with_one);
    }

    /// The picture: the manager's pick, else what the name says, else the
    /// first shown member category's own picture (here Tea's catalogue kind),
    /// else none.
    #[tokio::test]
    async fn its_picture_follows_the_rule() {
        let core = core("en").await;
        seed_menu(&core);
        // Tea sells again, so it can lend its picture.
        let menu = core.store.kv_get(menu::K_MENU_ITEMS).unwrap().unwrap();
        core.store
            .kv_put(
                menu::K_MENU_ITEMS,
                &menu.replace(
                    r#""base_price":5000,"is_active":false"#,
                    r#""base_price":5000,"is_active":true"#,
                ),
            )
            .unwrap();
        core.invalidate_catalog_cache();
        let mut picked = entry(1, "Zzz", "ززز", 0, &[1]);
        picked["image_catalog_key"] = serde_json::json!("pizza");
        let mut unknown_pick = entry(2, "Zzz two", "ززز", 1, &[1, 3]);
        unknown_pick["image_catalog_key"] = serde_json::json!("a_kind_from_next_year");
        put_settings(
            &core,
            serde_json::json!({"id": BRANCH, "combined_categories": [
                picked,
                unknown_pick,
                entry(3, "Desserts", "حلويات", 2, &[1]),
                entry(4, "Zzz four", "ززز", 3, &[1, 2]),
            ]}),
        );
        let shown = core.list_combined_categories().unwrap();
        let picture = |n: usize| {
            (
                shown[n].image_source.as_str(),
                shown[n].image_catalog_key.as_deref(),
            )
        };
        assert_eq!(picture(0), ("override_catalog", Some("pizza")));
        // A pick this build does not hold is no pick; the name says nothing;
        // Hot coffee has no picture; Tea lends its own.
        assert_eq!(picture(1), ("category", Some("tea")));
        assert_eq!(picture(2), ("matched", Some("desserts")));
        assert_eq!(picture(3), ("none", None));
    }
}
