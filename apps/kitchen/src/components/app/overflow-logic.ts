// Pure helpers for OverflowText (no React Native import, so node --test can run them).

/** The plain string a Text shows, or null when its children are not just strings and numbers. */
export function flattenText(children: unknown): string | null {
  if (children === null || children === undefined || typeof children === "boolean") return "";
  if (typeof children === "string") return children;
  if (typeof children === "number") return String(children);
  if (Array.isArray(children)) {
    let out = "";
    for (const c of children) {
      const s = flattenText(c);
      if (s === null) return null;
      out += s;
    }
    return out;
  }
  return null;
}

const squash = (s: string) => s.replace(/\s+/g, "");

/**
 * Is the text cut? Two signals, and only a measured one counts:
 * 1. the platform laid out more lines than `numberOfLines` (iOS reports every line);
 * 2. the laid-out lines hold less text than the string (Android reports visible lines only).
 * With neither signal (or no lines yet) the answer is false.
 */
export function isCut(lines: readonly { text: string }[], numberOfLines: number | undefined, full: string | null): boolean {
  if (!numberOfLines || lines.length === 0) return false;
  if (lines.length > numberOfLines) return true;
  if (full === null) return false;
  return squash(lines.map((l) => l.text).join("")).length < squash(full).length;
}
