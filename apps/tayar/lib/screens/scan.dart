import 'dart:async';
import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/screens/scan_camera.dart';
import 'package:tayar/widgets/widgets.dart';

/// Connecting this phone by the code the till shows.
@immutable
class ScanState {
  const ScanState({
    this.code,
    this.busy = false,
    this.refused,
    this.lost = false,
  });

  /// The last code tried.
  final String? code;
  final bool busy;

  /// Why it was not taken, in words.
  final String? refused;

  /// Only for want of an answer: the same code may still do.
  final bool lost;
}

class ScanNotifier extends Notifier<ScanState> {
  @override
  ScanState build() => const ScanState();

  /// What the camera read. It reads the same code many times a second: one
  /// that was refused waits for the rider's own tap.
  Future<void> read(String code) async {
    if (!state.busy && code != state.code) await connect(code);
  }

  Future<void> again() => connect(state.code ?? '');

  Future<void> connect(String code) async {
    if (state.busy || code.trim().isEmpty) return;
    state = ScanState(code: code, busy: true);
    var next = const ScanState();
    try {
      await ref.read(tayarCoreProvider).connect(code.trim());
      MadarHaptics.success();
    } on TayarError catch (e) {
      MadarHaptics.warning();
      next = ScanState(code: code, refused: e.words, lost: e.lost);
    }
    if (ref.mounted) state = next;
  }
}

final NotifierProvider<ScanNotifier, ScanState> scanProvider =
    NotifierProvider.autoDispose(ScanNotifier.new);

/// Before a shop: the mark, what to ask the cashier, and the camera.
class ScanScreen extends ConsumerWidget {
  const ScanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scan = ref.watch(scanProvider);
    final ended = ref.watch(pictureProvider.select((p) => p.ended));
    final size = MediaQuery.sizeOf(context);
    // Beside each other where the window is wide. The camera never pushes the
    // language below the fold.
    final wide = size.width > size.height && size.width >= 600;
    final ways = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MadarButton(
          key: const ValueKey('paste'),
          label: ref.tr('tayar.scan.paste'),
          size: MadarButtonSize.tool,
          variant: MadarButtonVariant.ghost,
          onTap: () => unawaited(showPaste(context)),
        ),
        const SizedBox(height: Space.xs),
        MadarButton(
          key: const ValueKey('demo'),
          label: ref.tr('tayar.scan.demo'),
          size: MadarButtonSize.tool,
          variant: MadarButtonVariant.secondary,
          onTap: () => unawaited(ref.read(tayarCoreProvider).startDemo()),
        ),
        const SizedBox(height: Space.md),
        MadarLanguagePicker(
          value: ref.watch(langProvider),
          onChanged: ref.read(langProvider.notifier).set,
        ),
      ],
    );
    final ask = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        const _Mark(),
        if (ended != null && scan.refused == null)
          NoticeBanner(text: ended, tone: ChipTone.info, icon: 'iphone'),
        const _Ask(),
      ],
    );
    final window = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        SizedBox(
          height: math.min(
            wide ? size.height * .7 : 340,
            math.max(size.height * (wide ? .7 : .38), 180),
          ),
          child: _Window(scan),
        ),
        if (scan.refused case final words?) Refusal(words),
        if (scan.lost)
          MadarButton(
            key: const ValueKey('again'),
            label: ref.tr('tayar.again'),
            onTap: () => unawaited(ref.read(scanProvider.notifier).again()),
          ),
      ],
    );
    return ClockInk(
      onInk: false,
      child: MadarPageScaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: Space.xl,
              vertical: Space.lg,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 800 : 400),
              child: wide
                  ? Row(
                      spacing: Space.xxl,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: Space.xl,
                            children: [ask, ways],
                          ),
                        ),
                        Expanded(
                          child: Center(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: size.height * .7,
                              ),
                              child: window,
                            ),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Space.lg,
                      children: [ask, window, ways],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Mark extends ConsumerWidget {
  const _Mark();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return Row(
      spacing: Space.md,
      children: [
        Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.chrome,
            borderRadius: BorderRadius.circular(Radii.card),
          ),
          child: MadarGlyphIcon(MadarGlyph.bike, size: 32, color: c.onChrome),
        ),
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: Space.sm,
            children: [
              Text(
                ref.tr('tayar.app'),
                style: MadarType.h1.copyWith(height: 1.2, color: c.textPrimary),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: Space.xs),
                child: Text(
                  ref.tr('tayar.by'),
                  style: MadarType.body.copyWith(color: c.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Ask extends ConsumerWidget {
  const _Ask();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        Text(
          ref.tr('tayar.scan.title'),
          style: MadarType.h2.copyWith(
            height: 1.25,
            letterSpacing: 0,
            color: c.textPrimary,
          ),
        ),
        Text(
          ref.tr('tayar.scan.help'),
          style: Faces.line.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }
}

/// The camera, and over it that a code is being tried.
class _Window extends ConsumerWidget {
  const _Window(this.scan);

  final ScanState scan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.sheet),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ref.watch(scanViewProvider)(
            onCode: (code) =>
                unawaited(ref.read(scanProvider.notifier).read(code)),
          ),
          if (scan.busy)
            ColoredBox(
              color: c.chrome.withValues(alpha: .85),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: Space.md,
                children: [
                  MadarSpinner(size: 32, color: c.onChrome),
                  Text(
                    ref.tr('tayar.scan.connecting'),
                    style: MadarType.title.copyWith(color: c.onChrome),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> showPaste(BuildContext context) =>
    openSheet<void>(context, const PasteSheet());

/// The way in when the camera does not work.
class PasteSheet extends ConsumerStatefulWidget {
  const PasteSheet({super.key});

  @override
  ConsumerState<PasteSheet> createState() => _PasteSheetState();
}

// Holds the text only; what became of it is in scanProvider.
class _PasteSheetState extends ConsumerState<PasteSheet> {
  final _link = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_fill());
  }

  /// A link copied just now is put in; the rider still sees it first.
  Future<void> _fill() async {
    final copied = await Clipboard.getData(Clipboard.kTextPlain);
    final text = copied?.text?.trim() ?? '';
    if (mounted && text.contains('/rider')) _link.text = text;
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  void _connect() {
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(ref.read(scanProvider.notifier).connect(_link.text));
  }

  @override
  Widget build(BuildContext context) {
    final scan = ref.watch(scanProvider);
    return SheetFrame(
      title: ref.tr('tayar.scan.paste_title'),
      action: MadarButton(
        key: const ValueKey('connect'),
        label: ref.tr('tayar.scan.connect'),
        loading: scan.busy,
        onTap: _connect,
      ),
      children: [
        Text(
          ref.tr('tayar.scan.paste_help'),
          style: Faces.line.copyWith(color: context.madarColors.textPrimary),
        ),
        MadarField(
          controller: _link,
          placeholder: ref.tr('tayar.scan.link'),
          kind: MadarFieldKind.url,
          icon: 'link',
          onSubmitted: (_) => _connect(),
        ),
        if (scan.refused case final words?) Refusal(words),
      ],
    );
  }
}
