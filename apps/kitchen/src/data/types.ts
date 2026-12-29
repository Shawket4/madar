/*
 * Kitchen types. `Ticket`, `Line`, `Branch`, `Section` and `DeviceState` are
 * the binding's own shapes (rust-core/crates/madar-kitchen-ffi, generated into
 * modules/madar-kitchen-core) so the native and mock backends are
 * interchangeable. `KitchenPart` is what the screens draw: one section's share
 * of a ticket (spec OF-1).
 */

export type SourceType = "dine_in" | "takeaway" | "online";
export type NetState = "online" | "lan" | "offline";
export type DeviceMode = "sections" | "expo";
export type Route = "setup" | "login" | "sections" | "board";

export interface Branch {
  id: string;
  name: string;
}

/** A kitchen section — `kitchen_stations` row (KS-1). */
export interface Section {
  id: string;
  name: string;
  isDefault: boolean;
  isActive: boolean;
}

/** Binding `Line`: names arrive localized by the core. */
export interface Line {
  id: string;
  name: string;
  qty: number;
  sizeLabel?: string;
  modifiers: string[];
  notes?: string;
  stationId?: string;
  stationName?: string;
  bumped: boolean;
  comboName?: string;
}

/** Binding `Ticket`: one fired round. */
export interface Ticket {
  id: string;
  kitchenRef?: string;
  /** The short number people read, as the POS prints it (`36B-12`, `T-10`); from the core. */
  displayRef?: string;
  tableLabel?: string;
  roundNumber: number;
  /** `order` (counter) | `open_ticket` (waiter) | `online` (mock; not on the server yet, OF-6) */
  sourceType: string;
  /** firing | ready | voided */
  status: string;
  createdAt: string;
  /** When it was fired, on the branch's wall clock (`2026-12-28T19:05:00`, no zone); from the core. The time shown; `createdAt` is for ages. */
  firedAtWall?: string;
  /** "Ordered at 2:05 PM", in the kitchen's language, from the core; only where the branch has a main device. */
  orderedAt?: string;
  items: Line[];
  /** When the kitchen finished it; set on a ticket the board keeps a while after (Ready, Recall). */
  finishedAt?: string;
}

export interface DeviceState {
  route: Route;
  branchId?: string;
  branchName?: string;
  mode: DeviceMode;
  sectionIds: string[];
  userName?: string;
  userRole?: string;
  pending: number;
}

export interface KitchenLine extends Line {
  /** SPEC OF-5: struck through, never removed. The server doesn't send voids yet. */
  voided: boolean;
}

/** One section's part of a ticket (OF-1). */
export interface KitchenPart {
  /** `${ticketId}:${sectionId}` */
  id: string;
  orderId: string;
  /** Order number shown large. */
  kitchenRef: string;
  sectionId: string;
  sourceType: SourceType;
  tableLabel?: string;
  /** SPEC OF-2: not in the kitchen feed yet. */
  waiter?: string;
  roundNumber: number;
  /** ISO time the round was fired. */
  createdAt: string;
  /** The fire time on the branch's wall clock, for showing (see `Ticket`). */
  firedAtWall?: string;
  /** What an old card says of when it was ordered (see `Ticket`, `orderedLine`). */
  orderedAt?: string;
  /** ISO time the kitchen finished the whole ticket, when it has (sweep APPS-W2-1). */
  finishedAt?: string;
  /** SPEC OF-2: the order note; not in the kitchen feed yet. */
  note?: string;
  items: KitchenLine[];
  /** Every line bumped. */
  done: boolean;
}
