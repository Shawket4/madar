//! Combined categories: the REAL `MadarCore` against the REAL backend.
//!
//! ```sh
//! MADAR_OB_TESTS=combined_backend tool/offline_b_backend.sh
//! ```
//!
//! A combined category is a POS-only selling shortcut a manager sets up in a
//! dashboard: one entry of the till's category row that opens the items of
//! several categories. This walks the whole way to a till:
//! * the organization's combined category reaches the till with the feed, laid
//!   out over the menu the till holds (the manager's order of categories, a
//!   heading per category, only what can be sold);
//! * a branch that hides it stops showing it; shown again, it is back;
//! * one of the branch's own shows after the organization's;
//! * with the cable pulled the till still answers, from its own rows;
//! * the row is the combined categories first, then every real category.
//!
//! With `MADAR_OB_COMBINED` set (names separated by `|`, in order), the till
//! must also show those: what a dashboard walk created before this ran.

mod common;

use common::*;

/// Pull until the till's list satisfies `want`, or say what it held.
async fn until(
    core: &madar_core::MadarCore,
    what: &str,
    want: impl Fn(&[madar_core::combined::CombinedCategoryView]) -> bool,
) -> Vec<madar_core::combined::CombinedCategoryView> {
    let mut last = Vec::new();
    for _ in 0..30 {
        let _ = core.sync_now().await;
        last = core
            .list_combined_categories()
            .expect("the till's combined categories");
        if want(&last) {
            return last;
        }
        tokio::time::sleep(std::time::Duration::from_millis(500)).await;
    }
    panic!(
        "{what}: the till held {:?}",
        last.iter().map(|c| &c.name).collect::<Vec<_>>()
    );
}

#[tokio::test]
#[ignore]
async fn a_combined_category_set_in_the_dashboard_reaches_the_till() {
    let fx = fixture(1).await;
    let (_, teller) = fx.tellers[0].clone();
    let branch = uuid::Uuid::parse_str(&fx.branch).unwrap();
    let org: uuid::Uuid = fx
        .db
        .query_one("SELECT org_id FROM branches WHERE id = $1", &[&branch])
        .await
        .unwrap()
        .get(0);
    let proxy = Proxy::start(&fx.base).await;
    let core = core_at(&proxy.base, &temp_db("combined"), &teller, &fx.branch).await;

    // What a dashboard walk set up before this ran, if anything.
    let expected: Vec<String> = std::env::var("MADAR_OB_COMBINED")
        .map(|v| {
            v.split('|')
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default();
    let before = core.list_combined_categories().unwrap();
    let names = |list: &[madar_core::combined::CombinedCategoryView]| -> Vec<String> {
        list.iter().map(|c| c.name.clone()).collect()
    };
    for name in &expected {
        assert!(
            names(&before).contains(name),
            "the dashboard's \"{name}\" is on the till: {:?}",
            names(&before)
        );
    }
    if !expected.is_empty() {
        let held: Vec<String> = names(&before)
            .into_iter()
            .filter(|n| expected.contains(n))
            .collect();
        assert_eq!(held, expected, "in the manager's order");
        eprintln!("the till shows what the dashboard set up:");
        for c in &before {
            eprintln!("  {} ({} items)", c.name, c.item_count);
            for s in &c.sections {
                eprintln!("    {} : {} items", s.name, s.item_ids.len());
            }
        }
    }

    // Two categories of this menu that have something to sell, as the till sees them.
    let items = core.list_menu_items().unwrap();
    let categories = core.list_categories().unwrap();
    let sellable: Vec<_> = categories
        .iter()
        .filter(|c| {
            c.is_active
                && items
                    .iter()
                    .any(|i| i.is_active && i.category_id.as_deref() == Some(c.id.as_str()))
        })
        .collect();
    assert!(
        sellable.len() >= 2,
        "the fixture's menu has two categories with items"
    );
    let (first, second) = (sellable[0], sellable[1]);
    let tag = &uuid::Uuid::new_v4().simple().to_string()[..6];
    let name = format!("OB shortcut {tag}");

    // The organization's: the SECOND category first (the manager's order).
    let id = uuid::Uuid::new_v4();
    fx.db
        .execute(
            "INSERT INTO combined_categories (id, org_id, name, name_translations, display_order)
             VALUES ($1, $2, $3, jsonb_build_object('en', $3::text, 'ar', $3::text), 900)",
            &[&id, &org, &name],
        )
        .await
        .unwrap();
    for (position, category) in [second, first].iter().enumerate() {
        fx.db
            .execute(
                "INSERT INTO combined_category_members (combined_category_id, category_id, org_id, position)
                 VALUES ($1, $2, $3, $4)",
                &[&id, &uuid::Uuid::parse_str(&category.id).unwrap(), &org, &(position as i32)],
            )
            .await
            .unwrap();
    }
    let shown = until(&core, "the organization's combined category arrives", |l| {
        l.iter().any(|c| c.name == name)
    })
    .await;
    let mine = shown.iter().find(|c| c.name == name).unwrap();
    assert_eq!(
        mine.sections
            .iter()
            .map(|s| s.category_id.as_str())
            .collect::<Vec<_>>(),
        [second.id.as_str(), first.id.as_str()],
        "the manager's order of categories"
    );
    for (section, category) in mine.sections.iter().zip([second, first]) {
        assert_eq!(
            section.name, category.name,
            "the heading is the category's name"
        );
        let want: Vec<String> = items
            .iter()
            .filter(|i| i.is_active && i.category_id.as_deref() == Some(category.id.as_str()))
            .map(|i| i.id.clone())
            .collect();
        assert_eq!(
            section.item_ids, want,
            "its items, in the menu's order: what its own entry opens"
        );
    }
    assert_eq!(
        mine.item_count as usize,
        mine.sections
            .iter()
            .map(|s| s.item_ids.len())
            .sum::<usize>()
    );

    // The row: every combined category first, then every real one that is on.
    let row = core.category_row().unwrap();
    let combined_count = shown.len();
    assert!(row[..combined_count].iter().all(|e| e.kind == "combined"));
    assert_eq!(
        row[combined_count..]
            .iter()
            .map(|e| (e.kind.as_str(), e.id.as_str()))
            .collect::<Vec<_>>(),
        categories
            .iter()
            .filter(|c| c.is_active)
            .map(|c| ("category", c.id.as_str()))
            .collect::<Vec<_>>(),
        "the real categories all stay, in their own order"
    );

    // The cable pulled: the till answers from its own rows.
    proxy.offline();
    let offline = core.list_combined_categories().unwrap();
    assert_eq!(names(&offline), names(&shown), "offline, the same list");
    assert_eq!(core.category_row().unwrap(), row);
    proxy.online();

    // The branch hides it; then shows it again.
    fx.db
        .execute(
            "INSERT INTO combined_category_branch_hides (combined_category_id, branch_id, org_id) VALUES ($1, $2, $3)",
            &[&id, &branch, &org],
        )
        .await
        .unwrap();
    until(&core, "hidden at this branch, it leaves the till", |l| {
        l.iter().all(|c| c.name != name)
    })
    .await;
    fx.db
        .execute(
            "DELETE FROM combined_category_branch_hides WHERE combined_category_id = $1",
            &[&id],
        )
        .await
        .unwrap();
    until(&core, "shown again, it is back", |l| {
        l.iter().any(|c| c.name == name)
    })
    .await;

    // One of the branch's own: after the organization's.
    let own = uuid::Uuid::new_v4();
    let own_name = format!("OB branch own {tag}");
    fx.db
        .execute(
            "INSERT INTO combined_categories (id, org_id, branch_id, name, name_translations, display_order)
             VALUES ($1, $2, $3, $4, jsonb_build_object('en', $4::text), 0)",
            &[&own, &org, &branch, &own_name],
        )
        .await
        .unwrap();
    fx.db
        .execute(
            "INSERT INTO combined_category_members (combined_category_id, category_id, org_id, position)
             VALUES ($1, $2, $3, 0)",
            &[&own, &uuid::Uuid::parse_str(&first.id).unwrap(), &org],
        )
        .await
        .unwrap();
    let shown = until(&core, "the branch's own arrives", |l| {
        l.iter().any(|c| c.name == own_name)
    })
    .await;
    let at = |n: &str| shown.iter().position(|c| c.name == n).unwrap();
    assert!(
        at(&name) < at(&own_name),
        "the organization's come before the branch's own"
    );

    // Deleted: gone from the till, and the till still sells.
    fx.db
        .execute(
            "DELETE FROM combined_categories WHERE id = ANY($1)",
            &[&vec![id, own]],
        )
        .await
        .unwrap();
    until(&core, "deleted, both leave the till", |l| {
        l.iter().all(|c| c.name != name && c.name != own_name)
    })
    .await;
    assert!(!core.list_menu_items().unwrap().is_empty());
}
