import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/data/backend.dart';
import 'package:tayar/data/models.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/words.dart';

/// Every shop on Madar sells in Egyptian pounds.
const currency = 'EGP';

String money(BuildContext context, int minor) =>
    Money.format(minor, currency: currency, locale: context.lang);

String distance(BuildContext context, int meters) => context.tr('order.km', {
  'km': MadarFormat.ltr((meters / 1000).toStringAsFixed(1)),
});

/// A scrolling tab: the kit's gutters and section rhythm.
class TayarPage extends StatelessWidget {
  const TayarPage({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => MadarContentFrame(
    width: MadarContentWidth.form,
    child: ListView.separated(
      padding: const EdgeInsetsDirectional.only(
        top: Space.lg,
        bottom: Space.xxl,
      ),
      itemCount: children.length,
      separatorBuilder: (_, _) => const SizedBox(height: Space.lg),
      itemBuilder: (_, i) => children[i],
    ),
  );
}

/// The one thing to do, pinned under the thumb.
class BottomAction extends StatelessWidget {
  const BottomAction({required this.child, super.key});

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
          padding: const EdgeInsetsDirectional.symmetric(vertical: Space.md),
          child: MadarContentFrame(width: MadarContentWidth.form, child: child),
        ),
      ),
    );
  }
}

/// Where an order stands, in one coloured word.
MadarStatus stageStatus(BuildContext context, RiderOrder o) =>
    switch (o.stage) {
      RideStage.offered || RideStage.accepted =>
        o.shopReady
            ? MadarStatus(
                context.tr('stage.ready'),
                tone: MadarTone.success,
                glyph: MadarGlyph.bag,
              )
            : MadarStatus(
                context.tr('stage.preparing'),
                tone: MadarTone.warning,
                glyph: MadarGlyph.clock,
              ),
      RideStage.pickedUp => MadarStatus(
        context.tr('stage.carrying'),
        tone: MadarTone.accent,
        glyph: MadarGlyph.bike,
      ),
      RideStage.returning => MadarStatus(
        context.tr('stage.returning'),
        tone: MadarTone.danger,
        glyph: MadarGlyph.undo,
      ),
      RideStage.delivered => MadarStatus(
        context.tr('stage.delivered'),
        tone: MadarTone.success,
        glyph: MadarGlyph.check,
      ),
      RideStage.returned => MadarStatus(
        context.tr('stage.returned'),
        glyph: MadarGlyph.undo,
      ),
    };

String payWords(BuildContext context, Payment p) => context.tr('pay.${p.name}');

MadarGlyph payGlyph(Payment p) => switch (p) {
  Payment.cash => MadarGlyph.banknote,
  Payment.card => MadarGlyph.card,
  Payment.paid => MadarGlyph.checkCircle,
};

/// The two ends of a ride, joined by a line: the branch, then the door.
class RouteStops extends StatelessWidget {
  const RouteStops({required this.order, this.full = false, super.key});

  final RiderOrder order;

  /// The whole address; off, only the neighbourhood (an offer).
  final bool full;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final b = order.branch;
    final d = order.drop;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Stop(
          icon: 'storefront',
          title: '${b.org.name.on(context)} · ${b.name.on(context)}',
          detail: b.address?.on(context),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 17),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Container(width: 2, height: Space.md, color: c.border),
          ),
        ),
        _Stop(
          icon: 'mappin.and.ellipse',
          title: d.area?.on(context) ?? context.tr('order.customer'),
          detail: full ? d.address?.on(context) : null,
        ),
      ],
    );
  }
}

class _Stop extends StatelessWidget {
  const _Stop({required this.icon, required this.title, this.detail});

  final String icon;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Row(
      spacing: Space.md,
      children: [
        Container(
          width: Metrics.glyphTileDense,
          height: Metrics.glyphTileDense,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.surfaceAlt,
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
          child: MadarIcon(icon, tint: c.textPrimary),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: MadarType.title),
              if (detail != null)
                Text(
                  detail!,
                  style: MadarType.bodySm.copyWith(color: c.textSecondary),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What the rider takes at the door: how, and how much.
class CollectLine extends StatelessWidget {
  const CollectLine({required this.order, super.key});

  final RiderOrder order;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Row(
      spacing: Space.sm,
      children: [
        MadarGlyphIcon(payGlyph(order.payment), color: c.textSecondary),
        Expanded(
          child: Text(payWords(context, order.payment), style: MadarType.body),
        ),
        if (order.toCollect > 0)
          MoneyText(
            order.toCollect,
            currency: currency,
            style: MadarType.moneyMd,
            color: c.textPrimary,
          ),
      ],
    );
  }
}

/// Asks before a step that cannot be taken back. The kit's `showMadarConfirm`
/// is for destroying things and fills its button red; these are the good news.
Future<bool> confirmStep(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  required String cancelLabel,
}) async =>
    await showMadarModal<bool>(
      context,
      builder: (modal) => MadarModalBody(
        title: title,
        body: body,
        primary: MadarModalAction(
          confirmLabel,
          () => Navigator.of(modal).pop(true),
        ),
        secondary: MadarModalAction(
          cancelLabel,
          () => Navigator.of(modal).pop(false),
        ),
      ),
    ) ??
    false;

extension RiderActionsX on WidgetRef {
  /// Runs an action and says what went wrong, if anything. True: it worked.
  Future<bool> act(
    BuildContext context,
    String name,
    Future<void> Function(RiderBackend) call, {
    String? ok,
  }) async {
    final toast = read(toastProvider.notifier);
    final locale = context.lang;
    final error = await read(actionsProvider.notifier).run(name, call);
    if (error != null) {
      toast.show(word('error.${error.name}', locale), tone: ChipTone.danger);
      return false;
    }
    if (ok != null) toast.show(ok);
    return true;
  }

  Future<void> open(BuildContext context, Uri uri) async {
    final toast = read(toastProvider.notifier);
    final locale = context.lang;
    if (!await read(linkOpenerProvider)(uri)) {
      toast.show(word('error.link', locale), tone: ChipTone.danger);
    }
  }
}

/// The server keeps numbers with the country code; a rider dials `01…`.
String localPhone(String phone) =>
    phone.replaceFirst(RegExp(r'^\+?20(?=1\d{9}$)'), '0');

Uri callLink(String phone) => Uri(scheme: 'tel', path: localPhone(phone));

/// WhatsApp wants the country code and no leading zero (Egypt: 20).
Uri whatsAppLink(String phone) => Uri.https(
  'wa.me',
  '/20${localPhone(phone).replaceFirst(RegExp('^0'), '')}',
);

/// Google Maps, from where the rider is to the point. `navigate` starts the
/// turn-by-turn at once; without the Maps app the same link opens the browser.
Uri directionsLink(double lat, double lng) =>
    Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '$lat,$lng',
      'travelmode': 'driving',
      'dir_action': 'navigate',
    });
