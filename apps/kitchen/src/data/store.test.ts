/// <reference types="node" />
// The board follows the shop's sections while it runs: the core's own list is a
// local read of the synced settings.
import { test } from "node:test";
import assert from "node:assert/strict";
import * as nodeModule from "node:module";

import type { Section, Ticket } from "./types.ts";

const src = new URL("../", import.meta.url);

// The app's own "@/" paths, and the native core replaced by the one below. The
// store and the board rules are the app's own files.
(nodeModule as any).registerHooks({
  resolve(spec: string, ctx: any, next: any) {
    if (spec === "./backend") return { url: "test:backend", shortCircuit: true, format: "module" };
    if (spec.startsWith("@/")) return next(new URL(`${spec.slice(2)}.ts`, src).href, ctx);
    return next(spec, ctx);
  },
  load(url: string, ctx: any, next: any) {
    if (url !== "test:backend") return next(url, ctx);
    return {
      format: "module",
      shortCircuit: true,
      source: "export const backend = () => globalThis.testBackend; export const setDemo = (on) => globalThis.testSetDemo?.(on); export class KitchenFailure extends Error {}",
    };
  },
});

// The board's 30 s chime timer must not keep the test alive.
const every = globalThis.setInterval;
(globalThis as any).setInterval = (...a: any[]) => {
  const t = (every as any)(...a);
  t.unref();
  return t;
};

/** What the core holds: the branch's sections and open tickets, and this screen's own section. */
const core = { sections: [] as Section[], tickets: [] as Ticket[], own: "bar" };
(globalThis as any).testBackend = {
  mock: true,
  state: () => ({ route: "board", mode: "sections", sectionIds: [core.own], pending: 0 }),
  stations: async () => core.sections.map((s) => ({ ...s })),
  tickets: async () => core.tickets.map((t) => ({ ...t, items: t.items.map((l) => ({ ...l })) })),
  ensureSession: async () => {},
  syncNow: async () => {},
  startRealtime: async () => {},
  setLocale: () => {},
  hubEnsure: async () => {},
  hubInFront: async () => {},
  lanStart: async () => {},
  lanStatus: () => ({ running: true, peerCount: 0 }),
};

const { useKitchen } = await import("./store.ts");

const bar: Section = { id: "bar", name: "Bar", isDefault: true, isActive: true };
const grill: Section = { id: "grill", name: "Grill", isDefault: false, isActive: true };
const order = (id: string, station: string): Ticket => ({
  id, roundNumber: 1, sourceType: "order", status: "firing", createdAt: new Date().toISOString(),
  items: [{ id: `${id}-1`, name: "Kofta", qty: 1, modifiers: [], stationId: station, bumped: false }],
});
/** The orders on this screen. */
const onScreen = () =>
  useKitchen.getState().parts.filter((p) => p.sectionId === core.own && !p.done).map((p) => p.orderId);

test("a section switched off: its waiting order moves to the default section's screen", async () => {
  core.sections = [bar, grill];
  core.tickets = [order("kofta", "grill")];
  await useKitchen.getState().boot();
  assert.deepEqual(onScreen(), [], "control: the Grill's order is not the Bar's while the Grill is on");

  core.sections = [bar, { ...grill, isActive: false }]; // the dashboard; the core has pulled it
  await useKitchen.getState().refresh(); // the change event, and every 3 s
  await useKitchen.getState().refresh();
  const live = onScreen();
  await useKitchen.getState().boot(); // the app closed and opened
  assert.deepEqual(onScreen(), ["kofta"], "control: after a restart the Bar has it");
  assert.deepEqual(live, ["kofta"], "the Grill is off, so its order belongs on the Bar's screen, and it is not there");
});

test("a section added: its orders are on its own screen only", async () => {
  core.sections = [bar];
  core.tickets = [];
  await useKitchen.getState().boot();
  core.sections = [bar, grill]; // added in the dashboard, with a screen of its own
  core.tickets = [order("kofta", "grill")];
  await useKitchen.getState().refresh();
  await useKitchen.getState().refresh();
  const live = onScreen();
  await useKitchen.getState().boot();
  assert.deepEqual(onScreen(), [], "control: after a restart the Bar does not have it");
  assert.deepEqual(live, [], "the Grill's order is on the Bar's screen too, so it is cooked twice");
});

test("a handed-off order is back on the pass when there is something to make again", async () => {
  core.sections = [bar];
  const line = order("kofta", "bar").items[0];
  const reads = async (...items: Ticket["items"]) => {
    core.tickets = [{ ...order("kofta", "bar"), items }];
    await useKitchen.getState().refresh();
  };
  /** The orders the pass still shows. */
  const onPass = () => {
    const { parts, handedOff } = useKitchen.getState();
    return parts.filter((p) => !handedOff[p.orderId]).map((p) => p.orderId);
  };
  await useKitchen.getState().boot();
  const made = { ...line, bumped: true };
  await reads(made);
  useKitchen.getState().handOff("kofta");
  await reads(made);
  assert.deepEqual(onPass(), [], "handed off, and nothing new to make");

  await reads(line); // the cook recalled it
  assert.deepEqual(onPass(), ["kofta"], "recalled, so the pass waits for it again");
  await reads(made);
  assert.deepEqual(onPass(), ["kofta"], "made again, and not handed off yet");

  useKitchen.getState().handOff("kofta");
  await reads(made, { ...line, id: "kofta-2" }); // a dish added to it
  assert.deepEqual(onPass(), ["kofta"], "a dish was added, so the pass waits for it");
});
