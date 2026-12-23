#!/usr/bin/env node
// Generate dashboard_core's navigation data from the web dashboard's own
// config, by EVALUATING it (not by reading it with regexes):
//
//   - src/config/nav.ts            NAV, the module-tagged extra routes
//   - src/features/settings/settings-nav.ts   SETTINGS_NAV
//   - the redirect-only route files under src/routes/_app/** (a `beforeLoad`, no `component`)
//
// esbuild (from MadarDashboard/node_modules) bundles each into a temp dir with
// the Lucide icon imports stubbed to their names and TanStack Router's
// createFileRoute/redirect stubbed to capture what a redirect does. Probe
// addresses are sent through each redirect (bare, with a branch picked, with
// each old tab) to learn which parameters it keeps and where each tab went.
//
//   node tool/gen_dashboard_nav.mjs [--web <dir>]     write lib/src/generated/nav.dart
//   node tool/gen_dashboard_nav.mjs --json            print the evaluated web data (for the parity test)
//   node tool/gen_dashboard_nav.mjs --check           exit 1 when nav.dart is stale
//
// The web repo is read-only: nothing is written inside it.
import { execFileSync } from "node:child_process";
import { createRequire } from "node:module";
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync, mkdirSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const OUT = join(ROOT, "packages", "dashboard_core", "lib", "src", "generated", "nav.dart");
const argv = process.argv.slice(2);
const webAt = argv.indexOf("--web");
const WEB = resolve(webAt >= 0 ? argv[webAt + 1] : "/Users/shawket/Desktop/Madar/MadarDashboard");
const JSON_MODE = argv.includes("--json");
const CHECK = argv.includes("--check");

/**
 * Web pages the Flutter dashboard has no page for: left out of the generated
 * nav (sidebar rows and settings panes, a path or everything under it), its
 * module and feature routes, the redirects that land on them and the --json
 * the parity test reads, so the nav never offers a dead link. Remove an entry
 * when its page lands.
 *   /settings/plan  Settings > Plan (Free plan); owner call 2026-10-19.
 *   /rewards/...    Rewards by Madar's card designer and messages: its overview, members, programme and
 *                   automations are here, and FLUTTER_ADDS links to the rest.
 *   /admin/prospects  the café sales pipeline (super admin).
 * Production by Madar and Rewards by Madar have hosts of their own on the live web (VITE_PRODUCTION_URL,
 * VITE_REWARDS_URL); this generator evaluates nav.ts with an empty env, so it sees their pages as pages.
 */
const WEB_ONLY = ["/settings/plan", "/rewards/card", "/rewards/notifications", "/admin/prospects"];
/** Rows this app adds: a link to the rest of Rewards, in Madar's own web app (the live web's own row, `REWARDS_URL`). */
const FLUTTER_ADDS = {
  "nav.rewards": [
    { to: "/rewards-app", site: "rewards", caps: ["loyalty.members.list", "loyalty.read"], module: "pos", feature: "loyalty", labelKey: "nav.rewardsOpen", fallback: "Rewards by Madar", icon: "ExternalLink", everyday: true },
  ],
};
const webOnly = (p) => WEB_ONLY.some((w) => p === w || p.startsWith(`${w}/`));

/** The web's evaluated nav with WEB_ONLY taken out. */
function forFlutter(web) {
  const leaves = web.nav.flatMap((g) => g.entries);
  const panes = web.settings.flatMap((g) => g.items);
  for (const p of WEB_ONLY) {
    if (![...leaves, ...panes].some((l) => l.to === p || l.to.startsWith(`${p}/`))) throw new Error(`WEB_ONLY ${p} is no longer a web page: drop it from the list`);
  }
  const nav = web.nav
    .map((g) => ({ ...g, entries: [...g.entries.filter((e) => !webOnly(e.to)), ...(FLUTTER_ADDS[g.labelKey] ?? [])] }))
    .filter((g) => g.entries.length > 0);
  const settings = web.settings.map((g) => ({ ...g, items: g.items.filter((i) => !webOnly(i.to)) })).filter((g) => g.items.length > 0);
  // The web's MODULE_ROUTES and FEATURE_ROUTES rule (nav.ts), over the nav Flutter shows.
  const routesOf = (key, groups, extra) => [...groups.flatMap((g) => g.entries).filter((l) => l[key] && l.to !== "/" && !l.site).map((l) => [l.to, l[key]]), ...extra];
  for (const [key, extra, all] of [["module", web.extraModuleRoutes, web.moduleRoutes], ["feature", web.extraFeatureRoutes, web.featureRoutes]]) {
    if (JSON.stringify(routesOf(key, web.nav, extra)) !== JSON.stringify(all)) throw new Error(`the web's ${key} routes rule changed: update routesOf in tool/gen_dashboard_nav.mjs`);
  }
  const here = (rs) => rs.filter(([p]) => !webOnly(p));
  return {
    nav,
    settings,
    extraModuleRoutes: here(web.extraModuleRoutes),
    moduleRoutes: routesOf("module", nav, here(web.extraModuleRoutes)),
    extraFeatureRoutes: here(web.extraFeatureRoutes),
    featureRoutes: routesOf("feature", nav, here(web.extraFeatureRoutes)),
    redirects: web.redirects
      .filter((r) => !webOnly(r.to))
      .map((r) => ({ ...r, cases: r.cases.filter((c) => !webOnly(c.to)) })),
  };
}

const require = createRequire(join(WEB, "package.json"));
const esbuild = require("esbuild");

/**
 * Lucide icon -> MadarIcon catalog name (design_system/lib/src/icons.dart).
 * Every icon the two nav files use must be here; the generator refuses an
 * unmapped one so a new web icon is a conscious choice.
 */
const ICONS = {
  Armchair: "table",
  ArrowLeftRight: "arrow.up.arrow.down",
  BadgePercent: "percent",
  Gauge: "bar-chart-3",
  Gift: "gift",
  Target: "target",
  Boxes: "shippingbox",
  Building2: "building.2",
  ExternalLink: "external-link",
  Factory: "factory",
  Printer: "printer",
  CalendarClock: "calendar",
  CalendarRange: "calendar.days",
  CalendarHeart: "calendar",
  ChefHat: "fork.knife",
  ClipboardCheck: "checkmark.seal",
  ClipboardList: "list.bullet.rectangle",
  Coins: "banknote",
  Combine: "combine",
  Contact: "person.fill",
  CreditCard: "creditcard",
  CupSoda: "cat.drink",
  FileBarChart: "chart.pie",
  Gem: "creditcard",
  HandCoins: "banknote",
  HandPlatter: "person",
  Home: "house",
  Image: "camera",
  ImageIcon: "camera",
  Inbox: "tray",
  Languages: "globe",
  Layers: "layers",
  LayoutDashboard: "square.grid.2x2",
  Link2: "link",
  ListChecks: "list.bullet",
  MapPin: "mappin.and.ellipse",
  MessageCircle: "text.bubble",
  Network: "network",
  Package: "shippingbox",
  Palette: "sun.max",
  Plug: "link",
  QrCode: "qrcode",
  Receipt: "receipt",
  ReceiptText: "receipt",
  Sandwich: "cat.lunch",
  Scale: "building.columns",
  Landmark: "building.columns",
  BookOpen: "note.text",
  BookText: "doc.text",
  ListTree: "list.bullet.rectangle",
  Settings: "gearshape",
  Settings2: "gearshape",
  Shapes: "square.grid.2x2.fill",
  ShoppingCart: "cart",
  SlidersHorizontal: "slider.horizontal.3",
  Star: "star",
  Store: "storefront",
  Tablet: "iphone",
  Telescope: "sparkles",
  TicketPercent: "percent",
  Trash2: "trash",
  Timer: "clock",
  TrendingUp: "arrow.up.right",
  Truck: "bicycle",
  UserRound: "person",
  Users: "person.2",
  Utensils: "fork.knife",
  Wallet: "wallet",
  UtensilsCrossed: "fork.knife",
};

const kebab = (s) => s.replace(/([a-z0-9])([A-Z])/g, "$1-$2").replace(/([A-Za-z])(\d)/g, "$1-$2").toLowerCase();

function resolveTs(base) {
  for (const ext of ["", ".ts", ".tsx", "/index.ts", "/index.tsx", ".js"]) {
    const p = base + ext;
    if (existsSync(p) && statSync(p).isFile()) return p;
  }
  throw new Error(`cannot resolve ${base}`);
}

const STUBS = {
  // Every named import resolves to its own name: `Armchair` -> "Armchair".
  "lucide-react": Object.keys(require("lucide-react"))
    .filter((k) => /^[A-Za-z_$][\w$]*$/.test(k) && k !== "default")
    .map((k) => `export const ${k} = ${JSON.stringify(k)};`)
    .join("\n"),
  "@tanstack/react-router": `
    export const createFileRoute = (path) => (opts) => ({ path, opts });
    export const redirect = (r) => r;
    export const Outlet = () => null;`,
};

/** Expose nav.ts's private route table to the generator (in the bundle only). */
const NAV_EXTRA = `\nexport { EXTRA_MODULE_ROUTES as __EXTRA_MODULE_ROUTES, MODULE_ROUTES as __MODULE_ROUTES, EXTRA_FEATURE_ROUTES as __EXTRA_FEATURE_ROUTES, FEATURE_ROUTES as __FEATURE_ROUTES };\n`;

async function bundle(contents, tmp, name) {
  const outfile = join(tmp, `${name}.mjs`);
  await esbuild.build({
    stdin: { contents, resolveDir: join(WEB, "src"), loader: "ts" },
    bundle: true,
    format: "esm",
    platform: "node",
    outfile,
    // What the redirects' helpers import on the way (axios) requires Node's own modules.
    banner: { js: 'import { createRequire as __nodeRequire } from "node:module"; const require = __nodeRequire(import.meta.url);' },
    logLevel: "error",
    // Vite's env object: nav.ts reads `env` (the Rewards host), whose schema
    // has a default for everything the nav needs.
    define: { "import.meta.env": "{}" },
    plugins: [
      {
        name: "web-stubs",
        setup(b) {
          b.onResolve({ filter: /.*/ }, (a) => {
            if (STUBS[a.path] !== undefined) return { path: a.path, namespace: "stub" };
            if (a.path.startsWith("@/")) return { path: resolveTs(join(WEB, "src", a.path.slice(2))) };
            return undefined;
          });
          b.onLoad({ filter: /.*/, namespace: "stub" }, (a) => ({ contents: STUBS[a.path], loader: "js" }));
          b.onLoad({ filter: /src[\\/]config[\\/]nav\.ts$/ }, (a) => ({
            contents: readFileSync(a.path, "utf8") + NAV_EXTRA,
            loader: "ts",
          }));
        },
      },
    ],
  });
  return import(pathToFileURL(outfile).href);
}

function walk(dir, out = []) {
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    const p = join(dir, e.name);
    if (e.isDirectory()) walk(p, out);
    else if (/\.tsx?$/.test(e.name)) out.push(p);
  }
  return out.sort();
}

// ── The redirects, learnt by probing ─────────────────────────────────────

const SCOPE = { branchId: "probe-branch", preset: "probe-preset", from: "probe-from", to: "probe-to" };
/** Parameters no redirect decides by; `zzz` is one nobody knows, so it rides along only when everything does. */
const INERT = { status: "p-status", dept: "p-dept", q: "p-q", role: "p-role", section: "p-section", for: "p-for", days: "p-days", report: "p-report", zzz: "p-zzz" };
/** What a redirect may decide by, in the order it asks. */
const DECIDES = ["access", "branches", "user", "view", "edit", "ptab", "tab"];
/** Two at once, where the web reads both. */
const PAIRS = [{ view: "clients", all: "true" }];

const words = (file) => {
  const text = readFileSync(file, "utf8");
  const near = [...text.matchAll(/from "(@\/features\/[^"]*(?:redirect|old-link)[^"]*)"/g)].map((m) => readFileSync(resolveTs(join(WEB, "src", m[1].slice(2))), "utf8"));
  return [...new Set([text, ...near].flatMap((t) => t.match(/[A-Za-z][\w-]*/g) ?? []))];
};

/** Where one probe lands: the page (`:name` for what the old address or a parameter fills), what rides along, what is set. */
function land(route, path, search) {
  const { opts } = route;
  const names = [...path.matchAll(/\$(\w+)/g)].map((m) => m[1]);
  const params = Object.fromEntries(names.map((n) => [n, `path-${n}`]));
  // As the router does it: the route's own validated search over the shell's.
  const scope = Object.fromEntries(Object.keys(SCOPE).filter((k) => k in search).map((k) => [k, search[k]]));
  const seen = opts.validateSearch ? { ...scope, ...opts.validateSearch({ ...search }) } : { ...search };
  let thrown;
  try {
    opts.beforeLoad({ search: seen, location: { href: "/probe", pathname: "/probe" }, params });
  } catch (e) {
    thrown = e;
  }
  if (!thrown || typeof thrown.to !== "string") throw new Error(`${path}: beforeLoad did not redirect${thrown ? `: ${thrown.stack ?? thrown}` : ""}`);
  const own = typeof thrown.search === "function" ? thrown.search(seen) : (thrown.search ?? {});
  const kept = [];
  const set = {};
  for (const [k, v] of Object.entries(own)) {
    if (v === undefined || v === "") continue;
    // A word the redirect decided by is its own answer, even when it says the same word again.
    if (v === search[k] && !(k === "tab" && !String(v).startsWith("p-"))) kept.push(k);
    else set[k] = String(v);
  }
  const given = thrown.params && typeof thrown.params === "object" ? thrown.params : params;
  const fill = {}; // the new page's parameter -> the old address's, or `?key`
  for (const n of [...thrown.to.matchAll(/\$(\w+)/g)].map((m) => m[1])) {
    const v = given[n];
    const fromPath = names.find((p) => params[p] === v);
    const fromKey = Object.keys(search).find((k) => search[k] === v);
    if (!fromPath && !fromKey) throw new Error(`${path}: nothing in the old address fills $${n} (${v})`);
    fill[n] = fromPath ? fromPath : `?${fromKey}`;
  }
  return { to: thrown.to.replace(/\$(\w+)/g, ":$1"), fill, kept, set, replace: !!thrown.replace };
}

const same = (a, b) => JSON.stringify([a.to, a.fill, a.set]) === JSON.stringify([b.to, b.fill, b.set]);

function learn(route, rel, vocabulary) {
  const raw = route.path.replace(/^\/_app/, "").replace(/_(?=\.|\/|$)/g, "").replace(/\/$/, "") || "/";
  const at = (extra, scope = SCOPE) => land(route, raw, { ...scope, ...INERT, ...extra });
  const { branchId, ...noBranch } = SCOPE;
  // A page about "the branch in the top bar": its own page with a branch, the list without one.
  const describe = (extra) => {
    const hit = at(extra);
    const without = at(extra, noBranch);
    return hit.fill.branchId === "?branchId" ? { ...hit, fill: {}, branch: true, setWithout: without.set, without: without.to } : hit;
  };
  const base = describe({});
  // Which of the deciding parameters ride along when they decide nothing.
  const rides = DECIDES.filter((k) => at({ [k]: `p-${k}` }).kept.includes(k));
  const all = base.kept.includes("zzz");
  const cases = [];
  const add = (when, probe) => {
    const hit = describe(probe);
    if (!same(hit, base) && !cases.some((c) => same(c, hit) && JSON.stringify(c.when) === JSON.stringify(when))) cases.push({ when, ...hit });
  };
  for (const pair of PAIRS) if (Object.keys(pair).every((k) => vocabulary.includes(k))) add(pair, pair);
  for (const key of DECIDES) {
    const any = describe({ [key]: `p-${key}` });
    for (const w of rides.includes(key) ? [] : vocabulary) {
      if (!same(describe({ [key]: w }), any)) add({ [key]: w }, { [key]: w });
    }
    if (!same(any, base)) add({ [key]: "*" }, { [key]: `p-${key}` });
  }
  const known = [...Object.keys(SCOPE), ...Object.keys(INERT).filter((k) => k !== "zzz")];
  const strip = (h) => {
    const out = { to: h.to, set: h.set };
    if (Object.keys(h.fill).length) out.fill = h.fill;
    if (h.branch) Object.assign(out, { branch: true, without: h.without, setWithout: h.setWithout });
    return out;
  };
  return {
    from: raw.replace(/\$(\w+)/g, ":$1"),
    ...strip(base),
    query: all ? "all" : base.kept.length ? "keys" : "none",
    keys: all ? [] : [...known.filter((k) => base.kept.includes(k)), ...rides],
    // Everything rides along but these.
    drop: all ? [...known.filter((k) => !base.kept.includes(k)), ...DECIDES.filter((k) => !rides.includes(k))] : [],
    cases: cases.map((c) => ({ when: c.when, ...strip(c) })),
    replace: base.replace,
    source: rel,
  };
}

async function evaluate() {
  const tmp = mkdtempSync(join(tmpdir(), "fdash-nav-"));
  try {
    const nav = await bundle(
      `export { NAV, __EXTRA_MODULE_ROUTES, __MODULE_ROUTES, __EXTRA_FEATURE_ROUTES, __FEATURE_ROUTES } from "@/config/nav";
       export { SETTINGS_NAV } from "@/features/settings/settings-nav";`,
      tmp,
      "nav",
    );
    const routes = join(WEB, "src", "routes");
    const files = walk(join(routes, "_app")).filter((f) => {
      const s = readFileSync(f, "utf8");
      return /\bbeforeLoad\b/.test(s) && !/\bcomponent\s*[:,]/.test(s) && !f.endsWith("route.tsx");
    });
    const m = await bundle(files.map((f, i) => `export { Route as r${i} } from ${JSON.stringify(f)};`).join("\n"), tmp, "routes");
    const redirects = files.map((f, i) => learn(m[`r${i}`], relative(routes, f).split("\\").join("/"), words(f)));
    return forFlutter({
      nav: nav.NAV,
      settings: nav.SETTINGS_NAV,
      extraModuleRoutes: nav.__EXTRA_MODULE_ROUTES,
      moduleRoutes: nav.__MODULE_ROUTES,
      extraFeatureRoutes: nav.__EXTRA_FEATURE_ROUTES,
      featureRoutes: nav.__FEATURE_ROUTES,
      redirects,
    });
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
}

const dstr = (s) => (s == null ? "null" : `'${String(s).replace(/\\/g, "\\\\").replace(/'/g, "\\'").replace(/\$/g, "\\$").replace(/\n/g, "\\n")}'`);
const dlist = (xs) => `<String>[${xs.map(dstr).join(", ")}]`;

function icon(name, where) {
  const mapped = ICONS[name];
  if (!mapped) throw new Error(`${where}: Lucide icon "${name}" has no MadarIcon mapping in tool/gen_dashboard_nav.mjs`);
  return mapped;
}

const gateParts = (g) => [
  ...(g.caps ? [`caps: ${dlist(g.caps)}`] : []),
  ...(g.module ? [`module: ${dstr(g.module)}`] : []),
  ...(g.feature ? [`feature: ${dstr(g.feature)}`] : []),
];
const tabsPart = (l) =>
  l.tabs ? [`tabs: <NavTab>[${l.tabs.map((t) => `NavTab(${[`value: ${dstr(t.value)}`, `labelKey: ${dstr(t.labelKey)}`, `fallback: ${dstr(t.fallback)}`, ...gateParts(t)].join(", ")})`).join(", ")}]`] : [];

function leaf(l, indent) {
  if (l.children || l.href) throw new Error(`${l.to}: the nav has ${l.children ? "sub-menus" : "links to another site"} again: teach the generator and NavLeaf`);
  const parts = [
    `to: ${dstr(l.to)}`,
    `labelKey: ${dstr(l.labelKey)}`,
    `fallback: ${dstr(l.fallback)}`,
    `icon: ${dstr(icon(l.icon, l.to))}`,
    `lucide: ${dstr(kebab(l.icon))}`,
    ...gateParts(l),
    ...tabsPart(l),
  ];
  if (l.everyday) parts.push("everyday: true");
  if (l.words) parts.push(`words: (key: ${dstr(l.words.key)}, fallback: ${dstr(l.words.fallback)})`);
  if (l.add) parts.push(`add: NavAdd(to: ${dstr(l.add.to)}, labelKey: ${dstr(l.add.labelKey)}, fallback: ${dstr(l.add.fallback)}, any: <NavGate>[${l.add.any.map((g) => `NavGate(${gateParts(g).join(", ")})`).join(", ")}])`);
  if (l.site) parts.push(`site: ${dstr(l.site)}`);
  if (l.superAdminOnly) parts.push("superAdminOnly: true");
  if (l.setup) parts.push("setup: true");
  return `${indent}NavLeaf(${parts.join(", ")}),`;
}

const dmap = (m) => `<String, String>{${Object.entries(m).map(([k, v]) => `${dstr(k)}: ${dstr(v)}`).join(", ")}}`;

/** Where one redirect (or one of its cases) lands. */
function landing(r) {
  const parts = [`to: ${dstr(r.to)}`];
  if (Object.keys(r.set).length) parts.push(`set: ${dmap(r.set)}`);
  const fill = Object.fromEntries(Object.entries(r.fill ?? {}).filter(([k, v]) => k !== v));
  if (Object.keys(fill).length) parts.push(`fill: ${dmap(fill)}`);
  if (r.branch) parts.push(`noBranch: RedirectTo(to: ${dstr(r.without)}${Object.keys(r.setWithout).length ? `, set: ${dmap(r.setWithout)}` : ""})`);
  return `RedirectTo(${parts.join(", ")})`;
}

function toDart(d) {
  const o = [];
  const w = (s) => o.push(s);
  w("// GENERATED by tool/gen_dashboard_nav.mjs from MadarDashboard src/config/nav.ts,");
  w("// src/features/settings/settings-nav.ts and the redirect-only route files under");
  w("// src/routes/_app. DO NOT EDIT: re-run the tool.");
  w("// ignore_for_file: type=lint");
  w("");
  w("import 'package:dashboard_core/src/routes/nav.dart';");
  w("");
  w("/// The sidebar (`NAV`).");
  w("const List<NavGroup> dashNav = <NavGroup>[");
  for (const g of d.nav) {
    w(`  NavGroup(labelKey: ${dstr(g.labelKey)}, fallback: ${dstr(g.fallback)}, ${g.bare ? "bare: true, " : ""}entries: <NavLeaf>[`);
    for (const e of g.entries) w(leaf(e, "    "));
    w("  ]),");
  }
  w("];");
  w("");
  w("/// Settings panes, in order (`SETTINGS_NAV`).");
  w("const List<SettingsNavGroup> settingsNav = <SettingsNavGroup>[");
  for (const g of d.settings) {
    w(`  SettingsNavGroup(labelKey: ${dstr(g.labelKey)}, fallback: ${dstr(g.fallback)}, items: <SettingsNavLeaf>[`);
    for (const i of g.items) {
      const parts = [
        `to: ${dstr(i.to)}`,
        `labelKey: ${dstr(i.labelKey)}`,
        `fallback: ${dstr(i.fallback)}`,
        `descKey: ${dstr(i.descKey)}`,
        `desc: ${dstr(i.desc)}`,
        `icon: ${dstr(icon(i.icon, i.to))}`,
        `lucide: ${dstr(kebab(i.icon))}`,
        ...gateParts(i),
        ...tabsPart(i),
      ];
      if (i.allCaps) parts.push(`allCaps: ${dlist(i.allCaps)}`);
      if (i.superAdminOnly) parts.push("superAdminOnly: true");
      if (i.freeOnly) throw new Error(`${i.to}: freeOnly has no Dart side yet`);
      w(`    SettingsNavLeaf(${parts.join(", ")}),`);
    }
    w("  ]),");
  }
  w("];");
  w("");
  w("/// Pages that belong to a module but have no nav leaf (`EXTRA_MODULE_ROUTES`).");
  w("const List<(String, String)> extraModuleRoutes = <(String, String)>[");
  for (const [p, m] of d.extraModuleRoutes) w(`  (${dstr(p)}, ${dstr(m)}),`);
  w("];");
  w("");
  w("/// The same for the plan's features (`EXTRA_FEATURE_ROUTES`).");
  w("const List<(String, String)> extraFeatureRoutes = <(String, String)>[");
  for (const [p, f] of d.extraFeatureRoutes) w(`  (${dstr(p)}, ${dstr(f)}),`);
  w("];");
  w("");
  w("/// The settings language pane's icon (`LANGUAGE_ICON`).");
  w(`const String languageIcon = ${dstr(ICONS.Languages)};`);
  w("");
  w("/// The web's redirect-only routes: old paths and where they land now.");
  w("const List<LegacyRedirect> legacyRedirects = <LegacyRedirect>[");
  for (const r of d.redirects) {
    const parts = [`from: ${dstr(r.from)}`, `target: ${landing(r)}`, `source: ${dstr(r.source)}`];
    if (r.cases.length) parts.push(`cases: <RedirectCase>[${r.cases.map((c) => `RedirectCase(when: ${dmap(c.when)}, target: ${landing(c)})`).join(", ")}]`);
    if (r.query !== "none") parts.push(`query: RedirectQuery.${r.query}`);
    if (r.keys.length) parts.push(`keys: ${dlist(r.keys)}`);
    if (r.drop.length) parts.push(`drop: ${dlist(r.drop)}`);
    if (r.replace) parts.push("replace: true");
    w(`  LegacyRedirect(${parts.join(", ")}),`);
  }
  w("];");
  return o.join("\n") + "\n";
}

/** The text as `dart format` writes it (the repo's CI checks formatting). */
function dartFormat(text) {
  const dir = mkdtempSync(join(tmpdir(), "fdash-nav-fmt-"));
  try {
    const p = join(dir, "nav.dart");
    writeFileSync(p, text);
    execFileSync("dart", ["format", "--language-version=3.11", p], { stdio: "ignore" });
    return readFileSync(p, "utf8");
  } catch {
    return text;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const data = await evaluate();
if (JSON_MODE) {
  process.stdout.write(JSON.stringify({ ...data, icons: ICONS }) + "\n");
} else {
  const text = dartFormat(toDart(data));
  const current = existsSync(OUT) ? readFileSync(OUT, "utf8") : null;
  if (current !== text) {
    if (CHECK) {
      console.error(`stale: ${OUT} (run node tool/gen_dashboard_nav.mjs)`);
      process.exit(1);
    }
    mkdirSync(dirname(OUT), { recursive: true });
    writeFileSync(OUT, text);
    console.log(`wrote ${relative(ROOT, OUT)}`);
  }
}
