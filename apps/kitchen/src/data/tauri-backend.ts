import { invoke } from "@tauri-apps/api/core";
import { listen, type UnlistenFn } from "@tauri-apps/api/event";

import type { Backend, LanStatus } from "./backend";
import { KitchenFailure } from "./backend";
import type { Branch, DeviceState, Section, Ticket } from "./types";

/*
 * The Linux desktop kitchen's backend: madar-core through the Tauri commands in
 * apps/kitchen/src-tauri (each one line of delegation to the same
 * madar_kitchen_ffi::KitchenCore the phones reach through uniffi). Web only:
 * reached from backend.web.ts.
 *
 * The screens read a few things synchronously (`state()`, `lanStatus()`) and
 * write sections and reset synchronously; Tauri's IPC is async. So this keeps
 * the core's snapshot: the window starts with it (injected before the page's
 * first script) and every call re-reads it. The three synchronous writes
 * update it the way `KitchenCore::state()` answers after them, then the call
 * goes to the core and the real answer replaces it. Reset checks the core's
 * own refusal first (`reset_refusal`, same words), so a refused reset still
 * throws at once, as on the phones.
 *
 * No push and no native Bonjour here: the server's live stream and the LAN
 * deliver (as on the POS's desktop builds), and the core's own mDNS and UDP
 * beacon find the POS on a desktop.
 */

interface Snapshot {
  state: DeviceState;
  lan: LanStatus;
  resetRefusal?: string | null;
}

declare global {
  interface Window {
    __MADAR_KITCHEN_BOOT__?: { snapshot: Snapshot; prefs?: string | null };
  }
}

const EMPTY: Snapshot = {
  state: { route: "setup", mode: "sections", sectionIds: [], pending: 0 },
  lan: { running: false, peerCount: 0 },
};

/** A core refusal (`{ message, offline }` from the command) becomes a KitchenFailure. */
async function call<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  try {
    return await invoke<T>(cmd, args);
  } catch (e) {
    const f = e as { message?: string; offline?: boolean } | string;
    if (typeof f === "string") throw new KitchenFailure(f);
    throw new KitchenFailure(f?.message ?? String(e), f?.offline ?? false);
  }
}

/** `undefined`, not `null`, for an absent optional (the bindings' shape). */
function clean(s: DeviceState): DeviceState {
  const o = s as unknown as Record<string, unknown>;
  for (const k of Object.keys(o)) if (o[k] === null) delete o[k];
  return s;
}

export function tauriBackend(): Backend {
  let snap: Snapshot = window.__MADAR_KITCHEN_BOOT__?.snapshot ?? EMPTY;
  snap = { ...snap, state: clean(snap.state) };

  const reread = async () => {
    try {
      const s = await invoke<Snapshot>("kitchen_snapshot");
      snap = { ...s, state: clean(s.state) };
    } catch {
      // Keep the last one; the next call tries again.
    }
  };
  /** Run a call, then re-read the snapshot whatever it answered. */
  const then = async <T>(p: Promise<T>): Promise<T> => {
    try {
      return await p;
    } finally {
      await reread();
    }
  };
  /** A synchronous write: the snapshot moves now, the core is told, the real answer follows. */
  const write = (next: Partial<DeviceState>, cmd: string, args?: Record<string, unknown>) => {
    snap = { ...snap, state: { ...snap.state, ...next } };
    void then(call(cmd, args)).catch(() => {});
  };

  let unlisten: UnlistenFn[] = [];

  return {
    mock: false,
    state: () => snap.state,
    activate: (code, staysInShop) => then(call<Branch>("kitchen_activate", { code, staysInShop })),
    ensureSession: () => then(call<void>("kitchen_ensure_session")),
    // No push on the desktop: nothing to register.
    setPushToken: async () => {},
    stations: () => call<Section[]>("kitchen_stations"),
    setSections(mode, ids) {
      // KitchenCore::state(): a written binding turns "sections" into "board".
      const route = snap.state.route === "sections" ? "board" : snap.state.route;
      write({ mode, sectionIds: ids, route }, "kitchen_set_sections", { mode, sectionIds: ids });
    },
    clearSections() {
      // No binding: "board" goes back to "sections".
      const route = snap.state.route === "board" ? "sections" : snap.state.route;
      write({ mode: "sections", sectionIds: [], route }, "kitchen_clear_sections");
    },
    resetDevice() {
      if (snap.resetRefusal) throw new KitchenFailure(snap.resetRefusal);
      // A first launch: no branch, no person, nothing queued.
      snap = { ...snap, state: { route: "setup", mode: "sections", sectionIds: [], pending: 0 } };
      void then(call("kitchen_reset_device")).catch(() => {});
    },
    tickets: () => then(call<Ticket[]>("kitchen_tickets")),
    bump: (lineId) => then(call<void>("kitchen_bump", { lineId })),
    unbump: (lineId) => then(call<void>("kitchen_unbump", { lineId })),
    syncNow: () => then(call<void>("kitchen_sync_now")),
    async startRealtime(l) {
      unlisten.forEach((u) => u());
      unlisten = await Promise.all([
        listen("kitchen://change", () => l.onChange()),
        listen<boolean>("kitchen://connection", (e) => l.onConnection(e.payload)),
        listen("kitchen://ping", () => l.onPing()),
      ]);
      await call<void>("kitchen_start_realtime");
    },
    stopRealtime() {
      void call("kitchen_stop_realtime").catch(() => {});
    },
    setLocale(locale) {
      void call("kitchen_set_locale", { locale }).catch(() => {});
    },
    // The core keeps the key itself on a desktop, and a window is always there.
    hubEnsure: () => call<void>("kitchen_hub_ensure").catch(() => {}),
    hubInFront: async () => {},
    lanStart: () => then(call<void>("kitchen_lan_start")),
    lanStop() {
      snap = { ...snap, lan: { running: false, peerCount: 0 } };
      void then(call("kitchen_lan_stop")).catch(() => {});
    },
    lanStatus: () => snap.lan,
    // The core advertises and browses itself on a desktop (mDNS + beacon).
    lanAdvert: () => undefined,
    lanNotePeer: () => false,
  };
}
