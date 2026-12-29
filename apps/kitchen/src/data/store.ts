import { create } from "zustand";

import type { ColorScheme } from "@/theme/tokens";
import { backend, KitchenFailure, setDemo, type LanStatus } from "./backend";
import type { LanBonjour } from "@/lib/lan-bonjour";
import type { DeviceMode, DeviceState, KitchenLine, KitchenPart, Section, Ticket } from "./types";
import { anyLate, chimeStep, LATE_REPEAT_MS, ownParts, toParts } from "@/features/board/logic";

/*
 * The device's state. The truth lives behind `backend()` — madar-core on a
 * device, the mock on web — and this store holds the last read of it plus the
 * screen state. Every write goes to the backend (outbox first in the core) and
 * the board re-reads; a refused write is said out loud, never swallowed.
 */

export type Lang = "ar" | "en";

interface KitchenState {
  device: DeviceState;
  sections: Section[];
  tickets: Ticket[];
  parts: KitchenPart[];
  /** When this device finished a part, so it lingers green for a moment. */
  finishedAt: Record<string, number>;
  /** Expo hand-offs (EX-4). Device-local: the server has no hand-off yet. An
   * order with something to make again is back (`reparts`). */
  handedOff: Record<string, true>;
  connected: boolean;
  /** The LAN relay (LN-1..5): running, and how many peers it can reach. */
  lan: LanStatus;
  /** The last refused or failed action, shown in a banner until dismissed. */
  error: string | null;
  /** Trying the app without a shop: sample orders, nothing leaves the device. */
  demo: boolean;
  theme: ColorScheme;
  lang: Lang;
  chime: boolean;
  settingsOpen: boolean;
  recallOpen: boolean;

  boot(): Promise<void>;
  refresh(): Promise<void>;
  /** Backgrounded: close the live stream so the server falls back to push. */
  pause(): void;
  /** The one-time setup: the activation code from the dashboard's branch plan. */
  activate(code: string, staysInShop: boolean): Promise<void>;
  chooseSections(mode: DeviceMode, ids: string[]): void;
  changeSections(): void;
  resetDevice(): void;
  /** "Try it without a shop", from the setup screen; and back to it. */
  startDemo(): void;
  leaveDemo(): void;
  toggleLine(part: KitchenPart, line: KitchenLine): Promise<void>;
  bumpPart(part: KitchenPart): Promise<void>;
  recall(part: KitchenPart): Promise<void>;
  handOff(orderId: string): void;
  set<K extends "theme" | "lang" | "chime" | "settingsOpen" | "recallOpen" | "error">(k: K, v: KitchenState[K]): void;
}

const say = (e: unknown) => (e instanceof KitchenFailure || e instanceof Error ? e.message : String(e));

/** Native Bonjour for the relay; none on web or in the mock. */
let bonjour: LanBonjour | null = null;
let lastLanTry = 0;
const LAN_RETRY_MS = 30_000;
/** The screen's session is re-minted from its device credential, never typed. */
let lastSessionCheck = 0;
const SESSION_CHECK_MS = 60_000;

export const useKitchen = create<KitchenState>((set, get) => {
  /** Start the LAN relay and its Bonjour discovery; retried by refresh until it runs. */
  const startLan = async () => {
    lastLanTry = Date.now();
    try {
      await backend().lanStart();
      if (!backend().mock) {
        bonjour ??= new (require("@/lib/lan-bonjour").LanBonjour)(backend());
        await bonjour!.ensure();
      }
    } catch {
      // No LAN key yet (never signed in online here) or no network: the next refresh retries.
    }
    set({ lan: backend().lanStatus() });
  };

  const stopLan = () => {
    bonjour?.stop();
    backend().lanStop();
    set({ lan: { running: false, peerCount: 0 } });
  };

  const readState = () => set({ device: backend().state() });

  const defaultSection = () => get().sections.find((s) => s.isDefault)?.id ?? get().sections[0]?.id;

  // KB-5 (sweep APPS-W2-3, from madar #21): the parts already announced; null
  // until the board's first read, so opening the app on a full board does not
  // ring for every order on it. Rung on the board's own read, whichever path
  // (LAN, stream, push, poll) brought the order.
  let seen: ReadonlySet<string> | null = null;
  let lateTimer: ReturnType<typeof setInterval> | null = null;
  const ring = () => {
    if (backend().mock && !get().demo) return;
    require("@/lib/chime").playChime();
  };

  /** This screen's own parts: its sections, or every part on the expo (review S11). */
  const mine = (parts: KitchenPart[]) => ownParts(parts, get().device.sectionIds, get().device.mode);

  /**
   * Re-split tickets (after sections load, or an optimistic change), or take a
   * fresh read of the board (`fromRead`): only a read can ring (review N1).
   */
  const reparts = (tickets: Ticket[], fromRead = false) => {
    // A line on a section no longer listed goes to the default one (APPS-U3).
    const sections = get().sections.length ? get().sections : undefined;
    const parts = toParts(tickets, defaultSection(), sections);
    if (get().device.route === "board") {
      const step = chimeStep(seen, mine(parts), { chime: get().chime, fromRead });
      seen = step.seen;
      if (step.ring) ring();
    }
    set({ tickets, parts });
    if (!fromRead) return;
    // Recalled, or a dish added, after it was handed off: the pass has it
    // again. One that left the board is forgotten.
    const orders = new Map<string, boolean>();
    for (const p of parts) orders.set(p.orderId, (orders.get(p.orderId) ?? true) && p.done);
    const kept = Object.keys(get().handedOff).filter((id) => orders.get(id));
    if (kept.length < Object.keys(get().handedOff).length) {
      set({ handedOff: Object.fromEntries(kept.map((id) => [id, true as const])) });
    }
  };

  const loadSections = async () => {
    try {
      set({ sections: await backend().stations() });
      reparts(get().tickets);
    } catch (e) {
      set({ error: say(e) });
    }
  };

  /** The board's own look at the sections: one switched off, added or renamed in the dashboard. */
  const refreshSections = async () => {
    const sections = await backend().stations().catch(() => []);
    // None is a read that failed or a shop with no sections: what is held stays.
    if (!sections.length || JSON.stringify(sections) === JSON.stringify(get().sections)) return;
    set({ sections });
    reparts(get().tickets);
  };

  /** The last of the three ways new work arrives (LAN, stream, push), in the screen's language. */
  const startPush = () => {
    if (!backend().mock) require("@/lib/push").startPush(backend(), get().lang, () => void get().refresh());
  };

  const startLive = async () => {
    await loadSections();
    try {
      await backend().startRealtime({
        onChange: () => void get().refresh(),
        onConnection: (connected) => set({ connected }),
        onPing: () => {}, // KB-5 rings on the board's own read (`reparts`), whichever path brought the order
      });
    } catch {
      // Offline at boot: the poll still reads local rows, and the core reconnects.
    }
    void backend().syncNow().catch(() => {});
    void startLan();
    // KB-5: and again every 30 s while any order is late (red), chime on.
    lateTimer ??= setInterval(() => {
      if (get().chime && get().device.route === "board" && anyLate(mine(get().parts).filter((p) => !p.done), Date.now())) ring();
    }, LATE_REPEAT_MS);
    startPush();
    await get().refresh();
  };

  /** Optimistic line change, then the core; a refusal re-reads and says why. */
  const writeLines = async (lineIds: string[], bumped: boolean, partId?: string) => {
    const ids = new Set(lineIds);
    reparts(get().tickets.map((t) => ({ ...t, items: t.items.map((l) => (ids.has(l.id) ? { ...l, bumped } : l)) })));
    if (partId && bumped && get().parts.find((p) => p.id === partId)?.done) {
      set((s) => ({ finishedAt: { ...s.finishedAt, [partId]: Date.now() } }));
    }
    try {
      for (const id of lineIds) await (bumped ? backend().bump(id) : backend().unbump(id));
    } catch (e) {
      set({ error: say(e) });
    }
    await get().refresh();
  };

  return {
    device: { route: "setup", mode: "sections", sectionIds: [], pending: 0 },
    sections: [],
    tickets: [],
    parts: [],
    finishedAt: {},
    handedOff: {},
    connected: true,
    lan: { running: false, peerCount: 0 },
    error: null,
    demo: false,
    theme: "dark",
    lang: "ar",
    chime: true,
    settingsOpen: false,
    recallOpen: false,

    async boot() {
      // This screen's own settings, kept across restarts (from madar #21).
      if (!backend().mock) set(require("@/lib/prefs-file").loadPrefs());
      backend().setLocale(get().lang);
      readState();
      void backend().hubInFront(true).then(() => backend().hubEnsure());
      const { route } = get().device;
      if (route === "board") await startLive();
      else if (route === "sections") {
        // Sections live in the branch settings the core syncs: pull once now,
        // and listen, so ones added in the dashboard meanwhile arrive too.
        await loadSections();
        void backend().syncNow().then(loadSections, () => {});
        void backend().startRealtime({ onChange: () => void loadSections(), onConnection: (connected) => set({ connected }), onPing: () => {} }).catch(() => {});
      }
    },

    async refresh() {
      readState();
      // A retired screen is wiped by the core on its next sign-in (DV-7).
      if (get().device.route === "setup") return get().lan.running ? stopLan() : undefined;
      if (get().device.route === "sections") return loadSections();
      if (get().device.route !== "board") return;
      if (Date.now() - lastSessionCheck > SESSION_CHECK_MS) {
        lastSessionCheck = Date.now();
        // Offline this fails quietly: the board reads local rows meanwhile.
        void backend().ensureSession().catch(() => {});
        void backend().hubEnsure();
      }
      const lan = backend().lanStatus();
      set({ lan });
      if (!lan.running && Date.now() - lastLanTry > LAN_RETRY_MS) void startLan();
      else if (lan.running) void bonjour?.ensure();
      // Never waited for: with no sections the core looks for them for seconds.
      void refreshSections();
      try {
        reparts(await backend().tickets(), true);
      } catch (e) {
        set({ error: say(e) });
      }
    },

    pause() {
      backend().stopRealtime();
      void backend().hubInFront(false);
      // iOS withdraws a suspended app's Bonjour advert; drop ours so the next
      // boot publishes it again instead of believing it is still out there.
      bonjour?.stop();
      set({ connected: false });
    },

    async activate(code, staysInShop) {
      await backend().activate(code, staysInShop);
      if (!backend().mock) require("@/lib/push").forgetPush();
      set({ error: null });
      await get().boot();
    },

    chooseSections(mode, ids) {
      const def = defaultSection();
      // The core keeps one station; for expo that is the default section.
      backend().setSections(mode, mode === "expo" ? (def ? [def] : []) : ids);
      void get().boot();
    },

    changeSections() {
      stopLan();
      backend().stopRealtime();
      backend().clearSections();
      set({ settingsOpen: false });
      void get().boot();
    },

    resetDevice() {
      try {
        stopLan();
        backend().resetDevice();
        set({ settingsOpen: false, tickets: [], parts: [], sections: [] });
        readState();
      } catch (e) {
        set({ error: say(e), settingsOpen: false });
      }
    },

    startDemo() {
      setDemo(true);
      seen = null;
      set({ demo: true, error: null });
      void get().boot();
    },

    leaveDemo() {
      stopLan();
      backend().stopRealtime();
      setDemo(false);
      seen = null;
      set({ demo: false, settingsOpen: false, recallOpen: false, error: null, connected: true, tickets: [], parts: [], sections: [], finishedAt: {}, handedOff: {} });
      void get().boot();
    },

    toggleLine: (part, line) => writeLines([line.id], !line.bumped, part.id),

    bumpPart: (part) =>
      writeLines(part.items.filter((l) => !l.bumped && !l.voided).map((l) => l.id), true, part.id),

    recall: (part) => writeLines(part.items.filter((l) => l.bumped).map((l) => l.id), false),

    handOff: (orderId) => set((s) => ({ handedOff: { ...s.handedOff, [orderId]: true } })),

    set: (k, v) => {
      set({ [k]: v } as Partial<KitchenState>);
      if ((k === "theme" || k === "lang" || k === "chime") && !backend().mock) {
        const { theme, lang, chime } = get();
        require("@/lib/prefs-file").savePrefs({ theme, lang, chime });
      }
      if (k === "lang") {
        backend().setLocale(v as string);
        if (get().device.route === "board") startPush();
        if (get().device.route === "board" || get().device.route === "sections") {
          void loadSections();
          void get().refresh();
        }
      }
    },
  };
});
