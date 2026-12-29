/// <reference types="node" />
// Run: npm test (node --test, no framework).
import { test } from "node:test";
import assert from "node:assert/strict";

import type { Ticket } from "../../data/types.ts";
import {
  ageTone, allDay, anyLate, boardParts, formatAge, LATE_REPEAT_MS, newParts, orderedLine, orderReady, partStatus, RECALL_MS, recallable, RED_MIN,
  shouldRing, toParts, chimeStep, ownParts,
} from "./logic.ts";

const NOW = Date.parse("2026-10-08T12:00:00Z");
const ago = (min: number) => new Date(NOW - min * 60_000).toISOString();

function ticket(over: Partial<Ticket> = {}): Ticket {
  return {
    id: "t1", kitchenRef: "41", displayRef: "T-41", tableLabel: "T4", roundNumber: 1, sourceType: "open_ticket", status: "firing",
    createdAt: ago(1),
    items: [
      { id: "a", name: "Kofta", qty: 2, modifiers: [], stationId: "grill", bumped: false },
      { id: "b", name: "Salad", qty: 1, modifiers: [], stationId: "cold", bumped: false },
      { id: "c", name: "Bread", qty: 1, modifiers: [], bumped: false },
    ],
    ...over,
  };
}

test("an old card says when it was ordered, where the core gave the words", () => {
  const line = (min: number, over: Partial<Ticket> = {}) =>
    orderedLine(toParts([ticket({ createdAt: ago(min), orderedAt: "Ordered at 2:05 PM", ...over })], "grill")[0], NOW);
  assert.equal(line(16), "Ordered at 2:05 PM");
  assert.equal(line(14), undefined);
  assert.equal(line(16, { orderedAt: undefined }), undefined);
});

test("a ticket splits by section; an unrouted line goes to the default (KS-4)", () => {
  const parts = toParts([ticket()], "grill");
  assert.deepEqual(parts.map((p) => [p.sectionId, p.items.map((l) => l.id)]), [["grill", ["a", "c"]], ["cold", ["b"]]]);
  assert.equal(parts[0].sourceType, "dine_in");
  assert.equal(toParts([ticket({ tableLabel: undefined, sourceType: "order" })], "grill")[0].sourceType, "takeaway");
  assert.equal(toParts([ticket({ tableLabel: undefined })], "grill")[0].sourceType, "dine_in");
  // The core's short number, as the POS prints it; the id's tail before a ref exists.
  assert.equal(toParts([ticket({ kitchenRef: "ARK-261011-36B-0012", displayRef: "36B-12" })], "grill")[0].kitchenRef, "36B-12");
  assert.equal(toParts([ticket({ displayRef: undefined, id: "abc-12ef" })], "grill")[0].kitchenRef, "12EF");
  assert.deepEqual(toParts([ticket({ status: "voided" })], "grill"), []);
});

test("age tone steps at 5 and 10 minutes", () => {
  const at = (min: number) => toParts([ticket({ createdAt: ago(min) })], "grill")[0];
  assert.equal(ageTone(at(4.9), NOW), "fresh");
  assert.equal(ageTone(at(5), NOW), "amber");
  assert.equal(ageTone(at(10), NOW), "red");
});

test("formatAge", () => {
  assert.equal(formatAge(65_000), "1:05");
  assert.equal(formatAge(3_725_000), "1:02:05");
});

test("board: own sections, oldest first; a finished part lingers only if finished here", () => {
  const done = ticket({ id: "t3", items: [{ id: "x", name: "Kofta", qty: 1, modifiers: [], stationId: "grill", bumped: true }] });
  const parts = toParts([ticket({ id: "t2", createdAt: ago(0.5) }), ticket({ createdAt: ago(9) }), done], "grill");
  assert.deepEqual(boardParts(parts, ["grill"], NOW, {}).map((p) => p.orderId), ["t1", "t2"]);
  assert.deepEqual(boardParts(parts, ["grill"], NOW, { "t3:grill": NOW - 1000 }).map((p) => p.orderId), ["t1", "t3", "t2"]);
  assert.deepEqual(recallable(parts, ["grill"], NOW).map((p) => p.orderId), ["t3"]);
});

test("all-day counts waiting lines only", () => {
  const t = ticket();
  t.items[2].bumped = true;
  assert.deepEqual(allDay(toParts([t, ticket({ id: "t2" })], "grill")), [
    { name: "Kofta", qty: 4 }, { name: "Bread", qty: 1 }, { name: "Salad", qty: 2 },
  ].sort((a, b) => b.qty - a.qty || a.name.localeCompare(b.name)));
});

test("expo: waiting, cooking, done, ready", () => {
  const t = ticket();
  const [grill, cold] = toParts([t], "grill");
  assert.equal(partStatus(grill), "waiting");
  t.items[0].bumped = true;
  assert.equal(partStatus(toParts([t], "grill")[0]), "cooking");
  t.items.forEach((l) => (l.bumped = true));
  assert.equal(orderReady(toParts([t], "grill")), true);
  assert.equal(orderReady([grill, cold]), false);
});

// ── Sweep 2026-12 (T6) ──────────────────────────────────────────────────────

test("APPS-W2-1: a ticket the kitchen finished is Ready on the expo and recallable for 10 minutes", () => {
  const finished = (id: string, min: number) =>
    ticket({ id, status: "ready", finishedAt: ago(min), items: [{ id: `${id}-l`, name: "Kofta", qty: 1, modifiers: [], stationId: "grill", bumped: true }] });
  const parts = toParts([finished("f1", 1), finished("f12", 12), ticket({ id: "open" })], "grill");
  assert.equal(orderReady(parts.filter((p) => p.orderId === "f1")), true, "the expo sees it ready");
  assert.equal(parts.find((p) => p.orderId === "f1")?.finishedAt, ago(1));
  assert.deepEqual(recallable(parts, ["grill"], NOW).map((p) => p.orderId), ["f1"], "recall: the last ten minutes only");
  assert.equal(RECALL_MS, 10 * 60_000);
  // Not on the board itself: a finished part leaves it (unless it was just finished here).
  assert.deepEqual(boardParts(parts, ["grill"], NOW, {}).map((p) => p.orderId), ["open"]);
});

test("APPS-U3: a line on a section that no longer exists goes to the default section", () => {
  const t = ticket({ items: [{ id: "a", name: "Kofta", qty: 1, modifiers: [], stationId: "deleted", bumped: false }] });
  const sections = [
    { id: "grill", name: "Grill", isDefault: true, isActive: true },
    { id: "cold", name: "Cold", isDefault: false, isActive: false },
  ];
  assert.deepEqual(toParts([t], "grill", sections).map((p) => p.sectionId), ["grill"]);
  const onInactive = ticket({ items: [{ id: "b", name: "Salad", qty: 1, modifiers: [], stationId: "cold", bumped: false }] });
  assert.deepEqual(toParts([onInactive], "grill", sections).map((p) => p.sectionId), ["grill"], "an inactive one too");
  assert.deepEqual(toParts([t], "grill").map((p) => p.sectionId), ["deleted"], "without the list, as before");
});

test("KB-5 (from madar #21): only a part not seen before rings, and only while it is not done", () => {
  const parts = toParts([ticket({ id: "a" }), ticket({ id: "b" })], undefined);
  const seen = new Set(parts.filter((p) => p.orderId === "a").map((p) => p.id));
  const fresh = newParts(seen, parts);
  assert.ok(fresh.length > 0 && fresh.every((p) => p.orderId === "b"), "only the new order's parts");
  assert.deepEqual(newParts(new Set(parts.map((p) => p.id)), parts), [], "nothing new, no chime");
  assert.deepEqual(newParts(new Set(), parts.map((p) => ({ ...p, done: true }))), [], "a finished part is not news");
});

test("KB-5 (from madar #21): the alert repeats while a part is red", () => {
  const [late] = toParts([ticket({ id: "a", createdAt: ago(RED_MIN) })], undefined);
  const [fresh] = toParts([ticket({ id: "b", createdAt: ago(1) })], undefined);
  assert.equal(anyLate([fresh], NOW), false);
  assert.equal(anyLate([fresh, late], NOW), true);
  assert.equal(LATE_REPEAT_MS, 30_000);
});

test("APPS-W2-3: the chime rings for new work when it is on, never on the first read, never when off", () => {
  const parts = toParts([ticket({ id: "a" })], "grill");
  assert.equal(shouldRing(new Set(), parts, true), true, "a new order, chime on");
  assert.equal(shouldRing(new Set(), parts, false), false, "chime off: silent");
  assert.equal(shouldRing(null, parts, true), false, "the board's first read is not news");
  assert.equal(shouldRing(new Set(parts.map((p) => p.id)), parts, true), false, "nothing new");
});

// ── Review round 1 ──────────────────────────────────────────────────────────

test("S11: the chime and the late repeat are for this screen's own sections; the expo hears every order", () => {
  const parts = toParts([ticket({ id: "a" })], "grill"); // a grill part (a + c) and a cold part (b)
  assert.deepEqual(ownParts(parts, ["grill"], "sections").map((p) => p.sectionId), ["grill"]);
  assert.deepEqual(ownParts(parts, ["grill"], "expo").map((p) => p.sectionId), ["grill", "cold"]);
  const coldOnly = toParts([ticket({ id: "b", items: [{ id: "x", name: "Salad", qty: 1, modifiers: [], stationId: "cold", bumped: false }] })], "grill");
  const seen = new Set<string>();
  assert.equal(chimeStep(seen, ownParts(coldOnly, ["grill"], "sections"), { chime: true, fromRead: true }).ring, false, "the bar's order is not the grill's news");
  const lateCold = toParts([ticket({ id: "c", createdAt: ago(RED_MIN), items: [{ id: "y", name: "Salad", qty: 1, modifiers: [], stationId: "cold", bumped: false }] })], "grill");
  assert.equal(anyLate(ownParts(lateCold, ["grill"], "sections"), NOW), false, "another section's late order does not repeat here");
});

test("N1: a re-split before the first real read is not the first read", () => {
  const parts = toParts([ticket({ id: "a" })], "grill");
  // Boot: sections load and re-split the empty initial tickets.
  let step = chimeStep(null, [], { chime: true, fromRead: false });
  assert.equal(step.seen, null, "nothing was read yet");
  // The first read of the board: everything on it is already there, no ring.
  step = chimeStep(step.seen, parts, { chime: true, fromRead: true });
  assert.equal(step.ring, false);
  // A new order on the next read rings.
  const more = toParts([ticket({ id: "a" }), ticket({ id: "n" })], "grill");
  assert.equal(chimeStep(step.seen, more, { chime: true, fromRead: true }).ring, true);
  assert.equal(chimeStep(step.seen, more, { chime: false, fromRead: true }).ring, false, "chime off");
});
