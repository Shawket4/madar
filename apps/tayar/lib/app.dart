import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/map/map.dart';
import 'package:tayar/platform/phone.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/screens/cash.dart';
import 'package:tayar/screens/order.dart';
import 'package:tayar/screens/orders.dart';
import 'package:tayar/screens/scan.dart';
import 'package:tayar/screens/shell.dart';
import 'package:tayar/widgets/widgets.dart';

/// Where the app is. One order opens over the list, so Back from it goes
/// there, also when a push opened it.
final routerProvider = Provider<GoRouter>((ref) {
  final root = GlobalKey<NavigatorState>();
  final connected = ValueNotifier(ref.read(pictureProvider).connected);
  ref.listen(
    pictureProvider.select((p) => p.connected),
    (_, now) => connected.value = now,
  );
  final router = GoRouter(
    navigatorKey: root,
    initialLocation: '/orders',
    refreshListenable: connected,
    redirect: (_, state) {
      final scanning = state.matchedLocation == '/scan';
      if (!connected.value) return scanning ? null : '/scan';
      return scanning ? '/orders' : null;
    },
    routes: [
      GoRoute(path: '/scan', builder: (_, _) => const ScanScreen()),
      StatefulShellRoute.indexedStack(
        builder: (_, _, tabs) => TayarShell(tabs),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/orders',
                builder: (_, _) => const OrdersTab(),
                routes: [
                  GoRoute(
                    path: ':id',
                    parentNavigatorKey: root,
                    pageBuilder: (_, state) => _pageOf(state, OrderScreen.new),
                    routes: [
                      GoRoute(
                        path: 'map',
                        parentNavigatorKey: root,
                        pageBuilder: (_, state) =>
                            _pageOf(state, MapScreen.new),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/cash', builder: (_, _) => const CashTab()),
            ],
          ),
        ],
      ),
    ],
  );
  // What is being asked goes with the place it was asked at. A push that opens
  // another order leaves no sheet of the list behind to come Back to.
  var at = '';
  router.routerDelegate.addListener(() {
    final now = router.routerDelegate.currentConfiguration.uri.path;
    if (now == at) return;
    at = now;
    root.currentState?.popUntil((route) => route.settings is Page);
  });
  ref.onDispose(() {
    router.dispose();
    connected.dispose();
  });
  return router;
});

/// A page of one order: another order is another page, not the same one with
/// other words in it under the rider's thumb.
Page<void> _pageOf(GoRouterState state, Widget Function(String id) screen) {
  final id = state.pathParameters['id']!;
  return MaterialPage(
    key: ValueKey('${state.pageKey.value} $id'),
    child: screen(id),
  );
}

class TayarApp extends ConsumerWidget {
  const TayarApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(beatProvider);
    return MaterialApp.router(
      onGenerateTitle: (_) => ref.read(wordsProvider)('tayar.app'),
      debugShowCheckedModeBanner: false,
      theme: MadarTheme.light(),
      darkTheme: MadarTheme.dark(),
      themeMode: ref.watch(themeProvider).mode,
      locale: Locale(ref.watch(langProvider)),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(routerProvider),
      // Over the Navigator there is no Material: the toast and the keyboard's
      // Done bar bring their own.
      builder: (context, child) => Material(
        type: MaterialType.transparency,
        // Letters grow with the phone's own setting, up to where one address
        // still fits a small screen.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.6,
          child: MadarKeyboardDoneBar(
            label: ref.tr('tayar.done'),
            child: _News(child: Stack(children: [child!, const _Toast()])),
          ),
        ),
      ),
    );
  }
}

/// Says what the shop changed in the bag while the app is open.
class _News extends ConsumerWidget {
  const _News({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(pictureProvider, (before, now) {
      if (before == null) return;
      if (!before.connected || !now.connected) {
        // What was said about another shop's bag, or an undo, ends with it.
        if (before.connected) ref.read(toastProvider.notifier).dismiss();
        return;
      }
      final news = bagNews(before, now, ref.read(wordsProvider));
      if (news == null) return;
      // Heard too: the phone may be in a pocket with the app open.
      MadarHaptics.warning();
      unawaited(Phone.ring());
      // The order's own page says it itself.
      final at = ref.read(routerProvider).state.matchedLocation;
      if (news.id != null && at.startsWith('/orders/${news.id}')) return;
      ref.read(toastProvider.notifier).show(news.words, tone: news.tone);
    });
    return child;
  }
}

/// What moved between two pictures that the rider did not do: the worst
/// first, one at a time.
({String? id, String words, ChipTone tone})? bagNews(
  Picture before,
  Picture now,
  Words t,
) {
  final had = {for (final s in before.stops) s.id: s};
  final has = {for (final s in now.stops) s.id};
  ({String? id, String words, ChipTone tone}) about(
    Stop s,
    String words, [
    ChipTone tone = ChipTone.info,
  ]) => (id: s.id, words: '${MadarFormat.ltr(s.number)} · $words', tone: tone);
  // Money to give back. By how many there are, too: in another language they
  // all read anew.
  final pocket = now.notices.where((n) => !before.notices.contains(n));
  if (pocket.isNotEmpty && now.notices.length > before.notices.length) {
    return (id: null, words: together(pocket.first), tone: ChipTone.warning);
  }
  for (final s in now.stops) {
    final old = had[s.id];
    if (old == null || old.state == s.state) continue;
    if (s.state == StopState.cancelled) {
      return about(s, t('tayar.err.cancelled'), ChipTone.danger);
    }
  }
  for (final s in now.stops) {
    final old = had[s.id];
    if (old == null || old.paid == s.paid) continue;
    return about(
      s,
      s.paid
          ? t('tayar.order.take_nothing')
          : '${t('tayar.order.collect')} ${s.collectLabel}',
    );
  }
  final known = {for (final n in before.counts) n.id};
  for (final n in now.counts) {
    if (!known.contains(n.id)) {
      return (id: null, words: n.title, tone: ChipTone.success);
    }
  }
  for (final s in before.stops) {
    if (has.contains(s.id) || s.state == StopState.cancelled) continue;
    return about(s, t('tayar.map.gone'));
  }
  final fresh = [
    for (final s in now.stops)
      if (!had.containsKey(s.id)) s,
  ];
  if (fresh.isEmpty) return null;
  return (
    id: null,
    words: fresh.length == 1
        ? t('tayar.news.new', {'number': MadarFormat.ltr(fresh.first.number)})
        : t('tayar.news.new_n', {'count': '${fresh.length}'}),
    tone: ChipTone.info,
  );
}

/// On the map the distance and the amount stand at the foot and are read while
/// riding: there a toast stands at the head, under the way back. It keeps its
/// place until the next one.
class _AtHead extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(toastProvider, (_, toast) {
      if (toast == null) return;
      final at = ref.read(routerProvider).state.matchedLocation;
      state = at.endsWith('/map');
    });
    return false;
  }
}

final _atHeadProvider = NotifierProvider<_AtHead, bool>(_AtHead.new);

/// The toast on ink, over the bars under the thumb: words read at arm's
/// length and a way back that a glove can hit.
class _Toast extends ConsumerWidget {
  const _Toast();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(toastProvider);
    final still = motionReduced(context);
    final head = ref.watch(_atHeadProvider);
    return SafeArea(
      key: const ValueKey('toast'),
      child: Align(
        alignment: head ? Alignment.topCenter : Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            Space.lg,
            head ? Metrics.buttonSmallHeight + Space.xl : 0,
            Space.lg,
            head ? 0 : Metrics.buttonHeight + Space.xxl,
          ),
          child: AnimatedSwitcher(
            duration: still ? Duration.zero : MotionSpec.standardDuration,
            switchInCurve: MotionSpec.standardCurve,
            switchOutCurve: MotionSpec.standardCurve,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, .4),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: toast == null
                ? const SizedBox.shrink()
                : _Said(toast, key: ValueKey(toast.id)),
          ),
        ),
      ),
    );
  }
}

class _Said extends ConsumerWidget {
  const _Said(this.toast, {super.key});

  final ToastData toast;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Semantics(
    liveRegion: true,
    container: true,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.bar),
        child: InkGround(
          // Over a dark page the bar's own ink would be lost.
          color: Theme.of(context).brightness == Brightness.dark
              ? context.madarColors.chromeRaised
              : null,
          builder: (context) {
            final c = context.madarColors;
            final act = toast.actionLabel;
            return Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                Space.lg,
                Space.sm,
                act == null ? Space.lg : Space.sm,
                Space.sm,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: Metrics.buttonSmallHeight,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.md,
                  children: [
                    MadarIcon(
                      toast.icon,
                      tint: toast.tone == ChipTone.info
                          ? c.textPrimary
                          : toast.tone.resolve(c),
                      size: IconSize.xl,
                    ),
                    Flexible(
                      child: Text(
                        toast.text,
                        style: MadarType.title.copyWith(
                          height: 1.3,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    if (act != null)
                      MadarButton(
                        key: const ValueKey('undo'),
                        label: act,
                        size: MadarButtonSize.compact,
                        variant: MadarButtonVariant.secondary,
                        onTap: ref.read(toastProvider.notifier).act,
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}
