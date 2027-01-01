/// THE centred modal — the one dialog shape. A refusal's Retry / Discard, a
/// "Close the shift?" confirm.
///
/// A sheet slides up for a task with several controls; a modal floats in the
/// middle for one question with two answers. 20px corners, 24px inset, the
/// deep modal shadow, a 440 cap. On a phone it is edge-inset by the gutter
/// instead of capped.
library;

import 'package:design_system/src/controls.dart';
import 'package:design_system/src/key_hints.dart';
import 'package:design_system/src/responsive.dart';
import 'package:design_system/src/scrim.dart';
import 'package:design_system/src/tokens/colors.dart';
import 'package:design_system/src/tokens/dimens.dart';
import 'package:design_system/src/tokens/elevation.dart';
import 'package:design_system/src/tokens/motion.dart';
import 'package:design_system/src/tokens/typography.dart';
import 'package:flutter/material.dart';

/// A modal's width cap on a tablet.
const double modalMaxWidth = 440;

/// Presents [builder]'s content as a centred modal over a scrim. Resolves
/// with whatever the content pops.
Future<T?> showMadarModal<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
}) {
  final colors = context.madarColors;
  final dark = Theme.of(context).brightness == Brightness.dark;
  return showMadarDialogSurface<T>(
    context,
    dismissible: dismissible,
    pageBuilder: (context) {
      final gutter = MadarLayout.of(context).gutter;
      return SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(horizontal: gutter),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: modalMaxWidth),
              child: Material(
                type: MaterialType.transparency,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(Radii.sheet),
                    boxShadow: MadarElevation.raised.shadows(
                      colors,
                      dark: dark,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.all(Space.xl),
                    child: Builder(builder: builder),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// The centred-dialog presenter behind [showMadarModal] — and any dialog that
/// needs its own card (the tablet Charge modal): a fade + 0.96 scale-in, and
/// the SHARED dim (scrim.dart) instead of a private barrier colour.
///
/// The claim is given back the moment the dialog starts to leave, so a
/// surface pushed as soon as the returned future resolves takes the dim over
/// at whatever opacity this one's fade had reached — never a gap, never two.
Future<T?> showMadarDialogSurface<T>(
  BuildContext context, {
  required WidgetBuilder pageBuilder,
  bool dismissible = true,
}) {
  final claim = ScrimClaim.claim();
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    // The dim is painted in the transition, from the shared claim; the
    // barrier stays only for tap-to-dismiss and semantics.
    barrierColor: Colors.transparent,
    transitionDuration: MotionSpec.standardDuration,
    transitionBuilder: (context, animation, _, child) {
      claim.visibleOpacity ??= () => animation.value;
      final curved = CurvedAnimation(
        parent: animation,
        curve: MotionSpec.springOut,
      );
      return Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: StackScrim(
                claim: claim,
                opacity: animation.drive(
                  Tween<double>(begin: claim.startOpacity, end: 1),
                ),
              ),
            ),
          ),
          FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
              child: child,
            ),
          ),
        ],
      );
    },
    pageBuilder: (context, _, _) => pageBuilder(context),
  ).whenComplete(claim.release);
}

/// The standard modal body: a title, an optional line of body text, and a
/// row of one or two actions. Every string arrives localised.
///
/// ```dart
/// final retry = await showMadarModal<bool>(
///   context,
///   builder: (_) => MadarModalBody(
///     title: tr('outbox.stuck_title'),
///     body: serverSentence,
///     primary: MadarModalAction(tr('outbox.retry'), () => Navigator.pop(context, true)),
///     secondary: MadarModalAction(tr('outbox.discard'), () => Navigator.pop(context, false),
///       danger: true),
///   ),
/// );
/// ```
/// Ask before destroying something. One call, so nobody hand-rolls it.
///
/// Every destructive act in the app goes through here — taking a line off a
/// bill, discarding a parked order, clearing a table someone is sitting at.
/// The pieces already existed ([showMadarModal] + [MadarModalBody] with its
/// danger fill); what was missing was a single entry point, and the cost of
/// that was six screens each deciding for themselves whether to ask.
///
/// Returns `true` only if the person actually confirmed. A dismissed sheet, a
/// back gesture and a tapped Cancel are all `false`, never null, because at a
/// till "they did not answer" and "they said no" must do the same thing.
///
/// [confirmLabel] is the VERB, not "OK" — "Remove", "Discard", "Clear". A
/// person reading one line of a dialog reads the button, and a button that
/// says OK tells them nothing about what is about to happen.
Future<bool> showMadarConfirm(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  required String cancelLabel,
  String? body,

  /// Off for a genuinely destructive act: the red fill is the warning, and a
  /// dialog that can be dismissed by tapping past it is one a rushed hand
  /// dismisses by accident.
  bool dismissible = false,
}) async {
  final answer = await showMadarModal<bool>(
    context,
    dismissible: dismissible,
    builder: (sheet) => MadarModalBody(
      title: title,
      body: body,
      secondary: MadarModalAction(
        cancelLabel,
        () => Navigator.of(sheet).maybePop(false),
      ),
      primary: MadarModalAction(
        confirmLabel,
        () => Navigator.of(sheet).maybePop(true),
        danger: true,
      ),
    ),
  );
  return answer ?? false;
}

class MadarModalBody extends StatelessWidget {
  const MadarModalBody({
    required this.title,
    required this.primary,
    this.body,
    this.secondary,
    this.content,
    super.key,
  });

  final String title;
  final String? body;

  /// Anything between the text and the actions (a reason chip row).
  final Widget? content;
  final MadarModalAction primary;
  final MadarModalAction? secondary;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    // On a computer, Enter answers with the primary (Esc is the sheet's
    // dismiss).
    return MadarEnterKey(onEnter: primary.onTap, child: _body(colors));
  }

  Widget _body(MadarColors colors) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        Text(title, style: MadarType.h2.copyWith(color: colors.textPrimary)),
        // However long the text is, the answers stay on the screen.
        if (body != null)
          Flexible(
            child: SingleChildScrollView(
              child: Text(
                body!,
                style: MadarType.body.copyWith(color: colors.textSecondary),
              ),
            ),
          ),
        ?content,
        Row(
          spacing: Space.md,
          children: [
            if (secondary != null)
              Expanded(
                child: MadarButton(
                  label: secondary!.label,
                  onTap: secondary!.onTap,
                  variant: secondary!.danger
                      ? MadarButtonVariant.danger
                      : MadarButtonVariant.secondary,
                ),
              ),
            Expanded(
              child: MadarButton(
                label: primary.label,
                onTap: primary.onTap,
                variant: primary.danger
                    ? MadarButtonVariant.danger
                    : MadarButtonVariant.primary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// One answer in a [MadarModalBody].
@immutable
class MadarModalAction {
  const MadarModalAction(this.label, this.onTap, {this.danger = false});

  final String label;
  final VoidCallback onTap;

  /// Draws the danger fill. A discard, a void.
  final bool danger;
}
