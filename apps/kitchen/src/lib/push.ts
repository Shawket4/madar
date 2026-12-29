import { PermissionsAndroid, Platform } from "react-native";
import {
  AuthorizationStatus,
  getMessaging,
  getToken,
  onMessage,
  onTokenRefresh,
  requestPermission,
  setBackgroundMessageHandler,
} from "@react-native-firebase/messaging";

import type { Backend } from "@/data/backend";

/*
 * Firebase Cloud Messaging, the third way new work reaches a kitchen screen
 * (after the branch LAN and the live stream). The server pushes only a screen
 * whose stream is down (`push::kitchen` in MadarRust), so a push means "you
 * may have missed something": the board just re-reads. Policy and words live
 * on the server; this is registration and a nudge, nothing more.
 */

/** The system's own question, asked once a launch. */
let allowed: Promise<boolean> | null = null;
let listening = false;
/** What the server has of this set-up: the token and the language it is worded in. */
let sent: string | null = null;
/** The screen's language now: a refreshed token is sent with it too. */
let words = "ar";
/** One send at a time, so the last language chosen is the one that stays. */
let sending: Promise<void> = Promise.resolve();

async function ask(): Promise<boolean> {
  if (Platform.OS === "android" && Number(Platform.Version) >= 33) {
    await PermissionsAndroid.request(PermissionsAndroid.PERMISSIONS.POST_NOTIFICATIONS);
  }
  return (await requestPermission(getMessaging())) !== AuthorizationStatus.DENIED;
}

/**
 * Register the token, and re-read on a push. Called at every start of the
 * board and when its language changes: only what the server does not have yet
 * is sent, and one that failed goes with the next call.
 */
export async function startPush(backend: Backend, locale: string, onPush: () => void): Promise<void> {
  words = locale;
  try {
    const m = getMessaging();
    allowed ??= ask();
    if (!(await allowed)) return;
    const send = (token: string) =>
      (sending = sending.then(async () => {
        const now = `${words} ${token}`;
        if (now === sent) return;
        await backend.setPushToken(token, words, Platform.OS).then(() => { sent = now; }, () => {});
      }));
    if (!listening) {
      listening = true;
      onTokenRefresh(m, (token) => void send(token));
      onMessage(m, () => onPush());
    }
    await send(await getToken(m));
  } catch {
    // No Google services (a simulator without them) or offline: retried on the next start.
    allowed = null;
  }
}

/** The screen was set up again: to the server it is another device, with no token yet. */
export function forgetPush(): void {
  sent = null;
}

/**
 * Required at startup by Firebase. The OS draws the notification itself; the
 * board catches up from the stream or the next read when the app opens.
 */
export function registerBackgroundPush(): void {
  try {
    setBackgroundMessageHandler(getMessaging(), async () => {});
  } catch {
    // Firebase not configured in this build: the LAN and the stream still deliver.
  }
}
