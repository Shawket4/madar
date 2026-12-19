import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tayar/screens/cash.dart';
import 'package:tayar/screens/history.dart';
import 'package:tayar/screens/order.dart';
import 'package:tayar/screens/order_map.dart';
import 'package:tayar/screens/orders.dart';
import 'package:tayar/screens/shell.dart';
import 'package:tayar/screens/sign_in.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/words.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final signedIn = ValueNotifier(ref.read(riderProvider).me != null);
  ref.listen(
    riderProvider.select((s) => s.me != null),
    (_, next) => signedIn.value = next,
  );
  StatefulShellBranch tab(String path, Widget child) => StatefulShellBranch(
    routes: [GoRoute(path: path, builder: (_, _) => child)],
  );
  final router = GoRouter(
    initialLocation: '/orders',
    refreshListenable: signedIn,
    redirect: (_, state) {
      final atSignIn = state.matchedLocation == '/sign-in';
      if (!signedIn.value) return atSignIn ? null : '/sign-in';
      return atSignIn ? '/orders' : null;
    },
    routes: [
      GoRoute(path: '/sign-in', builder: (_, _) => const SignInScreen()),
      GoRoute(
        path: '/order/:id',
        builder: (_, state) => OrderScreen(state.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'map/:to',
            builder: (_, state) => OrderMapScreen(
              state.pathParameters['id']!,
              toCustomer: state.pathParameters['to'] == 'customer',
            ),
          ),
        ],
      ),
      StatefulShellRoute.indexedStack(
        builder: (_, _, tabs) => RiderShell(tabs: tabs),
        branches: [
          tab('/orders', const OrdersTab()),
          tab('/cash', const CashTab()),
          tab('/history', const HistoryTab()),
        ],
      ),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    signedIn.dispose();
  });
  return router;
});

class TayarApp extends ConsumerWidget {
  const TayarApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = ref.watch(localeProvider);
    return MaterialApp.router(
      onGenerateTitle: (context) => context.tr('app'),
      debugShowCheckedModeBanner: false,
      theme: MadarTheme.light(),
      darkTheme: MadarTheme.dark(),
      themeMode: ref.watch(themeProvider).mode,
      locale: Locale(lang),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: Theme.of(context).brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: Material(
          type: MaterialType.transparency,
          child: MadarKeyboardDoneBar(
            label: context.tr('done'),
            child: _OfferAlert(
              child: Stack(children: [child!, const _Toast()]),
            ),
          ),
        ),
      ),
    );
  }
}

/// A new order is announced wherever the rider is in the app.
class _OfferAlert extends ConsumerWidget {
  const _OfferAlert({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(riderProvider, (before, now) {
      final known = {for (final o in before?.offers ?? const []) o.id};
      for (final o in now.offers) {
        if (known.contains(o.id)) continue;
        MadarHaptics.warning();
        final router = ref.read(routerProvider);
        // On the Orders tab the offer itself is in front of them.
        if (router.state.matchedLocation == '/orders') continue;
        ref
            .read(toastProvider.notifier)
            .show(
              context.tr('offer.arrived', {
                'shop': o.branch.org.name.on(context),
              }),
              tone: ChipTone.info,
              actionLabel: context.tr('offer.view'),
              onAction: () => router.go('/orders'),
            );
      }
    });
    return child;
  }
}

class _Toast extends ConsumerWidget {
  const _Toast();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(toastProvider);
    if (toast == null) return const SizedBox.shrink();
    return SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 96),
          child: ToastHost(
            toast,
            onAction: ref.read(toastProvider.notifier).act,
            onDismiss: (_) => ref.read(toastProvider.notifier).dismiss(),
          ),
        ),
      ),
    );
  }
}
