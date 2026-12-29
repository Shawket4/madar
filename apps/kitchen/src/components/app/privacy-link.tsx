import { Linking, Pressable } from "react-native";
import { useTranslation } from "react-i18next";

import { Txt } from "@/components/ui/text";

/** An edition has its own page, or none, and then no link (tool/edition/stage_kitchen.py). */
const PRIVACY: string = "https://legal.madar-pos.cloud/privacy-policy.html";

/** The privacy policy, one tap away: both stores ask for it inside the app. */
export function PrivacyLink() {
  const { t } = useTranslation();
  if (!PRIVACY) return null;
  return (
    <Pressable
      accessibilityRole="link"
      onPress={() => void Linking.openURL(PRIVACY).catch(() => {})}
      style={({ pressed }) => ({ minHeight: 48, paddingHorizontal: 12, justifyContent: "center", alignSelf: "center", opacity: pressed ? 0.6 : 1 })}
    >
      <Txt size={14} muted style={{ textDecorationLine: "underline" }}>{t("privacy")}</Txt>
    </Pressable>
  );
}
