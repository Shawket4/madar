/// <reference types="node" />
import { test } from "node:test";
import assert from "node:assert/strict";

import { HubDevice, type HubHost, type HubSetup } from "./hub-device.ts";

const OFF: HubSetup = { asked: false, on: false, needsSecret: false, screenOn: false };

function screen(setup: HubSetup, kept: string | null = null, sticks = true) {
  const did: string[] = [];
  const w = { setup, kept, broken: false };
  const core = {
    hubSetup: () => w.setup,
    hubNewSecret: () => "new",
    hubUnlock: async (s: string) => {
      did.push(`unlock ${s}`);
      w.setup = { ...w.setup, needsSecret: false };
    },
    hubInFront: async (f: boolean) => void did.push(`front ${f}`),
  };
  const host: HubHost = {
    read: async () => {
      did.push("read");
      if (w.broken) throw new Error("locked");
      return w.kept;
    },
    write: async (s) => {
      did.push("write");
      if (sticks) w.kept = s;
    },
    screenOn: async (on) => void did.push(`screen ${on}`),
  };
  return { w, did, device: new HubDevice(core, () => host) };
}

test("with no hub nothing is read, kept or switched", async () => {
  const { did, device } = screen(OFF);
  await device.ensure();
  await device.inFront(false);
  await device.inFront(true);
  assert.deepEqual(did, []);
});

test("a first key is written, read back, and only then used; the next start uses the same", async () => {
  const asked = { ...OFF, asked: true, needsSecret: true };
  const first = screen(asked);
  await first.device.ensure();
  await first.device.ensure();
  assert.deepEqual(first.did, ["read", "write", "read", "unlock new"]);
  const again = screen(asked, "kept");
  await again.device.ensure();
  assert.deepEqual(again.did, ["read", "unlock kept"]);
});

test("a storage that keeps nothing, or cannot be read, never makes a key", async () => {
  const asked = { ...OFF, asked: true, needsSecret: true };
  const loses = screen(asked, null, false);
  await loses.device.ensure();
  assert.ok(!loses.did.some((d) => d.startsWith("unlock")));
  const locked = screen(asked, "kept");
  locked.w.broken = true;
  await locked.device.ensure();
  assert.deepEqual(locked.did, ["read"], "nothing is written over it");
  locked.w.broken = false;
  await locked.device.ensure();
  assert.equal(locked.did.at(-1), "unlock kept");
});

test("the screen stays on while the shop counts on it, and is told of the front", async () => {
  const { w, did, device } = screen({ ...OFF, asked: true, on: true, screenOn: true });
  await device.ensure();
  await device.ensure();
  await device.inFront(false);
  w.setup = { ...w.setup, screenOn: false };
  await device.ensure();
  assert.deepEqual(did, ["screen true", "front false", "screen false"]);
});
