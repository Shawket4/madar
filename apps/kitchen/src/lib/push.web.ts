import type { Backend } from "@/data/backend";

/*
 * No Firebase push on the web builds (Metro picks this over push.ts for web).
 * The Linux desktop kitchen hears new work from the server's live stream and
 * the LAN, as the POS's desktop builds do; the server pushes only a screen
 * whose stream is down.
 */
export async function startPush(_backend: Backend, _locale: string, _onPush: () => void): Promise<void> {}

export function forgetPush(): void {}

export function registerBackgroundPush(): void {}
