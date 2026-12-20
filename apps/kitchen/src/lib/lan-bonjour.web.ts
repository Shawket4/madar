import type { LanBackend } from "@/data/backend";

/*
 * No native Bonjour on the web builds (Metro picks this over lan-bonjour.ts for
 * web). On the Linux desktop the core's own mDNS advert and UDP beacon find the
 * POS; Bonjour was added for iOS, which blocks them.
 */
export class LanBonjour {
  constructor(_lan: LanBackend) {}
  async ensure(): Promise<void> {}
  stop(): void {}
}
