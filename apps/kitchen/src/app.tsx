import { useEffect, type ReactNode } from "react";
import { ActivityIndicator, AppState, View } from "react-native";
import { StatusBar } from "expo-status-bar";
import { SafeAreaProvider, useSafeAreaInsets } from "react-native-safe-area-context";
import { useFonts } from "expo-font";
import {
  IBMPlexSansArabic_400Regular,
  IBMPlexSansArabic_500Medium,
  IBMPlexSansArabic_600SemiBold,
  IBMPlexSansArabic_700Bold,
} from "@expo-google-fonts/ibm-plex-sans-arabic";
import { IBMPlexMono_500Medium, IBMPlexMono_600SemiBold } from "@expo-google-fonts/ibm-plex-mono";

import i18n from "@/i18n";
import { useKitchen } from "@/data/store";
import { useColors } from "@/theme/use-theme";
import { BoardScreen } from "@/features/board/board-screen";
import { ExpoScreen } from "@/features/expo/expo-screen";
import { SetupScreen } from "@/features/setup/setup-screen";
import { SectionsScreen } from "@/features/setup/sections-screen";
import { SettingsSheet } from "@/features/settings/settings-sheet";

/**
 * Madar Kitchen. A device, not a shell: a manager binds it to a branch once,
 * cooks sign in with their PIN, and it shows one board — a section's parts or
 * the expo — and nothing else. The route comes from the core.
 */
export default function App() {
  const [fontsLoaded] = useFonts({
    IBMPlexSansArabic_400Regular,
    IBMPlexSansArabic_500Medium,
    IBMPlexSansArabic_600SemiBold,
    IBMPlexSansArabic_700Bold,
    IBMPlexMono_500Medium,
    IBMPlexMono_600SemiBold,
  });
  const c = useColors();
  const lang = useKitchen((s) => s.lang);
  const device = useKitchen((s) => s.device);
  const boot = useKitchen((s) => s.boot);
  const refresh = useKitchen((s) => s.refresh);
  const pause = useKitchen((s) => s.pause);

  useEffect(() => { void i18n.changeLanguage(lang); }, [lang]);
  useEffect(() => { void boot(); }, [boot]);

  // The board re-reads local rows on every realtime event; this poll is the
  // fallback (and keeps the outbox count fresh), and keeps the section list
  // current. Local reads, no network.
  useEffect(() => {
    if (device.route !== "board" && device.route !== "sections") return;
    const id = setInterval(() => void refresh(), 3000);
    // In the background the live stream is closed, so the server sees this
    // screen gone and pushes new work instead (iOS keeps a suspended app's
    // socket open, which would otherwise look like a screen still watching).
    // Back in front: reopen the stream and catch up.
    const sub = AppState.addEventListener("change", (st) => {
      if (st === "active") void boot();
      else if (st === "background") pause();
    });
    return () => { clearInterval(id); sub.remove(); };
  }, [device.route, refresh, boot, pause]);

  if (!fontsLoaded) {
    return (
      <View style={{ flex: 1, alignItems: "center", justifyContent: "center", backgroundColor: c.background }}>
        <ActivityIndicator color={c.foreground} />
      </View>
    );
  }

  return (
    <SafeAreaProvider>
      <StatusBar style="light" />
      {/* Arabic mirrors here, live, without the app restart I18nManager.forceRTL needs. */}
      <Sides key={lang} rtl={lang === "ar"}>
        {device.route === "setup" ? <SetupScreen />
          : device.route === "sections" ? <SectionsScreen />
          : device.mode === "expo" ? <ExpoScreen /> : <BoardScreen />}
        {device.route === "board" ? <SettingsSheet /> : null}
      </Sides>
    </SafeAreaProvider>
  );
}

/**
 * Everything stands clear of what the system puts down a side: a folded iPhone
 * Duo's camera and clock, a phone's sensors when it lies on its side. That strip
 * is the chrome's ink in both themes, so the light clock on it always reads.
 */
function Sides({ rtl, children }: { rtl: boolean; children: ReactNode }) {
  const c = useColors();
  const { left, right } = useSafeAreaInsets();
  return <View style={{ flex: 1, direction: rtl ? "rtl" : "ltr", backgroundColor: c.chrome, paddingLeft: left, paddingRight: right }}>{children}</View>;
}
