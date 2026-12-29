import { activateKeepAwakeAsync, deactivateKeepAwake } from "expo-keep-awake";
import * as SecureStore from "expo-secure-store";

import type { HubHost } from "./hub-device";

const KEY = "madar.hub.device-key";
const TAG = "madar.hub";
/** Readable after the first unlock since a restart, on this device only (as the POS keeps it). */
const HOW: SecureStore.SecureStoreOptions = {
  keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
};

/** Keychain and Keystore, and the screen kept on. */
export const hubHost: HubHost = {
  read: () => SecureStore.getItemAsync(KEY, HOW),
  write: (secret) => SecureStore.setItemAsync(KEY, secret, HOW),
  screenOn: (on) => (on ? activateKeepAwakeAsync(TAG) : deactivateKeepAwake(TAG)),
};
