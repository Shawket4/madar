import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/widgets.dart';
import 'package:tayar/words.dart';

Future<void> showSettings(BuildContext context) => showMadarSheet<void>(
  context,
  size: SheetSize.hug,
  builder: (_) => const SettingsSheet(),
);

class SettingsSheet extends ConsumerWidget {
  const SettingsSheet({super.key});

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    // Orders in hand belong to a customer: they are finished first.
    if (ref.read(riderProvider).active.isNotEmpty) {
      ref
          .read(toastProvider.notifier)
          .show(context.tr('settings.busy'), tone: ChipTone.danger);
      return;
    }
    final go = await showMadarConfirm(
      context,
      title: context.tr('settings.sign_out_title'),
      body: context.tr(
        ref.read(demoProvider)
            ? 'settings.sign_out_demo'
            : 'settings.sign_out_body',
      ),
      confirmLabel: context.tr('settings.sign_out'),
      cancelLabel: context.tr('settings.stay'),
    );
    if (!go || !context.mounted) return;
    MadarSheet.close<void>(context);
    await ref.act(context, 'signOut', (b) => b.signOut());
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final me = ref.watch(riderProvider.select((s) => s.me));
    if (me == null) return const SizedBox.shrink();
    final label = MadarType.bodySm.copyWith(color: c.textSecondary);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsetsDirectional.all(Space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(me.name.on(context), style: MadarType.h3),
                      Text(
                        MadarFormat.ltr(localPhone(me.phone)),
                        style: MadarType.num.copyWith(color: c.textSecondary),
                      ),
                    ],
                  ),
                ),
                MadarGlyphTile(
                  glyph: MadarGlyph.close,
                  semanticLabel: context.tr('close'),
                  onTap: () => MadarSheet.close<void>(context),
                ),
              ],
            ),
            Text(context.tr('settings.shops'), style: label),
            for (final b in me.branches)
              Row(
                spacing: Space.md,
                children: [
                  MadarIcon('storefront', tint: c.textSecondary),
                  Expanded(
                    child: Text(
                      '${b.org.name.on(context)} · ${b.name.on(context)}',
                      style: MadarType.body,
                    ),
                  ),
                ],
              ),
            const MadarHairline(light: true),
            Text(context.tr('settings.language'), style: label),
            MadarLanguagePicker(
              value: ref.watch(localeProvider),
              onChanged: ref.read(localeProvider.notifier).set,
            ),
            Text(context.tr('settings.theme'), style: label),
            MadarThemePicker(
              value: ref.watch(themeProvider),
              onChanged: ref.read(themeProvider.notifier).set,
              light: context.tr('settings.light'),
              dark: context.tr('settings.dark'),
              system: context.tr('settings.system'),
            ),
            if (ref.watch(demoProvider))
              Text(context.tr('app.demo'), style: label),
            MadarButton(
              label: context.tr('settings.sign_out'),
              glyph: MadarGlyph.signOut,
              variant: MadarButtonVariant.outline,
              onTap: () => unawaited(_signOut(context, ref)),
            ),
          ],
        ),
      ),
    );
  }
}
