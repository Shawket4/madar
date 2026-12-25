import type { TextStyle } from "react-native";

import { Txt } from "@/components/ui/text";

/** Up to this many characters a ref keeps its full size. */
const FULL_SIZE_CHARS = 9;

/**
 * An order's number, on one line. A long ref is drawn smaller by its length,
 * never below half. iOS's own `adjustsFontSizeToFit` ignored its minimum and
 * could draw a short number too small to read.
 */
export function OrderRef({ value, size, color, style }: { value: string; size: number; color?: string; style?: TextStyle }) {
  const text = `#${value}`;
  const scale = Math.max(0.5, Math.min(1, FULL_SIZE_CHARS / text.length));
  return (
    <Txt size={Math.round(size * scale)} mono weight="bold" color={color} style={style} numberOfLines={1} revealOn="press">
      {text}
    </Txt>
  );
}
