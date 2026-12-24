import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/platform/links.dart';
import 'package:tayar/platform/phone.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/widgets/widgets.dart';

Future<void> showSettings(BuildContext context) =>
    openSheet<void>(context, const SettingsSheet());

/// Who is connected to which shop, and how this phone behaves.
class SettingsSheet extends ConsumerWidget {
  const SettingsSheet({super.key});

  Future<void> _leave(BuildContext context, WidgetRef ref) async {
    final core = ref.read(tayarCoreProvider);
    if (!ref.read(pictureProvider).demo) {
      final sure = await showMadarModal<bool>(
        context,
        dismissible: false,
        builder: (_) => const _Sure(),
      );
      if (!(sure ?? false)) return;
    }
    await core.leave();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(pictureProvider);
    return SheetFrame(
      title: p.rider,
      spacing: Space.xl,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            Fact(p.demo ? ref.tr('tayar.demo.on') : p.shop, icon: 'storefront'),
            if (p.shopPhone case final phone? when !p.demo)
              MadarButton(
                label: ref.tr('tayar.settings.call_shop'),
                icon: 'phone',
                size: MadarButtonSize.tool,
                variant: MadarButtonVariant.secondary,
                onTap: () => unawaited(ref.open(callLink(phone))),
              ),
          ],
        ),
        _Titled(
          title: ref.tr('tayar.settings.language'),
          child: MadarLanguagePicker(
            value: ref.watch(langProvider),
            onChanged: ref.read(langProvider.notifier).set,
          ),
        ),
        _Titled(
          title: ref.tr('tayar.settings.look'),
          child: MadarThemePicker(
            value: ref.watch(themeProvider),
            onChanged: ref.read(themeProvider.notifier).set,
            light: ref.tr('tayar.settings.light'),
            dark: ref.tr('tayar.settings.dark'),
            system: ref.tr('tayar.settings.system'),
          ),
        ),
        if (!p.demo) const _Rings(),
        MadarButton(
          key: const ValueKey('leave'),
          label: ref.tr(p.demo ? 'tayar.demo.leave' : 'tayar.settings.leave'),
          glyph: MadarGlyph.signOut,
          size: MadarButtonSize.tool,
          variant: MadarButtonVariant.secondary,
          onTap: () => unawaited(_leave(context, ref)),
        ),
        const _Small(),
      ],
    );
  }
}

/// Before this phone lets go of the shop, and of what it did not send yet. The
/// kit's own confirm cuts a long word when letters are large.
class _Sure extends ConsumerWidget {
  const _Sure();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final unsent = ref.watch(pictureProvider.select((p) => p.unsent));
    Widget text(String key, [Map<String, String> args = const {}]) => Text(
      ref.tr(key, args),
      style: MadarType.body.copyWith(height: 1.4, color: c.textSecondary),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                Text(
                  ref.tr('tayar.settings.leave_title'),
                  style: MadarType.h2.copyWith(color: c.textPrimary),
                ),
                if (unsent > 0)
                  text('tayar.settings.leave_unsent', {'count': '$unsent'}),
                text('tayar.settings.leave_body'),
              ],
            ),
          ),
        ),
        ButtonPair(
          main: MadarButton(
            key: const ValueKey('leave-yes'),
            label: ref.tr('tayar.settings.leave_yes'),
            variant: MadarButtonVariant.danger,
            onTap: () => Navigator.of(context).maybePop(true),
          ),
          other: MadarButton(
            label: ref.tr('tayar.cancel'),
            variant: MadarButtonVariant.secondary,
            onTap: () => Navigator.of(context).maybePop(false),
          ),
        ),
      ],
    );
  }
}

/// This app's version, as the phone knows it.
final FutureProvider<String?> _versionProvider = FutureProvider.autoDispose(
  (_) async => (await Phone.about()).version,
);

/// What the stores ask for, and what the shop asks for when something is
/// wrong: the privacy page and the version.
class _Small extends ConsumerWidget {
  const _Small();

  static final _privacy = Uri.https(
    'legal.madar-pos.cloud',
    '/privacy-policy.html',
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(_versionProvider).value;
    final newer = ref.watch(pictureProvider.select((p) => p.newerUrl));
    return Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.sm,
          children: [
            MadarButton(
              label: ref.tr('tayar.settings.privacy'),
              size: MadarButtonSize.compact,
              variant: MadarButtonVariant.ghost,
              onTap: () => unawaited(ref.open(_privacy)),
            ),
            if (version != null)
              Text(
                ref.tr('tayar.settings.version', {
                  'version': MadarFormat.ltr(version),
                }),
                style: MadarType.body.copyWith(
                  color: context.madarColors.textSecondary,
                ),
              ),
          ],
        ),
        if (newer != null) NewerTayar(newer),
      ],
    );
  }
}

class _Titled extends StatelessWidget {
  const _Titled({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.sm,
    children: [
      Text(
        title,
        style: MadarType.body.copyWith(
          color: context.madarColors.textSecondary,
        ),
      ),
      child,
    ],
  );
}

/// Whether this phone rings for an order, and how to make it.
class _Rings extends ConsumerWidget {
  const _Rings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rings = ref.watch(ringsProvider);
    if (!rings.hasValue) return const SizedBox.shrink();
    final on = rings.value;
    return _Titled(
      title: ref.tr('tayar.settings.rings'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Fact(
            ref.tr(switch (on) {
              true => 'tayar.settings.rings_on',
              false => 'tayar.settings.rings_off',
              null => 'tayar.settings.rings_none',
            }),
            icon: on ?? false ? 'bell' : 'bell-off',
          ),
          if (on == false) const AllowRing(),
        ],
      ),
    );
  }
}
