import { parsePrefs, type Prefs } from "@/data/prefs";

/*
 * The screen's settings on the web builds (Metro picks this over
 * prefs-file.ts for web). On the Linux desktop they live in the app's data
 * folder beside the core's (src-tauri `kitchen_save_prefs`); the window starts
 * with the file's text. The plain browser (the mock) keeps none, as before.
 */
export function loadPrefs(): Partial<Prefs> {
  return parsePrefs(typeof window === "undefined" ? null : window.__MADAR_KITCHEN_BOOT__?.prefs);
}

export function savePrefs(p: Prefs): void {
  if (typeof window === "undefined" || !("__TAURI_INTERNALS__" in window)) return;
  void import("@tauri-apps/api/core")
    .then(({ invoke }) => invoke("kitchen_save_prefs", { json: JSON.stringify(p) }))
    .catch(() => {
      // Not saved: the next launch starts from the defaults.
    });
}
