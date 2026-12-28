import { useEffect, useState } from "react";

/** A clock that ticks every `ms`. Ages re-tint and count on it. */
export function useNow(ms = 1000): number {
  const [now, setNow] = useState(Date.now);
  useEffect(() => {
    const id = setInterval(() => setNow(Date.now()), ms);
    return () => clearInterval(id);
  }, [ms]);
  return now;
}

/**
 * Fire time on the branch's wall clock (the core's `firedAtWall`), never the device's zone; Latin digits in both
 * languages (APP-7); 12/24h follows the device (APP-8). Laid out in UTC because the wall time carries no zone.
 */
export function formatClock(wall: string | undefined): string {
  if (!wall) return "";
  return new Date(`${wall}Z`).toLocaleTimeString(undefined, { timeZone: "UTC", hour: "numeric", minute: "2-digit", numberingSystem: "latn" });
}
