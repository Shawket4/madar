import { useCallback, useEffect, useRef, useState } from "react";
import {
  Modal,
  Platform,
  Pressable,
  Text,
  useWindowDimensions,
  View,
  type LayoutRectangle,
  type NativeSyntheticEvent,
  type TextLayoutEventData,
  type TextProps,
} from "react-native";

import { radius, space } from "@/theme/tokens";
import { useColors, useIsRtl } from "@/theme/use-theme";
import { flattenText, isCut } from "./overflow-logic";

export interface OverflowTextProps extends TextProps {
  /**
   * How the full text is revealed when it is cut. "longPress" (default) listens
   * to raw touches and never claims the responder, so a tap on any parent
   * (a Pressable tile, a ticket line that bumps) always keeps working. "press"
   * gives the Text an onPress, which makes it the responder and swallows the
   * parent's tap: opt in only where nothing pressable is above the text.
   */
  revealOn?: "press" | "longPress";
}

const LONG_PRESS_MS = 450;
const BUBBLE_MAX = 360;

/**
 * Drop-in for RN `Text`. The default reveal is a long press, not a tap, because
 * a Text with `onPress` becomes the touch responder and would stop a tap
 * reaching a Pressable parent (e.g. selecting a Choice tile). When `numberOfLines` cuts the text it shows the full
 * text in a bubble on press (long press with `revealOn="longPress"`), and on
 * web as a hover tooltip. Not cut: it is a plain Text, no handlers.
 */
export function OverflowText(props: OverflowTextProps) {
  if (props.numberOfLines) return <CutAware {...props} />;
  const { revealOn: _unused, ...plain } = props;
  return <Text {...plain} />;
}

function CutAware({ revealOn = "longPress", numberOfLines, onTextLayout, onPress, children, ...rest }: OverflowTextProps) {
  const full = flattenText(children);
  const [cut, setCut] = useState(false);
  const [anchor, setAnchor] = useState<LayoutRectangle | null>(null);
  const ref = useRef<Text>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const layout = useCallback(
    (e: NativeSyntheticEvent<TextLayoutEventData>) => {
      setCut(isCut(e.nativeEvent.lines, numberOfLines, full));
      onTextLayout?.(e);
    },
    [numberOfLines, full, onTextLayout],
  );

  // Web: the browser's own hover tooltip, only while the text is cut.
  useEffect(() => {
    if (Platform.OS !== "web") return;
    const el = ref.current as unknown as HTMLElement | null;
    if (!el || !("setAttribute" in el)) return;
    if (cut && full) el.setAttribute("title", full);
    else el.removeAttribute("title");
  }, [cut, full]);

  const open = useCallback(() => {
    ref.current?.measureInWindow((x, y, width, height) => setAnchor({ x, y, width, height }));
  }, []);
  const clear = useCallback(() => {
    if (timer.current) clearTimeout(timer.current);
    timer.current = null;
  }, []);
  useEffect(() => clear, [clear]);

  const armed = cut && !!full;
  const touch = armed && revealOn === "longPress"
    ? {
        onTouchStart: () => {
          clear();
          timer.current = setTimeout(open, LONG_PRESS_MS);
        },
        onTouchEnd: clear,
        onTouchMove: clear,
        onTouchCancel: clear,
      }
    : {};

  return (
    <>
      <Text
        ref={ref}
        {...rest}
        numberOfLines={numberOfLines}
        onTextLayout={layout}
        onPress={armed && revealOn === "press" ? (e) => { onPress?.(e); open(); } : onPress}
        {...touch}
      >
        {children}
      </Text>
      {anchor && full ? <Bubble text={full} anchor={anchor} onClose={() => setAnchor(null)} /> : null}
    </>
  );
}

/** The bubble: a transparent modal, tap anywhere to close; placed under the text, clamped to the window. */
function Bubble({ text, anchor, onClose }: { text: string; anchor: LayoutRectangle; onClose: () => void }) {
  const c = useColors();
  const rtl = useIsRtl();
  const win = useWindowDimensions();
  const width = Math.min(BUBBLE_MAX, win.width - space.lg * 2);
  const left = Math.max(space.lg, Math.min(anchor.x, win.width - width - space.lg));
  const below = anchor.y + anchor.height + space.xs;
  const flip = below > win.height * 0.7;
  return (
    <Modal visible transparent animationType="fade" onRequestClose={onClose} supportedOrientations={["portrait", "landscape"]}>
      <Pressable style={{ flex: 1 }} onPress={onClose} accessibilityRole="button">
        <View
          style={{
            position: "absolute",
            left,
            width,
            ...(flip ? { bottom: win.height - anchor.y + space.xs } : { top: below }),
            backgroundColor: c.primary,
            borderRadius: radius.md,
            paddingHorizontal: space.md,
            paddingVertical: space.sm,
            borderWidth: 1,
            borderColor: c.border,
          }}
        >
          <Text style={{ color: c.primaryForeground, fontSize: 15, lineHeight: 20, writingDirection: rtl ? "rtl" : "ltr" }} selectable>
            {text}
          </Text>
        </View>
      </Pressable>
    </Modal>
  );
}
