/*
 * Board rules, pure. Bump, outbox and the feed live in madar-core; what's here
 * is how one device draws that feed — split by section (OF-1), aged (KB-3),
 * counted (KB-6). Moves into the core with the multi-section binding (APP-2).
 */
import type { KitchenLine, KitchenPart, Section, SourceType, Ticket } from "../../data/types.ts";

export type AgeTone = "fresh" | "amber" | "red" | "done";

/** Per branch (KB-3); per section is an open question. */
export const AMBER_MIN = 5;
export const RED_MIN = 10;
/** A card the cook just finished stays on the board, green, this long. */
export const DONE_LINGER_MS = 2500;
/** KB-4: a finished part can be recalled this long after the kitchen finished it. */
export const RECALL_MS = 10 * 60_000;
/** KB-5: while a part is late the chime rings again this often. */
export const LATE_REPEAT_MS = 30_000;

export function ageMs(createdAt: string, now: number): number {
  return Math.max(0, now - Date.parse(createdAt));
}

/** "7:05", "12:40", "1:02:09" — mono, counting up. */
export function formatAge(ms: number): string {
  const s = Math.floor(ms / 1000);
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const ss = String(s % 60).padStart(2, "0");
  return h ? `${h}:${String(m).padStart(2, "0")}:${ss}` : `${m}:${ss}`;
}

export function ageTone(part: KitchenPart, now: number): AgeTone {
  if (part.done) return "done";
  const min = ageMs(part.createdAt, now) / 60_000;
  return min >= RED_MIN ? "red" : min >= AMBER_MIN ? "amber" : "fresh";
}

/** A waiter's bill is dine-in (with or without a table yet); a counter order is takeaway. */
export function sourceOf(t: Pick<Ticket, "sourceType" | "tableLabel">): SourceType {
  if (t.sourceType === "online") return "online";
  return t.sourceType === "open_ticket" || t.tableLabel ? "dine_in" : "takeaway";
}

/**
 * The number a cook calls out, as the POS prints it after its "#": the core's
 * `display_ref` — a till sale's device code and sequence (`36B-12`, the
 * receipt's "Order #36B-12"), a waiter's ticket `T-10` (tickets are numbered
 * per branch, with no device). A round fired offline has no reference yet: the
 * id's tail stands in.
 */
export function shortRef(displayRef: string | undefined, id: string): string {
  return displayRef?.trim() || id.slice(-4).toUpperCase();
}

const live = (l: KitchenLine) => !l.voided;

/** Every line that still counts is bumped. */
export function isComplete(items: KitchenLine[]): boolean {
  const lines = items.filter(live);
  return lines.length > 0 && lines.every((l) => l.bumped);
}

/**
 * The feed → one part per (ticket, section). A line with no station goes to the
 * branch's default section (KS-4), and so does a line whose station is no
 * longer an active section when `sections` is given (sweep APPS-U3: a station
 * deleted or switched off since the fire showed its lines on no board).
 * Voided tickets never show.
 */
export function toParts(tickets: Ticket[], defaultSectionId: string | undefined, sections?: Section[]): KitchenPart[] {
  const live = sections ? new Set(sections.filter((s) => s.isActive).map((s) => s.id)) : undefined;
  const out: KitchenPart[] = [];
  for (const t of tickets) {
    if (t.status === "voided") continue;
    const bySection = new Map<string, KitchenLine[]>();
    for (const l of t.items) {
      const own = l.stationId && (!live || live.has(l.stationId)) ? l.stationId : undefined;
      const sid = own ?? defaultSectionId ?? "";
      const list = bySection.get(sid) ?? [];
      list.push({ ...l, voided: false });
      bySection.set(sid, list);
    }
    for (const [sectionId, items] of bySection) {
      out.push({
        id: `${t.id}:${sectionId}`,
        orderId: t.id,
        kitchenRef: shortRef(t.displayRef, t.id),
        sectionId,
        sourceType: sourceOf(t),
        tableLabel: t.tableLabel,
        roundNumber: t.roundNumber,
        createdAt: t.createdAt,
        firedAtWall: t.firedAtWall,
        orderedAt: t.orderedAt,
        finishedAt: t.finishedAt,
        items,
        done: isComplete(items),
      });
    }
  }
  return out;
}

/** A card older than this says when it was ordered: its round may have been long on its way. */
export const ORDERED_AT_AFTER_MS = 15 * 60_000;

/** "Ordered at 2:05 PM" on an old card, where the core gave the words. */
export function orderedLine(p: Pick<KitchenPart, "orderedAt" | "createdAt" | "done">, now: number): string | undefined {
  return !p.done && now - Date.parse(p.createdAt) > ORDERED_AT_AFTER_MS ? p.orderedAt : undefined;
}

/** The board: open parts for these sections, plus ones just finished here, oldest first (KB-2). */
export function boardParts(parts: KitchenPart[], sectionIds: string[], now: number, finishedAt: Record<string, number>): KitchenPart[] {
  return parts
    .filter((p) => sectionIds.includes(p.sectionId))
    .filter((p) => !p.done || now - (finishedAt[p.id] ?? 0) < DONE_LINGER_MS)
    .sort((a, b) => Date.parse(a.createdAt) - Date.parse(b.createdAt));
}

/**
 * KB-4: finished parts a cook can bring back, newest first: those still on an
 * open ticket, and whole tickets the kitchen finished in the last
 * [`RECALL_MS`] (the core keeps them a while, sweep APPS-W2-1).
 */
export function recallable(parts: KitchenPart[], sectionIds: string[], now: number): KitchenPart[] {
  return parts
    .filter((p) => sectionIds.includes(p.sectionId) && p.done)
    .filter((p) => !p.finishedAt || now - Date.parse(p.finishedAt) < RECALL_MS)
    .sort((a, b) => Date.parse(b.finishedAt ?? b.createdAt) - Date.parse(a.finishedAt ?? a.createdAt));
}

/** KB-5: the parts a chime announces, those not on the board last time. */
export function newParts(seen: ReadonlySet<string>, parts: KitchenPart[]): KitchenPart[] {
  return parts.filter((p) => !p.done && !seen.has(p.id));
}

/** KB-5: is any part late (red), so the alert repeats? */
export function anyLate(parts: KitchenPart[], now: number): boolean {
  return parts.some((p) => ageTone(p, now) === "red");
}

/**
 * KB-5 (sweep APPS-W2-3): ring for this read? New work, the chime on, and not
 * the board's first read (`seen` null): opening the app on a full board does
 * not ring for every order on it.
 */
export function shouldRing(seen: ReadonlySet<string> | null, parts: KitchenPart[], chime: boolean): boolean {
  return chime && seen !== null && newParts(seen, parts).length > 0;
}

/**
 * KB-5 (review S11): the parts this screen chimes and repeats for: its own
 * sections; the expo hears every order. The grill does not ring for coffee.
 */
export function ownParts(parts: KitchenPart[], sectionIds: string[], mode: string): KitchenPart[] {
  return mode === "expo" ? parts : parts.filter((p) => sectionIds.includes(p.sectionId));
}

/**
 * One board update, for the chime: whether to ring, and what is seen now.
 * Only a real read of the board counts (review N1): a re-split of what was
 * already there (sections loading at boot, over the empty initial list) is
 * not the first read, so the first real read still rings for nothing.
 */
export function chimeStep(
  seen: ReadonlySet<string> | null,
  parts: KitchenPart[],
  o: { chime: boolean; fromRead: boolean },
): { ring: boolean; seen: ReadonlySet<string> | null } {
  if (!o.fromRead) return { ring: false, seen };
  return { ring: shouldRing(seen, parts, o.chime), seen: new Set(parts.map((p) => p.id)) };
}

/** All-day strip (KB-6): waiting quantity per item, most first. */
export function allDay(parts: KitchenPart[]): { name: string; qty: number }[] {
  const m = new Map<string, number>();
  for (const p of parts) {
    for (const l of p.items) {
      if (l.bumped || l.voided) continue;
      m.set(l.name, (m.get(l.name) ?? 0) + l.qty);
    }
  }
  return [...m].map(([name, qty]) => ({ name, qty })).sort((a, b) => b.qty - a.qty || a.name.localeCompare(b.name));
}

export type PartStatus = "waiting" | "cooking" | "done";

/** Expo (EX-1): a section's part is waiting (nothing bumped), cooking (some) or done. */
export function partStatus(part: KitchenPart): PartStatus {
  if (part.done) return "done";
  return part.items.some((l) => l.bumped && !l.voided) ? "cooking" : "waiting";
}

/** EX-2: ready when every part of the order is done. */
export function orderReady(parts: KitchenPart[]): boolean {
  return parts.length > 0 && parts.every((p) => p.done);
}
