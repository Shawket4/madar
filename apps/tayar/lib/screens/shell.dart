import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/screens/settings.dart';
import 'package:tayar/widgets/widgets.dart';

/// The two tabs in Madar's ink frame.
class TayarShell extends ConsumerWidget {
  const TayarShell(this.tabs, {super.key});

  final StatefulNavigationShell tabs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(pictureProvider);
    final toDo = p.stops.where((s) => s.state == StopState.toDo).length;
    void settings() => unawaited(showSettings(context));
    final media = MediaQuery.of(context);
    return ClockInk(
      onInk: true,
      foot: context.madarColors.chrome,
      child: Material(
        color: context.madarColors.chrome,
        // The bars have one height, and the name in them a set width: their
        // words stay as they are. On its side the phone's notch stands on ink.
        child: SafeArea(
          top: false,
          bottom: false,
          child: MediaQuery(
            data: media.copyWith(
              textScaler: media.textScaler.clamp(maxScaleFactor: 1),
            ),
            child: MadarShellScaffold(
              tabs: [
                MadarTab(
                  label: ref.tr('tayar.orders.title'),
                  glyph: MadarGlyph.bike,
                  badge: toDo,
                ),
                MadarTab(
                  label: ref.tr('tayar.cash.title'),
                  glyph: MadarGlyph.wallet,
                ),
              ],
              selectedIndex: tabs.currentIndex,
              onSelect: (i) =>
                  tabs.goBranch(i, initialLocation: i == tabs.currentIndex),
              person: MadarPerson(
                name: p.rider,
                initial: p.rider.characters.take(1).string,
                online: p.online,
              ),
              onPersonTap: settings,
              topBar: MadarTopBar(
                title: p.shop,
                actions: [
                  if (p.demo) MadarTag(label: ref.tr('tayar.demo.tag')),
                ],
              ),
              body: MediaQuery(
                data: media.removePadding(removeLeft: true, removeRight: true),
                child: StillPage(child: tabs),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
