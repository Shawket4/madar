/*
 * This screen's part in the branch hub: the system's key storage, the screen
 * kept on, and in front or not. Sequencing only, as the POS's `HubDevice`: the
 * core decides what is needed, and nothing at all happens where the branch has
 * no hub.
 */

/** What the core asks of the app (`KitchenCore::hub_setup`). */
export interface HubSetup {
  asked: boolean;
  on: boolean;
  needsSecret: boolean;
  screenOn: boolean;
}

export interface HubCore {
  hubSetup(): HubSetup;
  hubNewSecret(): string;
  hubUnlock(secret: string): Promise<void>;
  hubInFront(front: boolean): Promise<void>;
}

/** The phone's half. */
export interface HubHost {
  /** The secret kept, or null when there is none. Rejects when the storage cannot be read, which is not the same. */
  read(): Promise<string | null>;
  write(secret: string): Promise<void>;
  screenOn(on: boolean): Promise<void>;
}

export class HubDevice {
  private screen = false;
  private serial: Promise<void> = Promise.resolve();

  private readonly core: HubCore;
  private readonly host: () => HubHost;

  constructor(core: HubCore, host: () => HubHost) {
    this.core = core;
    this.host = host;
  }

  /** Safe to call often: it acts on a difference only, and what failed is tried again on the next call. */
  ensure(): Promise<void> {
    return this.next(async () => {
      const s = this.core.hubSetup();
      if (s.asked && s.needsSecret) await this.unlock();
      if (s.screenOn !== this.screen) {
        await this.host().screenOn(s.screenOn);
        this.screen = s.screenOn;
      }
    });
  }

  /** Behind another app a screen is not there for the shop. */
  inFront(front: boolean): Promise<void> {
    return this.next(async () => {
      if (this.core.hubSetup().asked) await this.core.hubInFront(front);
    });
  }

  private next(f: () => Promise<void>): Promise<void> {
    // Nothing is logged: what failed may have been holding the secret.
    this.serial = this.serial.then(f).catch(() => {});
    return this.serial;
  }

  private async unlock(): Promise<void> {
    let secret = await this.host().read();
    if (secret === null) {
      // Only what the storage really gives back is used: a secret that did not
      // stick would make this a new device to the branch at every start.
      await this.host().write(this.core.hubNewSecret());
      secret = await this.host().read();
      if (secret === null) return;
    }
    await this.core.hubUnlock(secret);
  }
}
