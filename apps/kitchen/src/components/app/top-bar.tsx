import type { ReactNode } from "react";
import { useWindowDimensions, View } from "react-native";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { useTranslation } from "react-i18next";
import { ChefHat, Router, Settings, Wifi, WifiOff } from "lucide-react-native";

import { useKitchen } from "@/data/store";
import { useNet } from "@/lib/net";
import { radius, space } from "@/theme/tokens";
import { useColors } from "@/theme/use-theme";
import { Button } from "@/components/ui/button";
import { Txt } from "@/components/ui/text";

/**
 * The chrome: one ink bar, dark in both themes (the dashboard's sidebar role).
 * Station · branch · live dot · open count · this screen's name · settings.
 */
export function TopBar({ title, subtitle, count, actions }: { title: string; subtitle: string; count?: number; actions?: ReactNode }) {
  const { t } = useTranslation();
  const c = useColors();
  const insets = useSafeAreaInsets();
  const net = useNet();
  // A phone, or a folded one: the room goes to the section's name.
  const compact = useWindowDimensions().width < 600;
  const screenName = useKitchen((s) => s.device.userName);
  const setK = useKitchen((s) => s.set);

  const netLook = {
    online: { Icon: Wifi, color: c.success, label: t("net.online") },
    lan: { Icon: Router, color: c.info, label: t("net.lan") },
    offline: { Icon: WifiOff, color: c.warning, label: t("net.offline") },
  }[net];

  return (
    <View style={{ backgroundColor: c.chrome, paddingTop: insets.top, borderBottomWidth: 1, borderBottomColor: c.chromeBorder }}>
      <View style={{ height: 72, flexDirection: "row", alignItems: "center", gap: compact ? space.sm : space.md, paddingHorizontal: compact ? space.md : space.xl }}>
        {compact ? null : <View style={{ width: 44, height: 44, borderRadius: radius.md, backgroundColor: c.chromeRaised, alignItems: "center", justifyContent: "center" }}>
          <ChefHat size={24} color="#FFFFFF" />
        </View>}
        <View style={{ flexShrink: 1 }}>
          <View style={{ flexDirection: "row", alignItems: "center", gap: 10 }}>
            <Txt size={22} weight="bold" color={c.chromeForeground} numberOfLines={1} revealOn="press">{title}</Txt>
            {count !== undefined ? (
              <View style={{ backgroundColor: c.chromeRaised, borderRadius: radius.full, paddingHorizontal: 10, height: 26, justifyContent: "center" }}>
                <Txt size={15} mono weight="semibold" color={c.chromeForeground}>{count}</Txt>
              </View>
            ) : null}
          </View>
          <Txt size={13} color={c.chromeMuted} numberOfLines={1} revealOn="press">{subtitle}</Txt>
        </View>

        <View style={{ flex: 1 }} />

        <View accessible accessibilityLabel={netLook.label} style={{ flexDirection: "row", alignItems: "center", gap: 6, paddingHorizontal: compact ? 10 : 12, height: 36, borderRadius: radius.full, backgroundColor: c.chromeAccent }}>
          <netLook.Icon size={16} color={netLook.color} />
          {compact ? null : <Txt size={14} weight="medium" color={c.chromeForeground}>{netLook.label}</Txt>}
        </View>
        {actions}
        {screenName && !compact ? (
          <View style={{ height: 44, justifyContent: "center", paddingHorizontal: 12, borderRadius: radius.md, backgroundColor: c.chromeRaised }}>
            <Txt size={15} weight="medium" color={c.chromeForeground} numberOfLines={1} revealOn="press">{screenName}</Txt>
          </View>
        ) : null}
        <Button variant="chrome" size="icon" icon={Settings} label={t("settings.title")} onPress={() => setK("settingsOpen", true)} />
      </View>
    </View>
  );
}
