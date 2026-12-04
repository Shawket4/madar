# Pagination: handoff for the Flutter dashboard half

Working document. **Remove this file before release.** Written 2026-12-04 on the Linux box
(`apex`), for the Claude session on the Mac that builds the Flutter half. Everything below was
read from the committed code unless it says "lead" or "not verified".

## 1. What this is and who owns what

One pagination system for both dashboards (owner's decisions, 2026-12-04, not to be reopened):

1. **The control.** Wide: a rows-per-page picker, a range label ("26–50 of 1,240"), numbered
   pages with gaps (`‹ 1 2 [3] 4 5 … 50 ›`), a "Go to page" field. Narrow and phones: the
   rows-per-page picker, "Page 3 of 50", Previous / Next only.
2. **Rows per page:** 10 / 25 / 50 / 100 / 200, default 25, the same on every list (tables and
   card grids).
3. **Remembered per device, one choice for all lists.** Nothing on the server.
4. **Scope:** every list that pages today moves to the shared control; "Load more" and
   endless-scroll lists are converted; lists that load everything at once are left alone (and
   listed in the report).
5. **The rules live in madar-shared** (`madar-paging`); the dashboards call them and never
   re-implement them.
6. **Exports export everything**: every row matching the filters and sort; the page on screen
   and the rows-per-page choice never limit an export.
7. **Large exports get a confirmation dialog, never a block** (section 7).

**The split.** Linux box: madar-shared rules, MadarDashboard (web), backend if needed, the brain
notes. **Mac (you): the Flutter dashboard**: the pager widget and its provider, moving the
Flutter lists, the Flutter exports and the confirmation dialog. The Linux session does not
touch this repo again except to update this file.

**Branches** (all `feat/pagination`, cut from `origin/main`, pushed by the owner, nothing merged,
tagged or released):

| Repo | Commits on the branch |
|---|---|
| madar-shared | `b56e92d` madar-paging: one pagination rule for both dashboards; `651d861` a large export starts at 5,000 rows (measured), not 10,000 |
| MadarDashboard | `03756f7b` One pagination system: the shared pager, usePaging, and exports that are every row; `443e62f4` more lists; `2297d7e9` generated client; `27bb770f` exports have no row cap (later commits may follow; `git log origin/main..origin/feat/pagination`) |
| MadarRust | `bd6ed51` exports have no row cap: paged orders export, paced export pages; `178812f` `openapi.json` (generated). Section 7a. |
| madar (this) | `b4453944` WIP: bridge exposes the rules + `paging.dart` started; `9d8714a8` WIP: the regenerated dashboard bridge; then this file |

madar `origin/main` was `5e723ad2` (POS 0.20.4) when the branch was cut.

**On the Mac** the user is `shawket`, the repos are `~/Desktop/Madar/<repo>` (`madar`,
`MadarDashboard`, `madar-shared`, `MadarRust`) and the brain vault is `~/madar-brain`. All build
artefacts there were deleted just before this handoff, so the first cargo, Flutter and codegen
runs are full rebuilds: expect the first `tool/gen-bindings-dashboard.sh` to take many minutes,
not the one or two it takes warm. Paths in this file that start `/home/apex/…` are the Linux
box's; the relative paths are the same in both places.

## 2. The shared rule: `madar-paging` (madar-shared `crates/madar-paging/src/lib.rs`)

No I/O, every function total (no input panics). Pages are **1-based** everywhere.

| Item | Signature | Behaviour (pinned by `vectors/paging_vectors.json` and `src/tests.rs`) |
|---|---|---|
| `SIZES` | `[u32; 5]` | `[10, 25, 50, 100, 200]` |
| `DEFAULT_SIZE` | `u32` | `25` |
| `MIN_SLOTS` | `u32` | `5` (first, gap, current, gap, last) |
| `LARGE_EXPORT_ROWS` | `u64` | `5_000` (was `10_000` until madar-shared `651d861`) |
| `is_large_export` | `(rows: u64) -> bool` | `rows >= 5_000`. 4,999 → false, 5,000 → true |
| `normalize_size` | `(requested: i64) -> u32` | one of the five stays; anything else (0, -5, 1, 20, 24, 26, 201, 500, 1000) → 25 |
| `page_count` | `(total: u64, size: i64) -> u32` | `ceil(total / normalize_size(size))`, never below 1: 0 rows → 1 page; 1240 at 25 → 50; 1240 at 200 → 7; `(100, 20)` → 4 (20 is not allowed, counts at 25) |
| `clamp_page` | `(page: i64, page_count: u32) -> u32` | held in `1..=max(page_count,1)`: 0 / negative → 1, 51 of 50 → 50 |
| `page_after_resize` | `(page: i64, old_size: i64, new_size: i64) -> u32` | the page that holds the first row the old page showed: `((page-1) * old) / new + 1` (both sizes normalized; the caller clamps to the new page count, `view` does). (3, 25→50) → 2; (3, 25→10) → 6; (2, 10→25) → 1; (5, 200→10) → 81; (7, 50→200) → 2; page ≤ 0 → 1 |
| `window` | `(page: i64, page_count: u32, slots: u32) -> Vec<Slot>` | see below |
| `go_to` | `(typed: &str, last_page: u32) -> Option<u32>` | see below |
| `view` | `(&Query) -> View` | everything a pager draws; see below |

**`Slot`** is `Page(u32)` or `Gap`; it crosses to the dashboards as a number, **`0` = a gap**.

**`window(page, count, slots)`** (slots below 5 are 5; `page` is clamped first):
- every page when `count <= slots`;
- else first page, gap, `slots - 4` pages around the current one (the odd one out goes after
  it), gap, last page;
- unless a gap would stand for fewer than two pages: near the start it is the first `slots - 2`
  pages, gap, last; near the end first, gap, the last `slots - 2` pages.
- With 7 slots (what both dashboards use): page 3 of 50 → `1 2 3 4 5 … 50`; page 4 → the same;
  page 5 → `1 … 4 5 6 … 50`; page 25 → `1 … 24 25 26 … 50`; page 46 → `1 … 45 46 47 … 50`;
  page 47..50 → `1 … 46 47 48 49 50`; 8 pages, page 4 → `1 2 3 4 5 … 8`, page 5 →
  `1 … 4 5 6 7 8`. With 5 slots, page 25 of 50 → `1 … 25 … 50`.
- Promises (tested for every page of every count to 60, slots 0..11): never wider than the
  cells, starts at 1, ends at the last page, holds the current page, a gap hides ≥ 2 pages, and
  with ≥ 7 slots both neighbours of the current page are always there.

**`go_to(typed, last_page)`**: outer whitespace ignored; a whole number is clamped into
`1..=max(last_page,1)` (`"0"` → 1, `"51"` of 50 → 50, `"007"` → 7, a number too long to hold
→ the last page); ASCII, Arabic-Indic (`٠`–`٩`) and Eastern Arabic-Indic (`۰`–`۹`) digits all
read, mixed too (`"١2"` → 12). Anything else is `None` = **rejected, the list stays where it
is**: `""`, `"   "`, `"abc"`, `"-3"`, `"+3"`, `"2.5"`, `"1,240"`, `"12a"`, `"1 2"`, `"٣٫٥"`.

**`Query`** `{ page: i64, size: i64, total: Option<u64>, shown: u32, has_more: bool, slots: u32 }`
and **`View`** `{ page, size, page_count: Option<u32>, last_page: u32, from: u64, to: u64,
total: Option<u64>, has_prev, has_next, window: Vec<Slot> }`. Three kinds of list:

1. **Known total** (`total: Some(n)`, `has_more: false`): `page` clamped into the page count,
   `from`/`to` are the range label's numbers (1-based rows; **0–0 of 0** on an empty list, which
   is one empty page with window `[1]`), `last_page == page_count`. Example: page 2, size 25,
   total 1240 → `from 26, to 50, total 1240, page_count 50, window [1,2,3,4,5,0,50]`. Page 80 of
   that list → page 50, rows 1226–1240.
2. **Counts nothing** (`total: None`; a limit/offset endpoint): `shown` = rows on this page,
   `has_more` = rows exist past it. The page is NOT clamped (the caller fetched it).
   `page_count` and `total` are `None` (the label has no "of"), `last_page` = this page, plus one
   while `has_more`; the window covers the known pages, the next one, then **ends in a gap**
   while `has_more`. Page 1, 25 shown, more → `from 1, to 25, last_page 2, window [1,2,0]`;
   page 3 with 7 shown and no more → rows 51–57, `window [1,2,3]`.
3. **Rows loaded so far** (`total: Some(held)`, `has_more: true`; a list that holds a window of
   rows from the newest and pages it client-side): the page is held inside the loaded rows
   (a page past them waits on the last loaded page), `page_count`/`total` are `None`,
   `last_page` = loaded pages + 1, window ends in a gap. 100 held at 25, more → `last_page 5,
   window [1,2,3,4,5,0]`.

The vectors file is hand-computed: `sizes`, `default_size`, `large_export_rows`, `large_export`,
`normalize_size`, `resize`, `go_to`, `window`, `view` (28 named cases). The format is documented
in `crates/madar-paging/src/vectors.rs`.

**The threshold: 5,000 rows (changed 2026-12-04, madar-shared `651d861`).** `LARGE_EXPORT_ROWS`
was the 10,000 fallback; the Linux session measured the web exports (real browser, local backend,
no network): the slowest lists take 0.6 to 1 second per 1,000 rows (10,400 tills read 200 a
request: 7.6 s CSV, 8.7 s Excel; 10,700 orders: 6.3 s CSV, 10.4 s Excel; 12,500 customers read
500 a request: 2.6 to 3.4 s), so 5,000 rows is where an export starts to take more than a few
seconds. It is this one constant (and the vector file); neither dashboard holds its own copy, so
the Flutter side needs no code change, only a madar-shared checkout at `651d861` or later.
The owner may still change the number. Always call `is_large_export`, never compare with a literal.

## 3. How each dashboard reaches the rule

### Web (wasm)
`crates/madar-web` (`full` package only; `public` exports none of it) exports, in
`madar-web/src/lib.rs`: `paging_sizes() -> Vec<u32>`, `paging_default_size() -> u32`,
`paging_normalize_size(requested: f64) -> u32`, `paging_resize(page, old_size, new_size: f64) -> u32`,
`paging_go_to(typed: &str, last_page: u32) -> Option<u32>`,
`paging_view(page: f64, size: f64, total: Option<f64>, shown: u32, has_more: bool, slots: u32) -> PagingView`,
`large_export_rows() -> u32`, `is_large_export(rows: f64) -> bool`. JS numbers come in leniently
(`NaN`, a fraction or ±Infinity is 0, which no size is). MadarDashboard wraps them in
`src/lib/paging.ts` (section 5). `node/vectors.test.mjs` runs the vector file through the wasm.

### Flutter dashboard bridge (`rust-core/crates/madar-frb-dashboard/src/api/rules.rs`, commit `b4453944`)
All `#[frb(sync)]`, at the end of the file under "Paged lists (madar-paging)":

| Rust | Dart (generated, `package:rust_bridge_dashboard/rules.dart`) |
|---|---|
| `paging_sizes() -> Vec<u32>` | `Uint32List pagingSizes()` |
| `paging_default_size() -> u32` | `int pagingDefaultSize()` |
| `paging_normalize_size(requested: i64) -> u32` | `int pagingNormalizeSize({required PlatformInt64 requested})` |
| `paging_resize(page: i64, old_size: i64, new_size: i64) -> u32` | `int pagingResize({page, oldSize, newSize})` |
| `paging_go_to(typed: String, last_page: u32) -> Option<u32>` | `int? pagingGoTo({required String typed, required int lastPage})` |
| `paging_view(page: i64, size: i64, total: Option<i64>, shown: u32, has_more: bool, slots: u32) -> PagingView` | `PagingView pagingView({page, size, total, shown, hasMore, slots})` |
| `large_export_rows() -> u32` | `int largeExportRows()` |
| `is_large_export(rows: i64) -> bool` | `bool isLargeExport({required PlatformInt64 rows})` |

`PagingView` (Dart): `int page, size; int? pageCount; int lastPage; BigInt from, to; BigInt? total;
bool hasPrev, hasNext; Uint32List window` (page numbers, `0` = gap). Note `from`/`to`/`total` are
**`BigInt`** (u64): `.toInt()` before formatting. A negative `total` or `rows` is 0.

`Cargo.toml` of `madar-frb-dashboard` gained
`madar-paging = { git = "https://github.com/Shawket4/madar-shared", tag = "v0.19.3" }`. **That tag
does not contain the crate.** Until the owner tags the release after v0.19.3 and every
madar-shared pin is bumped together, this repo builds only against a linked checkout of
madar-shared `feat/pagination` (`b56e92d` or later): see "Traps", the link must sit at the repo
root as well.

### The regenerated bridge (commit `9d8714a8`): state, verified here 2026-12-04 (check complete)
- 5 generated files, +1,072 / −68: `packages/rust_bridge_dashboard/lib/src/generated/api/rules.dart`,
  `frb_generated.dart`, `frb_generated.io.dart`, `frb_generated.web.dart`, and
  `rust-core/crates/madar-frb-dashboard/src/frb_generated.rs`. The deletions are only the
  renumbered `funcId`s (the eight new functions sort into the middle of the list).
- **Verified:** regenerating at `9d8714a8` on this box, linked to madar-shared `b56e92d`, with
  `flutter_rust_bridge_codegen 2.13.0`, gives **zero diff** in the generated files
  (`git status` shows only `rust-core/Cargo.lock`, which is the link). So the committed bridge
  is exactly what the generator writes for `b4453944`; `cargo check -p madar_frb_dashboard`
  passes linked. Nothing was run in Flutter against it (no `flutter test`, no app run).
- **Verified:** a clean `origin/main` (`5e723ad2`) regenerates with **zero diff** on this box for
  both bridges (`tool/gen-bindings-dashboard.sh` and `tool/gen-bindings.sh`, codegen 2.13.0,
  Flutter from `~/flutter`). Do the same check on the Mac before trusting a regeneration there.

### The generation command
The dashboard bridge is generated by **`bash tool/gen-bindings-dashboard.sh`**
(`melos run bridge_dashboard`), not by `tool/gen-bindings.sh`: that one regenerates the POS
bridge (`madar-frb` → `packages/rust_bridge`), which this change does not touch and which must
stay at zero diff. Both scripts refuse any codegen but `=2.13.0`
(`cargo install flutter_rust_bridge_codegen --version 2.13.0 --force`). (The comment in
`packages/rust_bridge_dashboard/flutter_rust_bridge.yaml` still says 2.12.0; the script and the
generated `codegenVersion` say 2.13.0.)

**About the 17,000-line diff** the first session hit: how it was resolved was not recorded, but
this is what I reproduced. The script `cd`s into `packages/rust_bridge_dashboard` before it runs
the generator, and cargo reads `.cargo/config.toml` from the **current directory upward**, so a
link written only at `rust-core/.cargo/config.toml` is invisible to the generator. The generator
then cannot resolve the crate (`no matching package named madar-paging found … tag=v0.19.3`),
still prints `Done!`, and writes a wrong file: with the rest of the tree already generated I got
a one-line diff, `stem: 'madar_frb_dashboard'` → `stem: 'UNKNOWN'`, in `frb_generated.dart`; from
a colder state the damage is larger. The worktree that produced `9d8714a8` has the link at **both**
`<madar>/.cargo/config.toml` and `<madar>/rust-core/.cargo/config.toml` (same content). With
both, the regeneration is clean. So: if a regeneration gives a huge diff or `stem: 'UNKNOWN'`,
the generator did not see the madar-shared link; throw the output away
(`git checkout -- packages/rust_bridge_dashboard rust-core/crates/madar-frb-dashboard/src/frb_generated.rs`),
fix the link, run again. You should not need to regenerate at all unless you change `api/rules.rs`.

## 4. `packages/dashboard_kit/lib/src/paging.dart` (commit `b4453944`): what it does, what it lacks

Hand-written, **never compiled, analysed or tested**. It is not exported from
`dashboard_kit.dart` and nothing imports it.

What is there:
- `DashPaging` (abstract final): `slots = 7`; `sizes`, `defaultSize`, `normalize(int?)`,
  `resize(page, oldSize, newSize)`, `goTo(typed, lastPage)`, `view({page, size, total, shown,
  hasMore, slots})`, `shows(view)` (the web's `pagerShows`), `window(page, size)` /
  `cut(rows, size)` (the web's `pageWindow` / `cutPage`: a limit/offset endpoint with no total is
  asked for `size + 1` rows), `isLargeExport(rows)`. All of them call the bridge.
- `DashPageSizeScope` (InheritedWidget: `size`, `onChanged`; `maybeOf`, `sizeOf`) and
  `DashPageSizeHost` (keeps the choice itself, for tests and the gallery). The design intent:
  dashboard_core fills the scope from a `pageSizeProvider` backed by `preferencesProvider`
  (`dashboard_core/lib/src/gateways/preferences.dart`), the way `exportFormatProvider` feeds
  `DashExportFormatScope`. **Neither the provider nor the scope's installation exists.**
- `DashServerPaging` (`page`, `total`, `hasMore`, `onPageChanged`, `onPageIntent`) and
  `DashRowWindow` (`hasMore`, `loading`, `onMore`, `onIntent`): the value types a table would
  take, the web's `serverPaging` and `more` props. **Nothing consumes them yet.**
- `DashPagination` (StatefulWidget: `view`, `onPageChanged`, `onSizeChanged`, `onPageIntent`,
  `narrow`; `wideMin = 640`): the wide and narrow layouts, written to mirror the web's `Pager`.

What it lacks or gets wrong (known):
1. **Name clash.** `table.dart:1495` already has `class DashPagination` (0-based `pageIndex`,
   `pageCount`, `onChanged`, `onIntent`), used by `DashTable`, `DashEditableCards`
   (`editable_cards.dart:361`), `pricing_page.dart:433` and `kitchen_routing_page.dart:504`.
   Exporting `paging.dart` as it is breaks the build. The old widget must go (replace it and
   every caller), not live beside the new one.
2. **Strings that do not exist.** It reads `t.pagerRowsPerPage`, `t.pagerPageOnly(..)`,
   `t.pagerPageOf(..)`, `t.pagerRange(..)`, `t.pagerCurrentPage(..)`, `t.pagerGoTo`,
   `t.pagerGoToInvalid` from `DashKitStrings` (`foundation/l10n.dart`); none is defined. The
   web's keys are in section 6. `pagerPageOf` should be the existing `common.page`
   (`DashKitStrings.page(int, int)` takes ints today; the pager passes isolated strings).
   `pagerCurrentPage` has no web key: the web marks the current page with `aria-current="page"`
   and labels every number "Page N" (`common.pager.pageOnly`); use the same label and a
   `selected` semantics flag rather than inventing a string. New getters also need their rows in
   `foundation/l10n_tables.dart` (the en/ar tables the kit's tests read), and dashboard_core's
   flat i18n assets need `tool/sync_dashboard_i18n.py --web <MadarDashboard on feat/pagination>`.
3. **Unchecked kit APIs.** `DashSelect(... expand: false, semanticLabel:)`, `DashOption`,
   `DashIconButton(onIntent:)`, `DashIcon.backward/forward`, `DashTextInput(mono:, invalid:,
   textDirection:, textAlign:, textInputAction:, onSubmitted:)`, `DashBreakpoints.isPhone`,
   `DashMetrics.target`, `DashTone.danger.foreground(c)`, `DashButtonSize.compact` were written
   from reading the kit; the parameters I spot-checked exist (`controls.dart`, `select.dart`,
   `buttons.dart`, `foundation/tokens.dart`, `foundation/press.dart`) but the file has never
   been through the analyser.
4. The house rule is **no `setState`** (Riverpod); `_DashPaginationState` and `DashPageSizeHost`
   use it for the typed text and the rejected flag. The kit itself does use local state in
   places; decide by the kit's existing convention.
5. No tests, no gallery entry, not wired into `DashTable` / `DashEditableCards`, no provider, no
   list moved, no export work, no dialog.

Treat `paging.dart` as a draft of the shape, not as code that works.

## 5. The web design to mirror (MadarDashboard `feat/pagination`)

Files: `src/lib/paging.ts` (calls the wasm, the device preference), `src/hooks/use-paging.ts`
(`usePaging`, `useRowWindow`, `usePagerView`), `src/components/app/pager.tsx` (`Pager`,
`pagerShows`), `src/components/app/data-table.tsx` and `editable-cards.tsx` (both page through
them), `src/data/scope/list-search.ts` + `use-list-filters.ts` (`?page=` and `?size=`),
`src/data/api/keep-while-paging.ts`, `src/lib/export-all.ts`, `src/components/app/export-button.tsx`.

**The pager draws only what `view` says.** It computes no page count, window or range itself.

- **Wide layout** (`data-layout="wide"`), in reading order: `Rows per page` label + a select of
  the five sizes; the range `26–50 of 1,240` (no "of" when `total` is null: just `26–50`); then
  `‹`, the numbered window (the current page is the filled button, `aria-current="page"`, each
  number labelled "Page N"; a gap is a plain `…`, not focusable), `›`; then, only when
  `last_page > 1`, the label `Go to page` and a 4-character numeric field. Enter submits: a
  valid number goes there (clamped) and the field clears; anything else shows `Enter a page
  number` beside the field, marks it invalid, and the list does not move; typing again clears
  the error.
- **Narrow layout** (`data-layout="narrow"`): the size select (its label visually hidden, kept
  for screen readers), `Page 3 of 50` (`Page 3` when the page count is unknown), `‹` and `›`.
  No numbers, no go-to field.
- **When narrow:** the screen is a phone (web: viewport < 768 px; the kit's own phone
  breakpoint is 760) **or** the pager's own row is narrower than **640 px** (a table in a side
  sheet or a tight column on a desktop). A `narrow` prop forces it.
- **When there is no pager at all** (`pagerShows`): a list on page 1 with no next page and at
  most 10 rows (the smallest size) shows no control; otherwise it shows even on a single page,
  so the size can be changed. Also hidden on an error and during a first load with no rows.
- **RTL / Arabic:** the row mirrors; the chevrons flip (`rtl:rotate-180`), Previous is on the
  reading-start side. All figures are **Latin digits in both languages** (`fmtNumber`,
  `numberingSystem: "latn"`, thousands separators: `1,240`), and every figure or range inside a
  sentence is wrapped in LRI…PDI (U+2066 … U+2069) so `26–50` never reverses in Arabic. The
  go-to field is `dir="ltr"`, centred; it accepts Arabic-Indic digits because the rule does.
- **Slots:** 7 (`PAGER_SLOTS`), on every wide pager.
- **Prefetch:** Next and the number buttons warm that page's read on intent
  (`onPrefetchPage(page)`, 1-based), through the existing intent helper (`DashIntent` in the kit).

**The hook `usePaging({ url?, resetKey? })` → `{ page, size, setPage, setSize }`:**
- `size` = the route's `?size=` when the link names one, else the device's choice;
- `page` = the route's `?page=` when the list is URL-bound, else local state that returns to 1
  whenever `resetKey` (the filters) changes;
- `setSize(n)`: normalises, **remembers it for every list on the device**, and moves to
  `page_after_resize(page, oldSize, n)` so the first visible row stays on screen;
- `setPage(n)`: on a URL-bound list, moving off page 1 also writes the size beside the page
  (so a link to page 3 always shows the rows it showed).
- A page past the end (rows deleted, an old link) is written back as the last real page once
  the read has settled, but only when the total is known.

**The size, remembered:** `localStorage` key `madar.list.pageSize`, one value for all lists,
read through `normalize_size` (a stored 20 or junk is 25). All mounted lists update at once
(a store subscription). `?size=` is never kept in the per-list session memory: re-entering a
list from the sidebar opens it at the device's size. Flutter equivalent: one key in
`PreferencesGateway`, one provider, the scope above the shell; a route's `size` query parameter
wins for that view if the Flutter routes carry one (the two dashboards share URLs).

**How lists were moved (three shapes):**
1. **Server-paged with a total** (orders, tills, combos, menu items, pricing items and add-ons,
   kitchen routing, rewards members): the page calls `usePaging`, sends `page` and
   `per_page: paging.size`, and passes `serverPaging={{ ...paging, total }}` to the table or card
   grid. The per-screen constants (20 / 24 / 25 / 50) are gone; the sidebar prefetch reads the
   same size (`listPageSize(values)`) so it warms the same cache key.
2. **Limit/offset with no total** (customers, a customer's bookings): one page is asked for as
   `limit: size + 1, offset: (page-1)*size` (`pageWindow`), cut to `size` rows (`cutPage`), and
   the extra row's presence is `hasMore`. "Load more" is gone.
3. **A window of rows held from the newest** (transfers, waste: their search and sort run in
   the browser over the rows held): `useRowWindow({ resetKey, step, max })` fetches `step` rows,
   the table pages them client-side with `more={{ hasMore, loading, onMore }}`, and paging past
   the held rows widens the window by a step up to the endpoint's ceiling. `step`/`max` are
   fetch sizes (100/500 transfers, 100/1000 waste), never the rows on a page.
4. **Client-side tables** (everything that loads all its rows): `DataTable` /
   `EditableCardGrid` page the rows they hold with the same pager and the device size; their old
   `pageSize` prop is gone. A search, sort or column filter returns to page 1.

What a list shows, its filters, sorting and columns did not change.

## 6. Strings (web `src/i18n/locales/{en,ar}.json`; use the same words)

| Key | EN | AR |
|---|---|---|
| `common.pager.label` | Pagination | التنقل بين الصفحات |
| `common.pager.rowsPerPage` | Rows per page | عدد الصفوف في الصفحة |
| `common.pager.range` | `{{range}} of {{total}}` | `{{range}} من {{total}}` |
| `common.pager.pageOnly` | `Page {{page}}` | `صفحة {{page}}` |
| `common.pager.goTo` | Go to page | انتقل إلى صفحة |
| `common.pager.goToInvalid` | Enter a page number | أدخل رقم صفحة |
| `common.page` (existing) | `Page {{current}} of {{total}}` | (existing) |
| `common.previous` / `common.next` (existing) | Previous / Next | (existing) |
| `export.large.title` | `Export {{rows}} rows?` | `تصدير {{rows}} صف؟` |
| `export.large.body` | `This export has {{rows}} rows and may take a while.` | `هذا التصدير يحتوي على {{rows}} صف وقد يستغرق بعض الوقت.` |
| `export.large.narrow` | Narrow the filters (dates, branch) for a smaller file. | ضيّق عوامل التصفية (التواريخ، الفرع) للحصول على ملف أصغر. |
| `export.large.confirm` | Export anyway | تصدير على أي حال |
| `export.large.cancel` | Change filters | تغيير عوامل التصفية |
| `export.progress.rows` | `{{rows}} rows so far` | `{{rows}} صف حتى الآن` |
| `export.progress.rowsOf` | `{{rows}} of {{total}} rows` | `{{rows}} من {{total}} صف` |
| `export.progress.cancel` | Cancel export | إلغاء التصدير |
| `export.progress.cancelled` | Export cancelled. Nothing was saved. | أُلغي التصدير. لم يُحفظ أي ملف. |

The range is `{{from}}–{{to}}` with an en dash (U+2013), both numbers through the number
formatter. These strings are as committed in `03756f7b`; if the Linux session changes any, this
table is updated in the same push.

## 7. Exports and the large-export dialog (as built on the web)

**The export rule.** An export re-runs the list's own query with the list's own filters and
sort and walks it to the end; the page on screen, the rows-per-page choice, and (for a window
list) the rows loaded so far never limit it. The walk's page size is its own (`fetchAllPages`,
500 a request; endpoints may clamp it lower, so the walk stops on an **empty** page, never on a
short one, and advances by what arrived). Every export request carries the header
`X-Madar-Export: 1` (the backend throttles exports by intent). The Flutter side has the same
pieces in `dashboard_core/lib/src/gateways/export.dart` (it says it ports `export-all.ts`
"with a hard ceiling"): audit every Flutter export the same way (visible page only? loaded
rows only? a cap?).

**The dialog** (`LargeExportDialog` in `export-button.tsx`), exact behaviour:
- It opens when the user presses Download in the Export panel **and** the file's row count is
  known up front **and** `is_large_export(rows)` is true (`rows >= 5,000`). The count is what
  the screen already knows: the list's server total, or the number of rows held in memory
  (`rowCount` on `ExportButton` / `ExportFile`). The orders export uses its own approximate
  total the same way.
- Below the threshold: no dialog; the export starts with that one click.
- Count not known up front: no dialog; the export starts at once and is never interrupted.
- Content: title `Export 12,400 rows?`; body `This export has 12,400 rows and may take a
  while.` followed by `Narrow the filters (dates, branch) for a smaller file.`; buttons
  `Change filters` (outline, first) and `Export anyway` (primary, last). No close (×) button.
- `Export anyway` closes the dialog and runs the **full** export, every row.
- `Change filters`, Escape, or a click outside closes it and exports **nothing**. It does not
  navigate anywhere or touch the filters.
- It is a confirmation, never a refusal, and it is not an inline notice.
- **While an export runs:** the Export button shows the rows gathered (`1,500 of 12,400 rows`
  when the endpoint reports a total, `1,500 rows so far` when not) and a Cancel (×, labelled
  `Cancel export`) beside it. Cancel stops the walk at the next page, saves nothing, and shows
  the toast `Export cancelled. Nothing was saved.`; it is not treated as a failure (no error
  toast, no shake). A single-request export shows only the busy state.
- The kit already has `showDashConfirm(context, title:, description:, confirmLabel:,
  cancelLabel:)` (`overlays.dart`), which resolves false on Cancel, Escape or a tap outside:
  it fits this dialog as it is.

**The old hard stop is gone.** `export-all.ts` used to refuse a walk above 50,000 rows
(`EXPORT_ROW_CEILING`). The owner decided against any hard cap: see section 7a, which now
governs.

## 7a. NO HARD CAPS on exports (owner, 2026-12-04, after section 7 was written)

**The owner's decision:** "The exports should be all with a warning popup, not flat out capped."
The large-export dialog (section 7) is the ONLY gate. No export may refuse, stop early or
truncate because of a row count: at or above the threshold the user confirms, then the export
writes every row, however many there are. This replaces the "Open on the web" paragraph at the
end of section 7: the web's `EXPORT_ROW_CEILING = 50_000` is REMOVED. Remove the Flutter
equivalent too (`dashboard_core/lib/src/gateways/export.dart` says it ports `export-all.ts`
"with a hard ceiling"), and any other cap that refuses or cuts an export.

**What the web does now (MadarDashboard `27bb770f`), to mirror:**
- `fetchAllPages` has no ceiling: the walk ends on an empty page (or when the rows gathered
  reach the endpoint's total). Progress and Cancel as in section 7.
- **A paced walk waits, it does not fail.** The backend (below) serves an export's pages past
  its first 300 as ordinary requests; when the person's general allowance is spent the answer
  is `429` with body code `RATE_LIMITED` and a `Retry-After` header (seconds). The walk waits
  that long (2 s when the header is missing; never less than 250 ms or more than 30 s), asks
  for the SAME page again, and gives up only after 20 waits in a row on one page. Cancel
  during a wait stops at once. A `429` with code `EXPORT_RATE_LIMITED` ("too many exports in a
  minute": more than 10 separate exports) is still a refusal and is not retried.
- **Excel's own limit, 1,048,576 rows a sheet:** a longer sheet continues on further sheets of
  the same workbook, in order, no row dropped: `Orders`, `Orders (2)`, `Orders (3)` (the name
  cut so it stays inside 31 characters). Each part has the banner, the header row and its own
  totals row. A flat sheet's data starts on row 8, so a sheet carries 1,048,569 data rows, or
  1,048,568 with a totals row. The done toast then reads
  `Exported {{rows}} rows on {{sheets}} sheets: one Excel sheet holds {{max}} rows.`
  (AR: `تم تصدير {{rows}} صف على {{sheets}} أوراق: ورقة Excel الواحدة تتسع لـ {{max}} صف.`),
  key `excel.doneSheets`.
- **The PDF printer's limit, 10,000 rows a document** (`POST /exports/pdf`, MadarRust
  `src/exports/pdf.rs` `MAX_ROWS`, counted as: a group band 1, a table its rows + footer rows
  + 1; it answers 400 above that): a longer PDF is sent as several documents, each within the
  limit, saved as `<name>-part-1-of-3.pdf`, `…-part-2-of-3.pdf`, …; a table that does not fit
  continues in the next file under the same header, its footer and totals stay with its last
  rows; a small table is never cut (it starts the next file). Toast, key `excel.donePdfParts`:
  `Exported {{rows}} rows as {{files}} PDF files: one PDF holds {{max}} rows.`
  (AR: `تم تصدير {{rows}} صف في {{files}} ملفات PDF: ملف PDF الواحد يتسع لـ {{max}} صف.`).
- **A CSV has no limit**; the web writes it in slices of 5,000 rows rather than one string.
- The removed string: `export.tooLarge` (EN and AR) no longer exists.

**Backend changes the Flutter exports must use (MadarRust `feat/pagination` ``bd6ed51` (code) and `178812f` (openapi.json)`;
additive, old clients unaffected):**
- `GET /orders/export` no longer refuses above 50,000 orders, and takes two new optional
  query params: `limit` (1 to 2,000; more is clamped) and `offset` (default 0). With `limit`
  the answer is one page, newest first (`created_at DESC, id DESC`, stable across pages);
  `total` and `summary` describe the WHOLE export on every page; `ingredient_costs` covers the
  orders of that page (merge the maps across pages if you read it). Without `limit` it is
  every order in one body, as before. **Walk it by pages** (the web asks 500 a page) so a
  large export shows progress, can be cancelled and never holds one huge response; drop a
  repeated order id (an order rung up mid-walk shifts the pages by one).
- `GET /orders/export` now also honours `order_type` (`dine_in` / `delivery`) and `channel`
  (`in_mall` / `outside`) exactly as `GET /orders` does. Until now they were ignored, so a list
  filtered to delivery exported every order: send the list's own filters.
- Export pages (`X-Madar-Export: 1`) past the first 300 of one export are no longer refused
  with `EXPORT_RATE_LIMITED`; they are served as ordinary requests (see "A paced walk").
  `Retry-After` is exposed to browsers (CORS).
- `openapi.json` on that branch has the new params: regenerate the madar-core API crate and
  the Flutter dashboard's Dart client from it (the Linux session regenerated only the web's
  orval client).

**Still limited on the server, not changed, reported to the owner** (the files hold exactly
what the screen's report holds; do not work around them in Flutter): the Operations reports
answer at most 1,000 rows (`src/reports/sales.rs` clamp); the legal audit report's history is
its latest 500 entries and its breakdowns the top 10 (`src/reports/legal.rs`); the till
sessions report refuses a range with more than 5,000 sessions (`src/reports/handlers.rs`
`MAX_TILL_SESSIONS`).

## 8. Flutter dashboard lists: an inventory (LEAD, from a grep on this branch, not verified)

Grep: `perPage: N`, `pageSize`, `DashLoadMore`, `DashPagination` under
`packages/dashboard_features`, `dashboard_core`, `dashboard_kit` (tests and mocks excluded).
Pages are named in the brain vault's `Reference/Screens/Dashboard screens.md`.

**Server-paged today (own page-size constant):**
- Orders: `sell/lib/src/orders/orders_providers.dart:26` `ordersPerPage = 20`, `orders_page.dart:389`
- Tills: `sell/lib/src/tills/tills_data.dart:77` `tillsPerPage = 20`, `tills_sections.dart:603`
- Combos: `catalog_offers/lib/src/combos/combos_providers.dart:16` `combosPerPage = 25`, `combos_page.dart:299`
- Menu items: `catalog_menu/lib/src/items/items_providers.dart:14` `itemsPerPage = 24`
- Pricing: `catalog_menu/lib/src/pricing/pricing_model.dart:16` `pricingPerPage = 24`; `pricing_page.dart:433` draws the old `DashPagination` itself
- Kitchen routing: `setup/lib/src/kitchen/kitchen_data.dart:68` `kitchenCatalogPerPage = 50`; `kitchen_routing_page.dart:504` draws the old `DashPagination` itself

**"Load more" today (`DashLoadMore`, `table.dart:125`):**
- Customers: `sell/lib/src/customers/customers_list.dart:287` (`_pages++`)
- Rewards members: `setup/lib/src/loyalty/members_pane.dart:371` (the web pages these by server total now)
- Waste: `inventory/lib/src/waste/waste_page.dart:210`
- Transfers: `inventory/lib/src/transfers/transfers_page.dart:394`
- (the web also converted a customer's bookings section; look for its Flutter twin in `sell/lib/src/customers/`)

**Client-side `DashTable` / `DashEditableCards` with a hard-coded `pageSize`:**
`bookings_page.dart:676` (50), `basira_result.dart:463` (25), `inventory_low_stock.dart:101` (50),
`fin_profitability.dart:353` (50), `fin_sales.dart:377` (50), `fin_inventory.dart:311` (25),
`tills_sessions_table.dart:216` (50), `inventory_report_table.dart:71` (25),
`reorder_tab.dart:155` (50), `today_parts.dart:308` (12), `devices_table.dart:119` (20),
`client_versions.dart:230` (20), `activation_codes.dart:105` (10), `review_page.dart:232` (20),
`ops_analytics.dart:638,775,903` (50), `deals_page.dart:42` and `discounts_page.dart:42`
(`static const int pageSize = 10`, sliced by hand), the kit defaults `table.dart:177`
(`pageSize = 10`) and `editable_cards.dart:85` (`pageSize = 24`).

**Not lists (leave their sizes):** `perPage: 1` / `limit: 1` count probes (`tills_data.dart:146`,
`overview_pane.dart:39`), option and catalogue reads (`bases_providers.dart:47` 500,
`studio_providers.dart:79` 200, `ingredients_data.dart:39` 50: check whether this one is a list),
top-N report reads in `ops_data.dart` (500 / 24 / 50 / 20), `basira_controller.dart:130`.

Files that mention the export walk or the export header (start of the Flutter export audit):
`dashboard_core/lib/src/gateways/export.dart`, `reports/lib/src/financial/fin_export.dart`,
`reports/lib/src/operations/ops_export.dart`, `reports/lib/src/shared/export_api.dart`,
`catalog_menu/lib/src/items/items_export.dart`, `inventory/.../transfers_page.dart`,
`transfers_data.dart`, `waste_page.dart`, `waste_data.dart`,
`team/lib/src/attendance/attendance_providers.dart`, `sell/lib/src/tills/tills_data.dart`,
`setup/lib/src/loyalty/members_pane.dart`, `setup/lib/src/kitchen/kitchen_routing_page.dart`,
`sell/lib/src/customers/customers_list.dart`. The web's transfers export had a real bug of this
kind (it sent the window's status instead of the status tab); check the Flutter twin.

## 9. Traps

1. **The madar-shared link must be at the repo root too.** `madar-shared/dev/link.sh on` writes
   `<consumer>/.cargo/config.toml`; for this repo the consumer is `rust-core`, but
   `tool/gen-bindings-dashboard.sh` runs the generator from `packages/rust_bridge_dashboard`, and
   cargo only looks upward from the current directory. Link both: `dev/link.sh on <madar>/rust-core`
   and copy the same file to `<madar>/.cargo/config.toml` (both are git-ignored through
   `info/exclude`). The cargokit platform builds (`flutter run`, Xcode, Gradle) also run cargo
   from other directories: check they see the link before trusting an app build.
2. **Never commit `rust-core/Cargo.lock` while linked** (it shows the shared crates as local
   paths; CI runs `--locked`). It is uncommitted on this branch on purpose. `dev/link.sh off`
   before any commit that includes it.
3. **The pin is a placeholder.** `madar-paging … tag = "v0.19.3"` cannot resolve. The release
   step is: the owner tags madar-shared, then every madar-shared pin in this repo moves to that
   tag together (`madar-frb-dashboard`, `madar-core`, and the rest) and `Cargo.lock` is
   re-resolved unlinked. Until then CI on this branch cannot build the dashboard bridge.
4. **Codegen pinned `=2.13.0`**, and a regeneration that did not see the link prints `Done!`
   and writes garbage (`stem: 'UNKNOWN'`, or a five-figure diff). A clean regeneration of this
   change is +1,072 / −68 over 5 files. The POS bridge must not change at all.
5. **Never `dart fix`** in this repo (it corrupts it) and **never `cargo fmt`** in `rust-core`.
6. **`DashPagination` exists twice** (section 4, point 1).
7. **`BigInt`** for `from`, `to`, `total` in the generated `PagingView`; `PlatformInt64` for the
   i64 parameters (a plain `int` on native; check the web build of the Flutter dashboard if it
   has one).
8. **A gap is `0`** in `window`; pages are 1-based in the rule, while the old Flutter widgets
   and several providers are 0-based (`pageIndex`). Convert at one boundary.
9. **Do not clamp a page yourself, and do not write a page back while the total is unknown**
   (a list still loading, or a counts-nothing list): the web only writes the clamped page back
   once the read has settled with a known total, otherwise a deep link flashes back to page 1.
10. **Exports, prefetchers of option lists, top-N widgets and `perPage: 1` count probes keep
    their own sizes**; they never read the device preference.
11. **`per_page` 200 on the backend:** the rule's largest size is 200 because the backend's list
    endpoints accept at least that. The Linux session is checking every endpoint behind a moved
    web list; anything that clamps lower or lacks a total will be listed here when found.
12. The kit's strings come in two places (`DashKitStrings` getters + `l10n_tables.dart`) and the
    app's flat i18n assets are synced from the web repo by `tool/sync_dashboard_i18n.py`; its
    default `--web` path is `/Users/shawket/Desktop/Madar/MadarDashboard`, which is the Mac's:
    that checkout must be on `feat/pagination` when you sync, or the pager and export strings
    are missing.
13. madar-shared's vectors reach Flutter tests through the web repo
    (`tool/sync_web_vectors.py` copies `MadarDashboard/src/lib/*_vectors.json` into
    `packages/dashboard_core/test/vectors/`), and each copy is checked against a
    `.source.json` naming a madar-shared **tag**. `paging_vectors.json` is not vendored in the
    web repo yet (that is a release step after the tag); until then read it straight from the
    linked madar-shared checkout in a test, and switch to `sharedVectors('paging')` after the
    release.

## 10. Unconfirmed choices (made for the owner, listed in the Linux report)

Page and size in the URL (`?page=`, `?size=`) where the route allows, the device preference as
the default when the URL names no size; exports, prefetchers, top-N widgets and count probes
keep their own sizes; a pager is hidden on a single page of ten rows or fewer; the window uses
7 cells; the threshold is 5,000 rows (measured; the fallback was 10,000).
