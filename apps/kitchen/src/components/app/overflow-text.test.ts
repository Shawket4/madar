/// <reference types="node" />
// Overflow tooltips: the cut-detection rules, and the class check (no raw <Text with numberOfLines).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join, relative } from "node:path";

import { flattenText, isCut } from "./overflow-logic.ts";

const L = (...t: string[]) => t.map((text) => ({ text }));

test("flattenText joins strings and numbers, refuses elements", () => {
  assert.equal(flattenText("a"), "a");
  assert.equal(flattenText(["#", 12, null, false, "x"]), "#12x");
  assert.equal(flattenText([{ type: "b" }]), null);
});

test("isCut: more lines than numberOfLines is cut", () => {
  assert.equal(isCut(L("one", "two"), 1, "one two"), true);
});

test("isCut: fewer visible characters than the string is cut (Android reports visible lines only)", () => {
  assert.equal(isCut(L("Long drink na…"), 1, "Long drink name that is cut"), true);
});

test("isCut: whole text on its lines is not cut", () => {
  assert.equal(isCut(L("Latte "), 1, "Latte"), false);
  assert.equal(isCut(L("a b ", "c"), 2, "a b c"), false);
});

test("isCut: no signal means not cut", () => {
  assert.equal(isCut([], 1, "x"), false);
  assert.equal(isCut(L("x"), undefined, "xyz"), false);
  assert.equal(isCut(L("x"), 1, null), false);
});

// ---- class check: truncation lives in OverflowText only ------------------------------------

/** path (relative to src, forward slashes) + snippet of the tag -> reason. */
const ALLOW: { path: string; snippet: string; reason: string }[] = [];

function files(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
    e.isDirectory() ? files(join(dir, e.name)) : e.name.endsWith(".tsx") ? [join(dir, e.name)] : [],
  );
}

/** Every `<Text ...>` opening tag in a source, scanning to its closing `>` (braces and quotes aware). */
function rawTextTags(src: string): string[] {
  const out: string[] = [];
  const re = /<Text(?=[\s>/])/g;
  for (let m = re.exec(src); m; m = re.exec(src)) {
    let depth = 0;
    let q = "";
    let i = m.index + 5;
    for (; i < src.length; i++) {
      const ch = src[i];
      if (q) { if (ch === q) q = ""; continue; }
      if (depth === 0 && (ch === '"' || ch === "'")) { q = ch; continue; }
      if (ch === "{") depth++;
      else if (ch === "}") depth--;
      else if (ch === ">" && depth === 0 && src[i - 1] !== "=") break;
    }
    out.push(src.slice(m.index, i + 1));
  }
  return out;
}

test("no raw <Text numberOfLines/ellipsizeMode outside overflow-text.tsx", () => {
  const root = new URL("..", new URL("../", import.meta.url)).pathname; // .../src/
  const bad: string[] = [];
  for (const f of files(root)) {
    const rel = relative(root, f).split("\\").join("/");
    if (rel === "components/app/overflow-text.tsx") continue;
    for (const tag of rawTextTags(readFileSync(f, "utf8"))) {
      if (!/\b(numberOfLines|ellipsizeMode)\b/.test(tag)) continue;
      if (ALLOW.some((a) => a.path === rel && tag.includes(a.snippet))) continue;
      bad.push(`${rel}: ${tag.slice(0, 80)}`);
    }
  }
  assert.deepEqual(bad, [], "use <Txt> (an OverflowText) so cut text can be read in full");
});

test("rawTextTags sees a multi-line tag", () => {
  const tags = rawTextTags('<Text\n style={{ a: 1 }}\n numberOfLines={1}\n>x</Text>');
  assert.equal(tags.length, 1);
  assert.match(tags[0], /numberOfLines/);
});
