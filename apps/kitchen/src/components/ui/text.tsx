import { Platform, type TextStyle } from "react-native";

import { font } from "@/theme/tokens";
import { useColors } from "@/theme/use-theme";
import { OverflowText, type OverflowTextProps } from "@/components/app/overflow-text";

type Weight = "regular" | "medium" | "semibold" | "bold";

export interface TxtProps extends OverflowTextProps {
  size?: number;
  weight?: Weight;
  /** Plex Mono, tabular — order numbers, ages, counts. */
  mono?: boolean;
  color?: string;
  muted?: boolean;
  strike?: boolean;
  align?: TextStyle["textAlign"];
}

/**
 * The leading edge. React Native mirrors an explicit "left" with the layout's
 * direction but leaves an unset one on the left in Arabic; the web is the
 * other way round.
 */
const START: TextStyle["textAlign"] = Platform.OS === "web" ? undefined : "left";

/** The one text primitive (an OverflowText: text cut by numberOfLines reveals itself on press). Line height is 1.3× for Arabic's taller marks. */
export function Txt({ size = 15, weight = "regular", mono, color, muted, strike, align, style, ...rest }: TxtProps) {
  const c = useColors();
  return (
    <OverflowText
      {...rest}
      style={[
        {
          fontFamily: mono ? (weight === "bold" || weight === "semibold" ? font.monoBold : font.mono) : font[weight],
          fontSize: size,
          lineHeight: Math.round(size * 1.3),
          color: color ?? (muted ? c.mutedForeground : c.foreground),
          textAlign: align ?? START,
          fontVariant: mono ? ["tabular-nums"] : undefined,
          textDecorationLine: strike ? "line-through" : undefined,
        },
        style,
      ]}
    />
  );
}
