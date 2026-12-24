/// The customer's profile: who they are, and what they usually have.
///
/// One body, shown wherever a customer is looked at: the Customers tab beside
/// the table (or pushed on a phone), the customer card over a sale, and the
/// sheet the cart's customer bar opens. Everything in it is the core's
/// (`customerProfile`): the figures, the habits and how strong each one is,
/// the standing, the sentences. It reads the till's own rows, so it works
/// offline, and re-reads when the customers move (`customersTickProvider`).
///
/// The look is the till's premium surface: the usual as an accent card with
/// its one-tap Add, the favourites as chips coloured by how strong the habit
/// is — never by colour alone: every chip also says Always, Often or
/// Sometimes — and what is worth knowing, each in its own tone.
///
/// Adding is the caller's: [CustomerProfileBody.onAddLines] puts lines on the
/// sale in hand. Without it the profile only shows (a sale already rung).
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart'
    show FutureProviderFamily, ProviderFamily;
import 'package:rust_bridge/rust_bridge.dart';

/// Puts lines on the sale in hand; resolves when they are on it.
typedef AddProfileLines = Future<void> Function(List<ProfileLineView> lines);

/// A customer's profile from the core, read off the UI thread and again when
/// the customers move or the language changes (the last one stays shown
/// while it reads: watch `.value`). Null when this till does not hold them
/// (or the person may not see customers at all).
final FutureProviderFamily<CustomerProfileView?, String>
customerProfileProvider = FutureProvider.autoDispose
    .family<CustomerProfileView?, String>((ref, id) async {
      ref.watch(customersTickProvider);
      // The words in it follow the language. A language that cannot be read
      // is still watched (the watch subscribes before it throws).
      try {
        ref.watch(localeProvider);
      } on Object {
        // The core words the profile in whatever language it has.
      }
      // A profile that cannot be read is no profile: it must never be what
      // breaks the cart, the card or the tap question it sits in.
      try {
        return await ref.read(bridgeProvider).customerProfile(customerId: id);
      } on Object {
        return null;
      }
    });

/// A member's loyalty balance for their profile, in the programme's own
/// terms (`MadarCore::customer_balance`): the till's own rows, so it shows
/// offline (marked "as of" when the till has not heard the server for a
/// while). Null for anyone who is not a member, and where the server sends
/// no balance yet (the header's chip then says "Member" alone).
final ProviderFamily<CustomerBalanceView?, String> customerBalanceProvider =
    Provider.autoDispose.family<CustomerBalanceView?, String>((ref, id) {
      if (kEdition) return null;
      ref
        ..watch(customersTickProvider)
        // Offline or back online: "as of" comes and goes with it.
        ..watch(tillConnectionProvider.select((c) => c.isOnline));
      try {
        ref.watch(localeProvider);
      } on Object {
        // Worded in whatever language the core has.
      }
      // A balance that cannot be read is none: never what breaks a profile.
      try {
        return ref.read(bridgeProvider).customerBalance(customerId: id);
      } on Object {
        return null;
      }
    });

/// An ink and the wash behind it, from the theme's own tokens. The till's
/// accent is near-black, so the profile reaches for the theme's real colours
/// (success, the floor's blue, the brand's ink, warning) to code a habit, a
/// standing and an insight at a glance.
typedef ProfileHue = ({Color ink, Color wash});

ProfileHue _hue(Color ink, Color wash) => (ink: ink, wash: wash);

/// The brand's ink as a wash (the theme has no brand wash of its own):
/// tinted with the press-overlay strength.
Color brandWash(MadarColors c) => c.brand.withValues(alpha: Opacities.press);

/// The colour a habit wears: Always green, Often blue, Sometimes quiet.
ProfileHue strengthHue(MadarColors c, String strength) => switch (strength) {
  'always' => _hue(c.success, c.successBg),
  'often' => _hue(c.info, c.infoBg),
  _ => _hue(c.textSecondary, c.surfaceAlt),
};

/// The colour of a customer's standing: loyal green, regular blue, new the
/// brand's ink, due back amber.
ProfileHue tierHue(MadarColors c, String tier) => switch (tier) {
  'loyal' => _hue(c.success, c.successBg),
  'regular' => _hue(c.info, c.infoBg),
  'new' => _hue(c.brand, brandWash(c)),
  'lapsed' => _hue(c.warning, c.warningBg),
  _ => _hue(c.textSecondary, c.surfaceAlt),
};

/// The table's rail and glyph for a standing (a rail is one of the five
/// tones): who is due back, and the loyal.
(MadarTone, MadarGlyph) tierLook(String tier) => switch (tier) {
  'loyal' => (MadarTone.success, MadarGlyph.star),
  'regular' => (MadarTone.accent, MadarGlyph.checkCircle),
  'lapsed' => (MadarTone.warning, MadarGlyph.clock),
  _ => (MadarTone.neutral, MadarGlyph.sparkle),
};

/// The colour of an insight.
ProfileHue insightHue(MadarColors c, String tone) => switch (tone) {
  'warning' => _hue(c.warning, c.warningBg),
  'success' => _hue(c.success, c.successBg),
  'accent' || 'info' => _hue(c.info, c.infoBg),
  _ => _hue(c.textSecondary, c.surfaceAlt),
};

MadarGlyph _insightGlyph(String key) => switch (key) {
  'due' => MadarGlyph.alertTriangle,
  'cadence' => MadarGlyph.refresh,
  'daypart' => MadarGlyph.clock,
  'mode' => MadarGlyph.bag,
  'pay' => MadarGlyph.card,
  'new' => MadarGlyph.sparkle,
  _ => MadarGlyph.star,
};

/// The standing as a tag ("REGULAR"), or nothing.
class CustomerTierTag extends StatelessWidget {
  const CustomerTierTag({required this.tier, required this.label, super.key});

  final String tier;
  final String label;

  @override
  Widget build(BuildContext context) {
    if (tier.isEmpty || label.isEmpty) return const SizedBox.shrink();
    final (_, glyph) = tierLook(tier);
    final hue = tierHue(context.madarColors, tier);
    return _HueTag(label: label, hue: hue, glyph: glyph);
  }
}

/// Open the profile over whatever is on screen.
Future<void> showCustomerProfile(
  BuildContext context,
  String customerId, {
  AddProfileLines? onAddLines,
}) => showMadarSheet<void>(
  context,
  size: SheetSize.hug,
  builder: (_) => SingleChildScrollView(
    padding: const EdgeInsetsDirectional.all(Space.xl),
    child: CustomerProfileBody(customerId: customerId, onAddLines: onAddLines),
  ),
);

/// The profile body (no scroll of its own: the caller's sheet or pane
/// scrolls it).
class CustomerProfileBody extends ConsumerWidget {
  const CustomerProfileBody({
    required this.customerId,
    this.onAddLines,
    this.actions = const [],
    this.onClose,
    super.key,
  });

  final String customerId;

  /// Puts lines on the sale in hand. Null: nothing can be added from here.
  final AddProfileLines? onAddLines;

  /// The surface's own actions under the header (the Customers tab's
  /// "Start an order").
  final List<Widget> actions;

  /// A close tile in the header (a pane beside a table).
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final read = ref.watch(customerProfileProvider(customerId));
    final p = read.value;
    String t(String k) => bridge.tr(key: k);
    if (p == null) {
      // The first read is still on its way (it runs off the UI thread).
      if (read.isLoading) {
        return const Padding(
          padding: EdgeInsetsDirectional.all(Space.xl),
          child: Center(child: MadarSpinner()),
        );
      }
      return EmptyState(icon: 'person', title: t('customers.not_found'));
    }
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    String money(int minor) =>
        bridge.formatMoney(minor: minor, currency: currency, signed: false);
    final add = onAddLines;
    Future<void> addLines(List<ProfileLineView> lines) async {
      final ready = lines.where((l) => l.available).toList();
      if (add == null || ready.isEmpty) return;
      MadarHaptics.impact();
      await add(ready);
    }

    final colors = context.madarColors;
    final muted = MadarType.bodySm.copyWith(color: colors.textMuted);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        _Header(
          profile: p,
          bridge: bridge,
          onEdit: p.mayEdit
              ? () => unawaited(showEditCustomer(context, p.row.customer))
              : null,
          onClose: onClose,
        ),
        if (actions.isNotEmpty)
          Wrap(spacing: Space.sm, runSpacing: Space.sm, children: actions),
        // A member's balance, in the programme's own terms, up top: what the
        // teller is asked first ("how many points do I have?").
        if (!kEdition)
          if (ref.watch(customerBalanceProvider(customerId))
              case final balance?)
            CustomerBalanceCard(balance: balance),
        // The server's history is not in yet: what follows is this till's
        // own sales, and says so; never a month shown as a lifetime.
        if (p.historyPending)
          NoticeBanner(
            key: const ValueKey('customers.history-pending'),
            text: p.historyNote,
            tone: ChipTone.info,
            icon: 'clock',
          ),
        if (!p.hasHistory && !p.historyPending)
          MadarCard(
            child: Column(
              spacing: Space.xs,
              children: [
                MadarGlyphIcon(
                  MadarGlyph.sparkle,
                  color: colors.accent,
                  size: IconSize.xl,
                ),
                Text(
                  t('customers.no_history'),
                  style: MadarType.title.copyWith(color: colors.textPrimary),
                  textAlign: TextAlign.center,
                ),
                Text(
                  t('customers.no_history_message'),
                  style: muted,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else if (p.hasHistory) ...[
          _Stats(
            tiles: [
              (
                label: t('customers.stat_visits'),
                value: p.row.visitsLabel,
                caption: null,
                due: false,
                figure: true,
                flex: 2,
              ),
              // The day (with the time when this till rang it), then the
              // date and their rhythm, in the due-back colour when overdue.
              (
                label: t('customers.stat_last'),
                value: p.lastVisitValue.isEmpty
                    ? p.row.lastVisitLabel
                    : p.lastVisitValue,
                caption: p.lastVisitCaption.isEmpty ? null : p.lastVisitCaption,
                due: p.lastVisitDue,
                figure: false,
                flex: 5,
              ),
              // What they spend: only to someone who may see customers'
              // spend (`customers.view`); everyone else sees what they like.
              if (p.spendVisible)
                (
                  label: t('customers.stat_spent'),
                  value: money(p.row.spentMinor),
                  caption: t(
                    'customers.avg_ticket',
                  ).replaceAll('{amount}', money(p.avgTicketMinor)),
                  due: false,
                  figure: true,
                  flex: 4,
                ),
            ],
          ),
          if (p.usual case final usual?)
            _UsualCard(
              title: t('customers.usual_title'),
              line: usual,
              detail: p.usualDetail,
              share: (p.usualSharePct / 100).clamp(0, 1).toDouble(),
              addLabel: t('customers.add_usual'),
              unavailable: t('customers.unavailable'),
              onAdd: add == null ? null : () => addLines([usual]),
            ),
          if (p.topItems.isNotEmpty)
            _Section(
              title: t('customers.favorites_title'),
              trailing: _Legend(bridge: bridge),
              child: _Picks(
                picks: p.topItems,
                onAdd: add == null ? null : (pick) => addLines([?pick.line]),
                hint: add == null ? null : t('customers.tap_to_add'),
              ),
            ),
          if (p.topAddons.isNotEmpty)
            _Section(
              title: t('customers.addons_title'),
              trailing: p.topItems.isEmpty ? _Legend(bridge: bridge) : null,
              child: _Picks(picks: p.topAddons),
            ),
          if (p.lastOrder.isNotEmpty)
            _Section(
              title: t('customers.last_order_title'),
              trailing: p.lastOrderLabel.isEmpty
                  ? null
                  : Text(p.lastOrderLabel, style: muted),
              child: _LastOrder(
                lines: p.lastOrder,
                unavailable: t('customers.unavailable'),
                againLabel: t('customers.repeat_last'),
                onAgain: add == null || !p.lastOrder.any((l) => l.available)
                    ? null
                    : () => addLines(p.lastOrder),
              ),
            ),
          if (p.insights.isNotEmpty)
            _Section(
              title: t('customers.insights_title'),
              child: Column(
                spacing: Space.sm,
                children: [for (final i in p.insights) _InsightRow(insight: i)],
              ),
            ),
          if (p.includesLocal)
            Row(
              spacing: Space.xs,
              children: [
                MadarGlyphIcon(
                  MadarGlyph.half,
                  size: IconSize.xs,
                  color: colors.textMuted,
                ),
                Flexible(child: Text(t('customers.local_note'), style: muted)),
              ],
            ),
        ],
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.profile,
    required this.bridge,
    required this.onEdit,
    required this.onClose,
  });

  final CustomerProfileView profile;
  final MadarBridge bridge;
  final VoidCallback? onEdit;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final c = profile.row.customer;
    final phone = c.phone ?? c.phoneHint;
    final hue = profile.row.tier.isEmpty
        ? _hue(colors.brand, brandWash(colors))
        : tierHue(colors, profile.row.tier);
    final name = c.name.trim();
    // The phone on its own line. The chip says "Member"; the balance, in
    // the programme's own terms, is the balance card right under the header
    // (2026-12-13), never a second count squeezed into a chip.
    final sub = phone == null
        ? bridge.tr(key: 'customers.no_phone')
        : MadarFormat.ltr(phone);
    final memberLabel = bridge.tr(key: 'customers.member');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.md,
      children: [
        // The initial on the standing's own wash: a regular reads at a glance.
        Container(
          width: Metrics.glyphTileLarge,
          height: Metrics.glyphTileLarge,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: hue.wash, shape: BoxShape.circle),
          child: Text(
            name.isEmpty ? '·' : name.characters.first.toUpperCase(),
            style: MadarType.h2.copyWith(color: hue.ink),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xs,
            children: [
              Semantics(
                header: true,
                child: MadarClippedText(
                  c.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.h2.copyWith(color: colors.textPrimary),
                ),
              ),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  CustomerTierTag(
                    tier: profile.row.tier,
                    label: profile.row.tierLabel,
                  ),
                  if (c.isMember)
                    MadarTag(
                      label: memberLabel,
                      tone: MadarTone.accent,
                      glyph: MadarGlyph.bookmark,
                    ),
                  // Added or edited here and not synced yet.
                  if (c.pending)
                    MadarTag(
                      key: const ValueKey('customers.not-synced'),
                      label: bridge.tr(key: 'customers.not_synced'),
                      tone: MadarTone.warning,
                      glyph: MadarGlyph.half,
                    ),
                ],
              ),
              Text(
                sub,
                style: MadarType.body.copyWith(color: colors.textSecondary),
              ),
              if (profile.sinceLabel.isNotEmpty)
                Text(
                  profile.sinceLabel,
                  style: MadarType.bodySm.copyWith(color: colors.textMuted),
                ),
            ],
          ),
        ),
        if (onEdit case final edit?)
          MadarGlyphTile(
            glyph: MadarGlyph.edit,
            semanticLabel: bridge.tr(key: 'customers.edit'),
            onTap: edit,
          ),
        if (onClose case final close?)
          MadarGlyphTile(
            glyph: MadarGlyph.close,
            semanticLabel: bridge.tr(key: 'common.close'),
            onTap: close,
          ),
      ],
    );
  }
}

/// The figures, as tiles: three to a row where they fit, else two with the
/// last one across.
/// One figure card: a label, the figure, the line under it.
typedef _Stat = ({
  String label,
  String value,
  String? caption,

  /// Past their usual gap: the caption in the due-back colour.
  bool due,

  /// A number (set in the figures face) rather than words.
  bool figure,

  /// Its share of the row's width (the Last visit says the most).
  int flex,
});

class _Stats extends StatelessWidget {
  const _Stats({required this.tiles});

  final List<_Stat> tiles;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        const gap = Space.sm;
        // One row where the cards fit (a cart column's width), each its
        // share of it; narrower, two a row, the wordiest one alone below.
        if (box.maxWidth >= Responsive.cartColumnWidth) {
          return Row(
            spacing: gap,
            children: [
              for (final t in tiles)
                Expanded(
                  flex: t.flex,
                  child: _StatCard(stat: t),
                ),
            ],
          );
        }
        final ordered = [...tiles]..sort((a, b) => a.flex.compareTo(b.flex));
        final half = (box.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (i, t) in ordered.indexed)
              SizedBox(
                width: i == ordered.length - 1 && ordered.length.isOdd
                    ? box.maxWidth
                    : half,
                child: _StatCard(stat: t),
              ),
          ],
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.stat});

  final _Stat stat;

  /// One line of the card. A figure (an amount, a count) is never cut: it
  /// scales down to fit the card instead. Words ellipsise.
  Widget _fitted(String text, TextStyle style) {
    if (!stat.figure) {
      return MadarClippedText(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    return SizedBox(
      width: double.infinity,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(text, maxLines: 1, softWrap: false, style: style),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Container(
      // One height for every card, caption or not: they line up, and long
      // words ellipsise inside it, never grow it.
      height: Metrics.amountFieldHeight,
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: Space.md,
        vertical: Space.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceAlt,
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: Space.xs,
        children: [
          MadarClippedText(
            stat.label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MadarType.labelSm.copyWith(color: colors.textMuted),
          ),
          _fitted(
            stat.value.isEmpty ? '—' : stat.value,
            (stat.figure ? MadarType.numLg : MadarType.title).copyWith(
              color: colors.textPrimary,
            ),
          ),
          // Always the line, empty or not: every card the same.
          _fitted(
            stat.caption ?? '',
            MadarType.labelSm.copyWith(
              color: stat.due ? colors.warning : colors.textSecondary,
              fontWeight: stat.due ? FontWeight.w700 : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Their usual: the hero of the profile, on the accent wash, with its Add.
class _UsualCard extends StatelessWidget {
  const _UsualCard({
    required this.title,
    required this.line,
    required this.detail,
    required this.share,
    required this.addLabel,
    required this.unavailable,
    required this.onAdd,
  });

  final String title;
  final ProfileLineView line;
  final String detail;
  final double share;
  final String addLabel;
  final String unavailable;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Container(
      key: const ValueKey('profile.usual'),
      padding: const EdgeInsetsDirectional.all(Space.lg),
      decoration: BoxDecoration(
        color: colors.brand.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: colors.brand.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Row(
            spacing: Space.xs,
            children: [
              MadarGlyphIcon(
                MadarGlyph.star,
                size: IconSize.xs,
                color: colors.brand,
                filled: true,
              ),
              Text(
                title.toUpperCase(),
                style: MadarType.label.copyWith(
                  color: colors.brand,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
          MadarClippedText(
            line.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MadarType.h3.copyWith(color: colors.textPrimary),
          ),
          if (line.words.isNotEmpty)
            Text(
              line.words,
              style: MadarType.body.copyWith(color: colors.textSecondary),
            ),
          if (detail.isNotEmpty)
            Row(
              spacing: Space.sm,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.pill),
                    child: LinearProgressIndicator(
                      value: share,
                      minHeight: Space.xs,
                      color: colors.brand,
                      backgroundColor: colors.brand.withValues(
                        alpha: Opacities.border,
                      ),
                    ),
                  ),
                ),
                Text(
                  MadarFormat.isolate(detail),
                  style: MadarType.bodySm.copyWith(
                    color: colors.brand,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          if (!line.available)
            Text(
              unavailable,
              style: MadarType.bodySm.copyWith(color: colors.textMuted),
            )
          else if (onAdd case final add?)
            MadarButton(
              key: const ValueKey('profile.add_usual'),
              label: addLabel,
              glyph: MadarGlyph.plus,
              onTap: add,
            ),
        ],
      ),
    );
  }
}

/// A member's loyalty balance: each card's figure in the programme's own
/// terms, a bar toward the next reward where the card has one, and what is
/// left ("2 more to a reward", "A reward is ready"). "As of" when the till
/// has not heard the server for a while.
class CustomerBalanceCard extends ConsumerWidget {
  const CustomerBalanceCard({required this.balance, super.key});

  final CustomerBalanceView balance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final ink = colors.success;
    return Container(
      key: const ValueKey('profile.balance'),
      padding: const EdgeInsetsDirectional.all(Space.lg),
      decoration: BoxDecoration(
        color: ink.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: ink.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Row(
            spacing: Space.xs,
            children: [
              MadarGlyphIcon(
                MadarGlyph.bookmark,
                size: IconSize.xs,
                color: ink,
                filled: true,
              ),
              Expanded(
                child: Text(
                  bridge.tr(key: 'customers.balance_title').toUpperCase(),
                  style: MadarType.label.copyWith(
                    color: ink,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              if (balance.asOfLabel case final asOf?)
                Flexible(
                  child: MadarClippedText(
                    asOf,
                    key: const ValueKey('profile.balance-as-of'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MadarType.bodySm.copyWith(color: colors.textMuted),
                  ),
                ),
            ],
          ),
          for (final card in balance.cards) _BalanceLine(card: card, ink: ink),
        ],
      ),
    );
  }
}

class _BalanceLine extends StatelessWidget {
  const _BalanceLine({required this.card, required this.ink});

  final BalanceCardView card;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final goal = card.goal;
    final ready = goal > 0 && card.balance >= goal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          spacing: Space.sm,
          children: [
            Expanded(
              child: MadarClippedText(
                card.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MadarType.body.copyWith(color: colors.textSecondary),
              ),
            ),
            Text(
              MadarFormat.isolate(card.valueLabel),
              style: MadarType.h3.copyWith(color: colors.textPrimary),
            ),
          ],
        ),
        if (goal > 0)
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.pill),
            child: LinearProgressIndicator(
              value: ready ? 1 : (card.progress / goal).clamp(0, 1).toDouble(),
              minHeight: Space.xs,
              color: ink,
              backgroundColor: ink.withValues(alpha: Opacities.border),
            ),
          ),
        if (card.progressLabel.isNotEmpty)
          Text(
            MadarFormat.isolate(card.progressLabel),
            style: MadarType.bodySm.copyWith(
              color: ready ? ink : colors.textSecondary,
              fontWeight: ready ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.sm,
    children: [
      MadarSectionHeader(text: title, trailing: trailing),
      child,
    ],
  );
}

/// What each colour means, once, beside the favourites.
class _Legend extends StatelessWidget {
  const _Legend({required this.bridge});

  final MadarBridge bridge;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Wrap(
      spacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // The one base of every share here: their visits that had it.
        Text(
          bridge.tr(key: 'customers.share_base'),
          style: MadarType.labelSm.copyWith(color: colors.textMuted),
        ),
        for (final s in const ['always', 'often', 'sometimes'])
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Space.xs,
            children: [
              Container(
                width: Space.sm,
                height: Space.sm,
                decoration: BoxDecoration(
                  color: strengthHue(colors, s).ink,
                  shape: BoxShape.circle,
                ),
              ),
              Text(
                bridge.tr(key: 'customers.strength_$s'),
                style: MadarType.labelSm.copyWith(color: colors.textMuted),
              ),
            ],
          ),
      ],
    );
  }
}

/// Favourites as chips coloured by the strength of the habit.
class _Picks extends StatelessWidget {
  const _Picks({required this.picks, this.onAdd, this.hint});

  final List<ProfilePickView> picks;

  /// One tap adds the item the way they have it.
  final ValueChanged<ProfilePickView>? onAdd;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.xs,
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (final p in picks)
              _PickChip(
                pick: p,
                onTap: onAdd == null || p.line == null ? null : () => onAdd!(p),
              ),
          ],
        ),
        if (hint case final h?)
          if (picks.any((p) => p.line != null))
            Text(h, style: MadarType.labelSm.copyWith(color: colors.textMuted)),
      ],
    );
  }
}

class _PickChip extends StatelessWidget {
  const _PickChip({required this.pick, required this.onTap});

  final ProfilePickView pick;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final hue = strengthHue(colors, pick.strength);
    final strong = pick.strength == 'always';
    final fg = hue.ink;
    final body = Container(
      constraints: const BoxConstraints(minHeight: Metrics.chipHeight),
      padding: const EdgeInsetsDirectional.fromSTEB(
        Space.md,
        Space.xs,
        Space.sm,
        Space.xs,
      ),
      decoration: BoxDecoration(
        color: hue.wash,
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(
          color: strong ? fg : colors.borderLight,
          width: strong ? 1.5 : 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          Container(
            width: Space.sm,
            height: Space.sm,
            decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: MadarClippedText(
                  pick.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.bodySm.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '${pick.strengthLabel.toUpperCase()} · '
                '${MadarFormat.ltr('${pick.sharePct}%')}',
                style: MadarType.labelSm.copyWith(color: fg),
              ),
            ],
          ),
          if (onTap != null)
            MadarGlyphIcon(MadarGlyph.plus, size: IconSize.xs, color: fg),
        ],
      ),
    );
    return Semantics(
      button: onTap != null,
      label: '${pick.name}, ${pick.strengthLabel}, ${pick.detail}',
      excludeSemantics: true,
      child: onTap == null ? body : TactileScale(onTap: onTap, child: body),
    );
  }
}

class _LastOrder extends StatelessWidget {
  const _LastOrder({
    required this.lines,
    required this.unavailable,
    required this.againLabel,
    required this.onAgain,
  });

  final List<ProfileLineView> lines;
  final String unavailable;
  final String againLabel;
  final VoidCallback? onAgain;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        for (final l in lines)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              SizedBox(
                width: 32,
                child: Text(
                  MadarFormat.ltr('${l.qty}×'),
                  style: MadarType.num.copyWith(color: colors.textSecondary),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MadarClippedText(
                      l.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MadarType.body.copyWith(
                        color: l.available
                            ? colors.textPrimary
                            : colors.textMuted,
                      ),
                    ),
                    if (!l.available || l.words.isNotEmpty)
                      Text(
                        l.available ? l.words : unavailable,
                        style: MadarType.bodySm.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        if (onAgain case final again?)
          MadarButton(
            key: const ValueKey('profile.order_again'),
            label: againLabel,
            glyph: MadarGlyph.refresh,
            variant: MadarButtonVariant.secondary,
            size: MadarButtonSize.compact,
            onTap: again,
          ),
      ],
    );
  }
}

class _InsightRow extends StatelessWidget {
  const _InsightRow({required this.insight});

  final ProfileInsightView insight;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final hue = insightHue(colors, insight.tone);
    return Container(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: Space.md,
        vertical: Space.sm,
      ),
      decoration: BoxDecoration(
        color: hue.wash,
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: Row(
        spacing: Space.sm,
        children: [
          MadarGlyphIcon(
            _insightGlyph(insight.key),
            size: IconSize.sm,
            color: hue.ink,
          ),
          Expanded(
            child: Text(
              insight.text,
              style: MadarType.bodySm.copyWith(
                color: colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Edit a customer's name and phone (`customers.edit`). Saved on this till at
/// once, queued for the server, told to the other devices on the LAN.
Future<void> showEditCustomer(BuildContext context, CustomerView customer) =>
    showMadarSheet<void>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => _EditCustomerSheet(customer: customer),
    );

class _EditCustomerSheet extends ConsumerStatefulWidget {
  const _EditCustomerSheet({required this.customer});

  final CustomerView customer;

  @override
  ConsumerState<_EditCustomerSheet> createState() => _EditCustomerSheetState();
}

class _EditCustomerSheetState extends ConsumerState<_EditCustomerSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.customer.name,
  );
  late final TextEditingController _phone = TextEditingController(
    text: widget.customer.phone ?? '',
  );
  final _phoneFocus = FocusNode();
  final ValueNotifier<String?> _error = ValueNotifier(null);

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _phoneFocus.dispose();
    _error.dispose();
    super.dispose();
  }

  void _save() {
    final bridge = ref.read(bridgeProvider);
    // Someone who may not see the number edits only the name: the field is
    // not theirs to clear.
    final mayPhone =
        widget.customer.phone != null || widget.customer.phoneHint == null;
    try {
      bridge.updateCustomer(
        customerId: widget.customer.id,
        name: _name.text,
        phone: mayPhone ? _phone.text : null,
      );
      ref
          .read(appToastProvider.notifier)
          .show(
            bridge.tr(key: 'customers.saved'),
            tone: ChipTone.success,
            icon: 'checkmark.circle',
          );
      MadarSheet.close<void>(context);
    } on MadarError catch (e) {
      _error.value = bridge.humanMessage(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    String t(String k) => bridge.tr(key: k);
    final mayPhone =
        widget.customer.phone != null || widget.customer.phoneHint == null;
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            t('customers.edit_title'),
            style: MadarType.h3.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
            textAlign: TextAlign.center,
          ),
          MadarField(
            key: const ValueKey('customer.edit.name'),
            controller: _name,
            placeholder: t('customers.name'),
            kind: MadarFieldKind.name,
            autofocus: true,
            nextFocus: mayPhone ? _phoneFocus : null,
          ),
          if (mayPhone)
            MadarField(
              key: const ValueKey('customer.edit.phone'),
              controller: _phone,
              placeholder: t('customers.phone_label'),
              kind: MadarFieldKind.phone,
              focusNode: _phoneFocus,
              onSubmitted: (_) => _save(),
            ),
          Text(
            t('customers.edit_note'),
            style: MadarType.bodySm.copyWith(color: colors.textMuted),
            textAlign: TextAlign.center,
          ),
          ValueListenableBuilder<String?>(
            valueListenable: _error,
            builder: (context, error, _) => error == null
                ? const SizedBox.shrink()
                : Text(
                    error,
                    style: MadarType.bodySm.copyWith(color: colors.danger),
                    textAlign: TextAlign.center,
                  ),
          ),
          MadarButton(
            key: const ValueKey('customer.edit.save'),
            label: t('customers.save_changes'),
            onTap: _save,
          ),
        ],
      ),
    );
  }
}

/// A tag in a [ProfileHue]: the kit's tag geometry, in a colour the kit's
/// five tones do not have (the floor's blue, the brand's ink).
class _HueTag extends StatelessWidget {
  const _HueTag({required this.label, required this.hue, this.glyph});

  final String label;
  final ProfileHue hue;
  final MadarGlyph? glyph;

  @override
  Widget build(BuildContext context) => Container(
    height: Metrics.tagHeight,
    padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.sm),
    decoration: BoxDecoration(
      color: hue.wash,
      borderRadius: BorderRadius.circular(Radii.xs),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        if (glyph case final g?)
          MadarGlyphIcon(g, size: IconSize.xs, color: hue.ink),
        Flexible(
          child: MadarClippedText(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: MadarType.label.copyWith(color: hue.ink, letterSpacing: 0.3),
          ),
        ),
      ],
    ),
  );
}
