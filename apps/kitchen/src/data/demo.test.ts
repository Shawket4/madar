/// <reference types="node" />
// "Try it without a shop": the demo runs on its own sample backend, starts
// without a code, and leaving it hands the real one back untouched.
import { test } from "node:test";
import assert from "node:assert/strict";
import * as nodeModule from "node:module";

const src = new URL("../", import.meta.url);

(nodeModule as any).registerHooks({
  resolve(spec: string, ctx: any, next: any) {
    if (spec === "./backend") return { url: "test:backend", shortCircuit: true, format: "module" };
    if (spec.startsWith("@/")) return next(new URL(`${spec.slice(2)}.ts`, src).href, ctx);
    return next(spec, ctx);
  },
  load(url: string, ctx: any, next: any) {
    if (url !== "test:backend") return next(url, ctx);
    return {
      format: "module",
      shortCircuit: true,
      source: `export class KitchenFailure extends Error {}
        let demo = null;
        export const setDemo = (on) => { demo = on ? globalThis.testDemo() : null; };
        export const backend = () => demo ?? globalThis.testReal;`,
    };
  },
});

// The board's 30 s chime timer must not keep the test alive.
const every = globalThis.setInterval;
(globalThis as any).setInterval = (...a: any[]) => {
  const t = (every as any)(...a);
  t.unref();
  return t;
};

let calls = 0;
/** What the real one was asked about the shop's main device (the branch hub). */
let hub = 0;
(globalThis as any).testReal = {
  mock: true,
  state: () => ({ route: "setup", mode: "sections", sectionIds: [], pending: 0 }),
  setLocale: () => {},
  activate: async () => { calls++; },
  bump: async () => { calls++; },
  hubInFront: async () => { hub++; },
  hubEnsure: async () => { hub++; },
};

const { mockBackend } = await import("./mock-backend.ts");
(globalThis as any).testDemo = () => mockBackend({ demo: true });
const { useKitchen } = await import("./store.ts");

const settle = () => new Promise((r) => setTimeout(r, 20));

test("the demo opens without a code, works, and leaves nothing behind", async () => {
  const k = useKitchen.getState;
  k().set("lang", "en");
  await k().boot();
  assert.equal(k().device.route, "setup");

  await settle();
  const before = hub;
  k().startDemo();
  await settle();
  assert.equal(k().device.route, "sections", "straight to the choice, no code asked");
  assert.equal(k().device.branchName, "Demo kitchen");

  k().chooseSections("sections", ["s-grill"]);
  await settle();
  assert.equal(k().device.route, "board");
  const part = k().parts.find((p) => p.sectionId === "s-grill" && !p.done)!;
  await k().bumpPart(part);
  assert.equal(k().parts.find((p) => p.id === part.id)?.done, true);

  k().set("lang", "ar");
  await settle();
  assert.equal(k().device.branchName, "مطبخ تجريبي", "the kitchen's name follows the language");

  k().pause();
  await k().boot();
  await settle();
  assert.equal(hub, before, "the real hub heard nothing, in the background neither");

  k().leaveDemo();
  await settle();
  assert.equal(k().demo, false);
  assert.equal(k().device.route, "setup");
  assert.deepEqual(k().tickets, []);
  assert.equal(calls, 0, "the real backend heard nothing");
});
