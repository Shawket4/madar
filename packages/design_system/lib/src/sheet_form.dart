/// A sheet's form over its buttons, and the word on why a press did nothing.
library;

import 'dart:math' as math;

import 'package:design_system/src/banners.dart';
import 'package:design_system/src/toast.dart';
import 'package:design_system/src/tokens/dimens.dart';
import 'package:flutter/widgets.dart';

/// Why the last press did nothing. It stands right above the buttons that were
/// pressed: a person who sees nothing presses again. Where they scroll with
/// the page, it brings itself and them into view as it appears.
class MadarRefusal extends StatefulWidget {
  /// Creates the word, [text], in the person's language.
  const MadarRefusal(this.text, {super.key});

  /// What to say.
  final String text;

  /// The most height it takes at a text size of 1: longer words scroll in it,
  /// so that they never push the buttons off a small window.
  static const double maxHeight = 72 + Space.md * 2;

  @override
  State<MadarRefusal> createState() => _MadarRefusalState();
}

class _MadarRefusalState extends State<MadarRefusal> {
  /// Room for the button under it.
  static const double _button = 72;

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(MadarRefusal old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _reveal();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject()! as RenderBox;
      box.showOnScreen(
        rect: Offset.zero & Size(box.size.width, box.size.height + _button),
      );
    });
  }

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: NoticeBanner(
      text: widget.text,
      tone: ChipTone.danger,
      icon: 'exclamationmark.circle',
      maxTextHeight:
          (MadarRefusal.maxHeight - Space.md * 2) *
          math.max(1, MediaQuery.textScalerOf(context).scale(1)),
    ),
  );
}

/// A form that scrolls over buttons that do not, with why the last press did
/// nothing ([refusal]) between the two, in view at every size.
///
/// Where the form would be left no room (a small window, large text, the
/// keyboard up) the whole sheet scrolls. The form keeps its place in the tree
/// either way, so the field being typed in keeps the focus.
class MadarSheetForm extends StatefulWidget {
  /// Creates the form.
  const MadarSheetForm({
    required this.form,
    required this.buttons,
    this.header,
    this.refusal,
    this.padding = Space.xl,
    this.gap = Space.md,
    this.shortBelow = 180,
    super.key,
  });

  /// Stands over the form, out of what scrolls.
  final Widget? header;

  /// What is filled in.
  final Widget form;

  /// Why the last press did nothing, or null.
  final String? refusal;

  /// The sheet's buttons.
  final Widget buttons;

  /// The inset around it all.
  final double padding;

  /// Between the header, the form, the refusal and the buttons.
  final double gap;

  /// Under this height, at a text size of 1 and with nothing refused, the whole
  /// sheet scrolls.
  final double shortBelow;

  @override
  State<MadarSheetForm> createState() => _MadarSheetFormState();
}

class _MadarSheetFormState extends State<MadarSheetForm> {
  /// The word keeps its state as it moves in and out of what scrolls: it brings
  /// itself into view when it is said, not when a keyboard comes up.
  final GlobalKey _refusal = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final scale = math.max<double>(
      1,
      MediaQuery.textScalerOf(context).scale(1),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final said = widget.refusal == null
            ? 0
            : MadarRefusal.maxHeight + widget.gap;
        final short = box.maxHeight < (widget.shortBelow + said) * scale;
        final gap = SizedBox(height: widget.gap);
        final side = EdgeInsetsDirectional.symmetric(
          horizontal: widget.padding,
        );
        final header = widget.header == null
            ? null
            : Padding(
                padding: side.add(EdgeInsets.only(top: widget.padding)),
                child: widget.header,
              );
        final foot = Padding(
          padding: side.add(
            EdgeInsets.only(top: widget.gap, bottom: widget.padding),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.refusal case final said?) ...[
                MadarRefusal(said, key: _refusal),
                gap,
              ],
              widget.buttons,
            ],
          ),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!short) ?header,
            Flexible(
              key: const ValueKey('scroll'),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (short) ?header,
                    Padding(
                      key: const ValueKey('form'),
                      padding: side.add(
                        EdgeInsets.only(
                          top: header == null ? widget.padding : widget.gap,
                          bottom: widget.gap,
                        ),
                      ),
                      child: widget.form,
                    ),
                    if (short) foot,
                  ],
                ),
              ),
            ),
            if (!short) foot,
          ],
        );
      },
    );
  }
}

/// What a refusal asks for ([when]), a note's field, brought into view as it
/// is asked: the word takes room at the foot, and the field under it slides
/// out of a small window.
class MadarAskedFor extends StatefulWidget {
  /// Creates the frame over [child].
  const MadarAskedFor({required this.when, required this.child, super.key});

  /// Whether it is being asked for.
  final bool when;

  /// The field.
  final Widget child;

  @override
  State<MadarAskedFor> createState() => _MadarAskedForState();
}

class _MadarAskedForState extends State<MadarAskedFor> {
  @override
  void didUpdateWidget(MadarAskedFor old) {
    super.didUpdateWidget(old);
    if (!widget.when || old.when) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.findRenderObject()!.showOnScreen();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
