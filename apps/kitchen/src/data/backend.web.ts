/*
 * The web build's `backend()` (Metro picks `backend.web.ts` over `backend.ts`
 * for web only, so the phones' bundles never see this file or the Tauri code).
 * Two web builds use it:
 *   - the Linux desktop kitchen, in a Tauri window: the real core, through
 *     `tauri-backend.ts` (apps/kitchen/src-tauri);
 *   - the plain browser (`npm run web`): the mock, as before.
 * The types are the native file's; only the runtime pieces are repeated here.
 */
import type { Backend } from "./backend";

export type { Backend, LanAdvert, LanBackend, LanStatus } from "./backend";

/** A refusal or failure, already worded for a person. */
export class KitchenFailure extends Error {
  constructor(message: string, readonly offline = false) {
    super(message);
  }
}

/** Inside the desktop app's Tauri window. */
const desktop = typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;

export const useMock = !desktop || process.env.EXPO_PUBLIC_MOCK === "1";

let instance: Backend | null = null;
/** The demo kitchen, while someone is trying the app without a shop. In memory only. */
let demo: Backend | null = null;

/** Enter or leave the demo. The real backend is kept as it was, never rebuilt. */
export function setDemo(on: boolean): void {
  demo = on ? require("./mock-backend").mockBackend({ demo: true }) : null;
}

export function backend(): Backend {
  if (demo) return demo;
  if (!instance) {
    instance = useMock ? require("./mock-backend").mockBackend() : require("./tauri-backend").tauriBackend();
  }
  return instance!;
}
