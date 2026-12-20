/*
 * KB-5, the new-order chime, on the web builds (Metro picks this over chime.ts
 * for web): the browser's own audio. In the Linux desktop app WebKitGTK plays
 * it through the GStreamer the AppImage carries.
 */
import { Asset } from "expo-asset";

let player: HTMLAudioElement | null = null;

export function playChime(): void {
  try {
    player ??= new Audio(Asset.fromModule(require("../../assets/chime.wav")).uri);
    player.currentTime = 0;
    void player.play().catch(() => {});
  } catch {
    // No audio on this device: the board still shows the order.
  }
}
