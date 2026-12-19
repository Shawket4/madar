import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tayar/screens/settings.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/words.dart';

/// The three tabs in the Madar shell: a tab bar on a phone, a rail on a
/// tablet.
class RiderShell extends ConsumerWidget {
  const RiderShell({required this.tabs, super.key});

  final StatefulNavigationShell tabs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rider = ref.watch(riderProvider);
    final name = rider.me?.name.on(context) ?? '';
    void settings() => unawaited(showSettings(context));
    // The top bar is ink in both themes: the phone's clock goes light on it.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        color: context.madarColors.chrome,
        child: MadarShellScaffold(
          tabs: [
            MadarTab(
              label: context.tr('tab.orders'),
              glyph: MadarGlyph.bike,
              badge: rider.offers.length,
            ),
            MadarTab(label: context.tr('tab.cash'), glyph: MadarGlyph.wallet),
            MadarTab(label: context.tr('tab.history'), glyph: MadarGlyph.list),
          ],
          selectedIndex: tabs.currentIndex,
          onSelect: (i) =>
              tabs.goBranch(i, initialLocation: i == tabs.currentIndex),
          person: MadarPerson(
            name: name,
            initial: name.characters.take(1).string,
            online: rider.online,
          ),
          onPersonTap: settings,
          onMarkTap: settings,
          topBar: MadarTopBar(title: context.tr('app')),
          body: tabs,
        ),
      ),
    );
  }
}
