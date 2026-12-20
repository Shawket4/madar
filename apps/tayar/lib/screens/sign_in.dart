import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/words.dart';

/// The rider's number, then the code sent to it.
class SignInScreen extends StatelessWidget {
  const SignInScreen({super.key});

  @override
  Widget build(BuildContext context) => MadarPageScaffold(
    safeTop: false,
    body: MadarBrandSplit(
      brand: MadarBrandPanel(
        headline: context.tr('app'),
        tagline: context.tr('app.tagline'),
        arabic: context.lang == 'ar',
      ),
      compactHeader: const _Mark(),
      form: const _Form(),
    ),
  );
}

class _Mark extends StatelessWidget {
  const _Mark();

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.lg,
      children: [
        Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.chrome,
            borderRadius: BorderRadius.circular(Radii.sheet),
          ),
          child: MadarGlyphIcon(MadarGlyph.bike, size: 40, color: c.onChrome),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          spacing: Space.sm,
          children: [
            Text(context.tr('app'), style: MadarType.display),
            Text(
              context.tr('app.by'),
              style: MadarType.body.copyWith(color: c.textSecondary),
            ),
          ],
        ),
      ],
    );
  }
}

class _Form extends ConsumerStatefulWidget {
  const _Form();

  @override
  ConsumerState<_Form> createState() => _FormState();
}

// Holds the two text controllers only; every step lives in signInProvider.
class _FormState extends ConsumerState<_Form> {
  final _phone = TextEditingController();
  final _code = TextEditingController();

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  void _send() =>
      unawaited(ref.read(signInProvider.notifier).sendCode(_phone.text.trim()));

  void _verify() =>
      unawaited(ref.read(signInProvider.notifier).verify(_code.text.trim()));

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final state = ref.watch(signInProvider);
    final busy = ref.watch(actionsProvider).contains('signIn');
    final phone = state.phone;
    final muted = MadarType.bodySm.copyWith(color: c.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        Text(context.tr('sign_in.title'), style: MadarType.h2),
        if (phone == null) ...[
          MadarField(
            key: const ValueKey('phone'),
            controller: _phone,
            placeholder: context.tr('sign_in.phone'),
            kind: MadarFieldKind.phone,
            glyph: MadarGlyph.phone,
            onSubmitted: (_) => _send(),
          ),
          Text(context.tr('sign_in.phone_help'), style: muted),
        ] else ...[
          MadarField(
            key: const ValueKey('code'),
            controller: _code,
            placeholder: context.tr('sign_in.code'),
            kind: MadarFieldKind.digits,
            glyph: MadarGlyph.lock,
            maxLength: 6,
            autofocus: true,
            onSubmitted: (_) => _verify(),
          ),
          Text(
            context.tr('sign_in.code_help', {'phone': MadarFormat.ltr(phone)}),
            style: muted,
          ),
        ],
        if (state.error != null)
          NoticeBanner(
            text: context.errorWords(state.error!),
            tone: ChipTone.danger,
            icon: 'exclamationmark.circle',
          ),
        MadarButton(
          label: context.tr(phone == null ? 'sign_in.send' : 'sign_in.verify'),
          loading: busy,
          onTap: phone == null ? _send : _verify,
        ),
        if (phone != null)
          MadarButton(
            label: context.tr('sign_in.change'),
            variant: MadarButtonVariant.ghost,
            onTap: () {
              _code.clear();
              ref.read(signInProvider.notifier).changeNumber();
            },
          ),
        if (ref.watch(demoProvider))
          Text(context.tr('sign_in.demo'), style: muted),
        MadarLanguagePicker(
          value: ref.watch(localeProvider),
          onChanged: ref.read(localeProvider.notifier).set,
        ),
      ],
    );
  }
}
