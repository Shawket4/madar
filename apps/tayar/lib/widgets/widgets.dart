import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/providers.dart';

/// The app's own type: an address is read at arm's length, in the sun.
abstract final class Faces {
  /// The address in the list.
  static final TextStyle address = MadarType.h2.copyWith(
    height: 1.3,
    letterSpacing: 0,
  );

  /// The address on its own page.
  static final TextStyle addressBig = address.copyWith(fontSize: 25);

  /// A landmark, a note, a line of the bag: read, not glanced at.
  static final TextStyle line = MadarType.title.copyWith(
    fontWeight: FontWeight.w500,
    height: 1.4,
  );
}

/// Letters are big enough that things side by side go one under the other.
bool bigText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 12;

/// An amount as the core worded it ("EGP 285.00"): the figure big, the
/// currency quiet beside it. Never cut: it shrinks to the room it has.
class Amount extends StatelessWidget {
  const Amount(this.label, {this.size = 28, this.color, super.key});

  final String label;
  final double size;
  final Color? color;

  static final _figure = RegExp(r'[−+-]?\d[\d,]*(?:\.\d+)?');

  /// The currency alone of such a label, as it is written there.
  static String currencyIn(String label) => label
      .replaceFirst(_figure, '')
      .replaceAll(RegExp('[\u2066-\u2069\\s]'), '');

  @override
  Widget build(BuildContext context) {
    final ink = color ?? context.madarColors.textPrimary;
    final big = MadarType.moneyDisplay.copyWith(
      fontSize: size,
      height: 1.15,
      color: ink,
      letterSpacing: size > 32 ? -1 : 0,
    );
    final quiet = MadarType.moneyDisplay.copyWith(
      fontSize: (size * .5).clamp(13, 20),
      fontWeight: FontWeight.w600,
      height: 1.15,
      color: ink,
      letterSpacing: 0,
    );
    final at = _figure.firstMatch(label);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: at == null
          ? Text(label, style: big)
          : Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: label.substring(0, at.start), style: quiet),
                  TextSpan(text: at.group(0), style: big),
                  TextSpan(text: label.substring(at.end), style: quiet),
                ],
              ),
            ),
    );
  }
}

final ThemeData _ink = MadarTheme.dark();

/// The ink the money stands on: the frame grown down over the paper. What is
/// built inside takes the dark theme's roles.
class InkHead extends StatelessWidget {
  const InkHead({required this.builder, this.underClock = false, super.key});

  /// Nothing stands above it: it pays for the phone's clock.
  final bool underClock;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.madarColors.chrome,
    child: Theme(
      data: _ink,
      child: SafeArea(
        top: underClock,
        bottom: false,
        child: MadarContentFrame(
          width: MadarContentWidth.form,
          child: Builder(builder: builder),
        ),
      ),
    ),
  );
}

/// A patch of the same ink inside a page: the camera's window, the toast.
class InkGround extends StatelessWidget {
  const InkGround({required this.builder, this.color, super.key});

  final WidgetBuilder builder;

  /// Another shade of it.
  final Color? color;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: color ?? context.madarColors.chrome,
    child: Theme(
      data: _ink,
      child: Builder(builder: builder),
    ),
  );
}

/// A phone on its side: every line of height counts.
bool lying(BuildContext context) => MediaQuery.sizeOf(context).height < 480;

/// The number on the bag, as the slip on it says it.
class BagNumber extends StatelessWidget {
  const BagNumber(this.number, {this.quiet = false, super.key});

  final String number;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Container(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: Space.sm,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: quiet ? c.surfaceAlt : c.accent,
        borderRadius: BorderRadius.circular(Radii.xs),
      ),
      child: Text(
        MadarFormat.ltr(number),
        style: MadarType.numLg.copyWith(
          height: 1.2,
          color: quiet ? c.textPrimary : c.textOnAccent,
        ),
      ),
    );
  }
}

/// A state as a solid disc: read from further away than a word.
class Disc extends StatelessWidget {
  const Disc(this.glyph, {required this.tone, this.size = 44, super.key});

  final MadarGlyph glyph;
  final Color tone;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
    child: MadarGlyphIcon(
      glyph,
      size: size * .55,
      color: context.madarColors.textOnAccent,
    ),
  );
}

/// "Paid. Take nothing.": where the figure would be there is none, and the
/// mark is green.
class PaidMark extends ConsumerWidget {
  const PaidMark({this.big = false, this.under, super.key});

  final bool big;

  /// Other words than "Take nothing".
  final String? under;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        Disc(MadarGlyph.check, tone: c.success, size: big ? 56 : 44),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                ref.tr('tayar.order.paid'),
                style: (big ? MadarType.h1 : MadarType.h2).copyWith(
                  height: 1.2,
                  letterSpacing: 0,
                  color: c.success,
                ),
              ),
              Text(
                under ?? ref.tr('tayar.order.nothing'),
                style: MadarType.title.copyWith(
                  height: 1.3,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What the customer or the shop wrote for the rider.
class NoteBlock extends StatelessWidget {
  const NoteBlock(this.text, {this.maxLines, super.key});

  final String text;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: Space.md,
          vertical: Space.sm,
        ),
        child: MadarClippedText(
          text,
          maxLines: maxLines,
          overflow: maxLines == null
              ? TextOverflow.visible
              : TextOverflow.ellipsis,
          style: Faces.line.copyWith(color: c.textPrimary),
        ),
      ),
    );
  }
}

/// A small fact with its glyph: the landmark, the signal, the time.
class Fact extends StatelessWidget {
  const Fact(
    this.text, {
    this.icon,
    this.glyph,
    this.color,
    this.style,
    this.maxLines,
    super.key,
  });

  final String text;
  final String? icon;
  final MadarGlyph? glyph;
  final Color? color;
  final TextStyle? style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? context.madarColors.textPrimary;
    final face = (style ?? Faces.line).copyWith(color: ink);
    final scaler = MediaQuery.textScalerOf(context);
    final line = scaler.scale(face.fontSize! * (face.height ?? 1.3));
    final mark = scaler.scale(IconSize.md);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.sm,
      children: [
        SizedBox(
          height: line,
          child: Center(
            child: glyph == null
                ? MadarIcon(icon, tint: ink, size: mark)
                : MadarGlyphIcon(glyph!, size: mark, color: ink),
          ),
        ),
        Expanded(
          child: MadarClippedText(
            text,
            maxLines: maxLines,
            overflow: maxLines == null
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
            style: face,
          ),
        ),
      ],
    );
  }
}

/// Why the list may be old, over the list, whole and as the core words it.
class ListNote extends StatelessWidget {
  const ListNote(this.words, {super.key});

  final String words;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Fact(
      together(words),
      glyph: MadarGlyph.alertCircle,
      style: MadarType.body.copyWith(height: 1.4),
      color: context.madarColors.textSecondary,
    ),
  );
}

/// Money in the rider's pocket that no list asks for any more. Nothing folds it
/// or takes it away: it goes when the core drops it.
class PocketCard extends StatelessWidget {
  const PocketCard(this.words, {super.key});

  final String words;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.warningBg,
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(
            color: c.warning.withValues(alpha: Opacities.border),
          ),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(Space.lg),
          child: Row(
            spacing: Space.md,
            children: [
              Disc(MadarGlyph.banknote, tone: c.warning),
              Expanded(
                child: Text(
                  together(words),
                  style: Faces.line.copyWith(
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A newer Tayar is out. Riders install it by hand: nobody else tells them.
class NewerTayar extends ConsumerWidget {
  const NewerTayar(this.url, {super.key});

  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) => MergeSemantics(
    child: Semantics(
      button: true,
      child: TactileScale(
        scale: .985,
        onTap: () => unawaited(ref.open(Uri.parse(url))),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(vertical: Space.md),
          child: Fact(
            ref.tr('tayar.newer'),
            icon: 'arrow.down.circle',
            style: MadarType.body.copyWith(height: 1.4),
            color: context.madarColors.textSecondary,
          ),
        ),
      ),
    ),
  );
}

/// Two buttons side by side, the main one at the end; one under the other,
/// the main one first, when their words do not fit.
class ButtonPair extends StatelessWidget {
  const ButtonPair({
    required this.main,
    required this.other,
    this.mainFlex = 1,
    super.key,
  });

  final MadarButton main;
  final MadarButton other;

  /// The main one's share beside the other's one.
  final double mainFlex;

  double _need(BuildContext context, MadarButton b) => MadarButton.widthFor(
    context,
    b.label,
    leading: b.glyph != null || b.icon != null,
    size: b.size,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final room = box.maxWidth - Space.sm;
      final other = _need(context, this.other);
      final main = _need(context, this.main);
      if (other + main > room) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [this.main, this.other],
        );
      }
      // Its share, unless its words need more.
      final share = (room / (1 + mainFlex)).clamp(other, room - main);
      return Row(
        spacing: Space.sm,
        children: [
          SizedBox(width: share, child: this.other),
          Expanded(child: this.main),
        ],
      );
    },
  );
}

/// What is pinned under the thumb: white, its edge a hairline.
class ThumbBar extends StatelessWidget {
  const ThumbBar({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.borderLight)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsetsDirectional.symmetric(
            vertical: lying(context) ? Space.sm : Space.md,
          ),
          child: MadarContentFrame(width: MadarContentWidth.form, child: child),
        ),
      ),
    );
  }
}

/// A page's scrolling body: the kit's gutters, one rhythm.
class PageList extends StatelessWidget {
  const PageList({
    required this.children,
    this.spacing = Space.md,
    this.controller,
    super.key,
  });

  final List<Widget> children;
  final double spacing;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    bottom: false,
    child: MadarContentFrame(
      width: MadarContentWidth.form,
      child: ListView.separated(
        controller: controller,
        physics: MadarRefresh.physics,
        padding: const EdgeInsetsDirectional.only(
          top: Space.lg,
          bottom: Space.xxl,
        ),
        itemCount: children.length,
        separatorBuilder: (_, _) => SizedBox(height: spacing),
        itemBuilder: (_, i) => children[i],
      ),
    ),
  );
}

/// Opens a sheet as tall as what is in it. What was still being said goes: a
/// toast would lie over the sheet's own buttons.
Future<T?> openSheet<T>(BuildContext context, Widget sheet) {
  ProviderScope.containerOf(
    context,
    listen: false,
  ).read(toastProvider.notifier).dismiss();
  return showMadarSheet<T>(context, size: SheetSize.hug, builder: (_) => sheet);
}

/// A sheet's inside: what it asks, a way out, the choices, and what it does
/// pinned under them, over the keyboard.
class SheetFrame extends ConsumerWidget {
  const SheetFrame({
    required this.title,
    required this.children,
    this.bag,
    this.onBack,
    this.action,
    this.spacing = Space.lg,
    super.key,
  });

  final String title;

  /// The number on the bag, where the sheet is about one: whoever answers sees
  /// for which.
  final String? bag;

  /// To the step before, where the sheet has two.
  final VoidCallback? onBack;
  final List<Widget> children;
  final Widget? action;
  final double spacing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return _OverTheKeys(
      child: SafeArea(
        top: false,
        // On its side the card stands clear of the notch already.
        left: false,
        right: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The title scrolls with the rest: over a keyboard on a small
            // phone there is room for the field and the button only.
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsetsDirectional.fromSTEB(
                  Space.card,
                  Space.xs,
                  Space.card,
                  action == null ? Space.card : Space.lg,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: spacing,
                  children: [
                    Row(
                      spacing: Space.md,
                      children: [
                        if (onBack case final onBack?)
                          MadarGlyphTile(
                            key: const ValueKey('step-back'),
                            glyph: MadarGlyph.chevronBack,
                            semanticLabel: ref.tr('tayar.back'),
                            onTap: onBack,
                          ),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  if (bag case final bag?) ...[
                                    WidgetSpan(
                                      alignment: PlaceholderAlignment.middle,
                                      // It grows with the words beside it.
                                      child: MediaQuery.withNoTextScaling(
                                        child: BagNumber(bag),
                                      ),
                                    ),
                                    const TextSpan(text: '  '),
                                  ],
                                  TextSpan(text: title),
                                ],
                              ),
                              style: MadarType.h2.copyWith(
                                height: 1.25,
                                letterSpacing: 0,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                        ),
                        MadarGlyphTile(
                          glyph: MadarGlyph.close,
                          semanticLabel: ref.tr('tayar.close'),
                          onTap: () => MadarSheet.close<void>(context),
                        ),
                      ],
                    ),
                    ...children,
                  ],
                ),
              ),
            ),
            if (action != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  Space.card,
                  0,
                  Space.card,
                  Space.lg,
                ),
                child: action,
              ),
          ],
        ),
      ),
    );
  }
}

/// A sheet stands on the keyboard. A number pad has no return key and wears a
/// Done bar of the app's own: the sheet's last button stands on that too.
class _OverTheKeys extends StatelessWidget {
  const _OverTheKeys({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: MadarKeyboardDone.node,
    builder: (context, _, child) => Padding(
      padding: EdgeInsets.only(
        bottom: MadarKeyboardDone.heightOver(
          MediaQuery.viewInsetsOf(context).bottom,
        ),
      ),
      child: child,
    ),
    child: child,
  );
}

/// A refusal, on the screen it happened on.
class Refusal extends StatelessWidget {
  const Refusal(this.words, {super.key});

  final String words;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: NoticeBanner(
      text: words,
      tone: ChipTone.danger,
      icon: 'exclamationmark.circle',
    ),
  );
}

/// A count the cashier took, torn off like the till's own paper.
class Receipt extends StatelessWidget {
  const Receipt(this.count, {super.key});

  final CountDone count;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return CustomPaint(
      painter: _TornPaper(paper: c.surface, edge: c.border),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          Space.lg,
          Space.lg,
          Space.lg,
          Space.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.xs,
          children: [
            Text(
              count.title,
              style: MadarType.h3.copyWith(height: 1.3, color: c.textPrimary),
            ),
            Text(
              count.detail,
              style: MadarType.body.copyWith(color: c.textSecondary),
            ),
            if (count.short case final short?)
              Text(short, style: MadarType.title.copyWith(color: c.danger)),
          ],
        ),
      ),
    );
  }
}

class _TornPaper extends CustomPainter {
  const _TornPaper({required this.paper, required this.edge});

  final Color paper;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    const tooth = 6.0;
    final n = (size.width / (tooth * 2)).round();
    final step = size.width / n / 2;
    const r = Radius.circular(Radii.sm);
    final foot = size.height - tooth;
    final path = Path()
      ..moveTo(0, foot)
      ..lineTo(0, r.y)
      ..arcToPoint(Offset(r.x, 0), radius: r)
      ..lineTo(size.width - r.x, 0)
      ..arcToPoint(Offset(size.width, r.y), radius: r)
      ..lineTo(size.width, foot);
    for (var i = 1; i <= n * 2; i++) {
      path.lineTo(size.width - step * i, i.isOdd ? size.height : foot);
    }
    path.close();
    canvas
      ..drawPath(path, Paint()..color = paper)
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = edge,
      );
  }

  @override
  bool shouldRepaint(_TornPaper old) => old.paper != paper || old.edge != edge;
}

/// Lets this phone ring for an order.
class AllowRing extends ConsumerWidget {
  const AllowRing({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MadarButton(
    key: const ValueKey('ring'),
    label: ref.tr('tayar.push.allow'),
    size: MadarButtonSize.tool,
    onTap: () => unawaited(
      ref
          .read(ringerProvider)
          .allow()
          .whenComplete(() => ref.invalidate(ringsProvider)),
    ),
  );
}

/// A page with nothing to type in: a keyboard that comes up for the sheet over
/// it does not squeeze it.
class StillPage extends StatelessWidget {
  const StillPage({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.removeViewInsets(
    context: context,
    removeBottom: true,
    child: child,
  );
}

/// The phone's own marks: light ones over ink, dark ones over paper. At the
/// foot its buttons stand on the page's ground, or on [foot] where a bar does.
class ClockInk extends StatelessWidget {
  const ClockInk({
    required this.onInk,
    required this.child,
    this.foot,
    super.key,
  });

  final bool onInk;
  final Color? foot;
  final Widget child;

  static Brightness _marksOn(Color ground) =>
      ground.computeLuminance() > .5 ? Brightness.dark : Brightness.light;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final top = onInk ? c.chrome : c.bg;
    final under = foot ?? c.bg;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: _marksOn(top),
        // What iOS asks for is the ground's own brightness.
        statusBarBrightness: ThemeData.estimateBrightnessForColor(top),
        systemNavigationBarColor: under,
        systemNavigationBarIconBrightness: _marksOn(under),
      ),
      child: child,
    );
  }
}

extension LinksX on WidgetRef {
  /// Opens a call, WhatsApp or a map, and says so when nothing can.
  Future<void> open(Uri uri) async {
    final toast = read(toastProvider.notifier);
    final words = read(wordsProvider);
    if (!await read(linkOpenerProvider)(uri)) {
      toast.show(words('tayar.err.cannot_open'), tone: ChipTone.danger);
    }
  }
}

/// A time or an amount inside a sentence: never broken over two lines, and in
/// its own direction.
String tight(String words) =>
    MadarFormat.isolate(words.replaceAll(' ', '\u00A0'));

/// A sentence the core wrote, in which no amount and no time breaks over two
/// lines: a number holds on to the currency before it, and to the short word
/// after it (a currency, AM, PM).
String together(String sentence) => sentence.replaceAll(
  RegExp(
    '(?<=[A-Z]{3}) (?=[\u2066-\u2068]?\\d)'
    '|(?<=\\d\u2069?) (?=[^\\s\\d]{1,3}(?![^\\s.,]))',
  ),
  '\u00A0',
);

/// An address with each number held to its word: "floor 3" never breaks into
/// "floor" at the end of a line and a bare "3" on the next.
String joined(String address) => address.replaceAllMapped(
  RegExp(r'(\p{L}\.?) (?=\d)', unicode: true),
  (m) => '${m[1]}\u00A0',
);

/// Facts in one line, a dot between them that never begins the next line.
String dotted(Iterable<String> facts) => facts.join('\u00A0· ');

/// What was said at the door, in one line: "Delivered · InstaPay".
String wordOf(Words t, Stop stop) {
  final w = stop.word;
  if (w == null) return '';
  final how = switch (w) {
    DoorWord(delivered: false) => w.reasonLabel,
    DoorWord(methodLabel: null) => t('tayar.order.paid'),
    DoorWord(cashMinor: _?, :final methodLabel?) => t('tayar.cash.part', {
      'method': methodLabel,
    }),
    _ => w.methodLabel,
  };
  return dotted([
    t(w.delivered ? 'tayar.order.delivered' : 'tayar.order.not_delivered'),
    if (how != null) MadarFormat.isolate(how),
  ]);
}
