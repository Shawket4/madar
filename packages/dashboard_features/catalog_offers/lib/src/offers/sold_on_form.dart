/// Where combos and deals are sold, and the margin that warns: the dialog's
/// form and what its one Save sends (the web's
/// `features/offers/sold-on-form.ts`).
///
/// A branch that differs keeps an override per channel; null there follows the
/// business. "Delivery apps" is stored for the day Madar sends them a menu; no
/// sale reads it, so it is never shown and what is stored stays as it is.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show ChannelOverride, ChannelToggles, ComboSettings, ComboSettingsWrite;
import 'package:dashboard_core/dashboard_core.dart' hide rateOf;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/offers_cache.dart';
import '../shared/offers_format.dart';

/// `GET /settings/combos`. The request names no org (the server takes the
/// caller's); the key is the scoped org, so a platform admin who switches org
/// never sees the previous org's answer.
final comboSettingsProvider = FutureProvider.autoDispose
    .family<ComboSettings, String?>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(OffersPaths.comboSettings));
      return ref.watch(apiProvider).menu.getSettings();
    });

/// Where a combo can be sold, as shown.
enum SoldOnChannel {
  pos('combos.channels.pos', 'combos.channels.posHint', 'store'),
  qr('combos.channels.qr', 'combos.channels.qrHint', 'qr-code'),
  online('combos.channels.online', 'combos.channels.onlineHint', 'globe');

  const SoldOnChannel(this.labelKey, this.hintKey, this.icon);

  final String labelKey;
  final String hintKey;
  final String icon;
}

/// One branch's own answers by channel; a channel not in it follows the
/// business. Empty = just added to the list: it follows until a switch moves.
typedef BranchSoldOn = Map<SoldOnChannel, bool>;

/// The wire's rate ("0.5500") as the form's percent ("55"); null → "".
String rateToPercent(String? rate) {
  final r = rateOf(rate);
  return r == null ? '' : jsNumberString((r * 10000).round() / 100);
}

/// The form's percent ("55") as the wire's rate ("0.5500"); blank → null.
String? percentToRate(String percent) {
  if (percent.trim().isEmpty) return null;
  final n = jsNumber(percent);
  return n.isFinite ? ((n * 100).round() / 10000).toStringAsFixed(4) : null;
}

/// Blank, or a number from 0 to under 100.
bool marginOk(String v) {
  if (v.trim().isEmpty) return true;
  final n = jsNumber(v);
  return n.isFinite && n >= 0 && n < 100;
}

BranchSoldOn _ownOf(ChannelOverride? o) => {
  SoldOnChannel.pos: ?o?.pos,
  SoldOnChannel.qr: ?o?.qr,
  SoldOnChannel.online: ?o?.online,
};

/// The dialog's form.
@immutable
class SoldOnForm {
  const SoldOnForm({
    required this.minMargin,
    required this.sell,
    required this.branches,
  });

  factory SoldOnForm.from(ComboSettings s) => SoldOnForm(
    minMargin: rateToPercent(s.minMargin),
    // A channel the server leaves out is on.
    sell: {
      SoldOnChannel.pos: s.channels.pos ?? true,
      SoldOnChannel.qr: s.channels.qr ?? true,
      SoldOnChannel.online: s.channels.online ?? true,
    },
    branches: {
      for (final b in s.branchOverrides)
        if (_ownOf(b.sell) case final own when own.isNotEmpty) b.branchId: own,
    },
  );

  /// Percent, as typed.
  final String minMargin;
  final Map<SoldOnChannel, bool> sell;

  /// Only the branches that differ.
  final Map<String, BranchSoldOn> branches;

  SoldOnForm copyWith({
    String? minMargin,
    Map<SoldOnChannel, bool>? sell,
    Map<String, BranchSoldOn>? branches,
  }) => SoldOnForm(
    minMargin: minMargin ?? this.minMargin,
    sell: sell ?? this.sell,
    branches: branches ?? this.branches,
  );
}

/// One switch of a branch: the business's own answer is "follow", never a copy
/// that stops following later.
BranchSoldOn setBranchChannel(
  BranchSoldOn own,
  Map<SoldOnChannel, bool> sell,
  SoldOnChannel channel,
  bool on,
) => {
  for (final e in own.entries)
    if (e.key != channel) e.key: e.value,
  if (on != sell[channel]) channel: on,
};

/// What one Save sends.
typedef SoldOnWrites = ({
  ComboSettingsWrite? settings,
  List<({String branchId, ChannelOverride sell})> put,
  List<String> clear,
});

extension SoldOnWritesPending on SoldOnWrites {
  bool get any => settings != null || put.isNotEmpty || clear.isNotEmpty;
}

/// What Save sends against what the server holds now, so a second press after
/// half of it failed sends only the rest.
SoldOnWrites soldOnWrites(ComboSettings saved, SoldOnForm next) {
  final before = SoldOnForm.from(saved);
  final rate = percentToRate(next.minMargin);
  final businessChanged =
      percentToRate(before.minMargin) != rate ||
      !mapEquals(before.sell, next.sell);
  final put = <({String branchId, ChannelOverride sell})>[];
  final clear = <String>[];
  final stored = {for (final b in saved.branchOverrides) b.branchId: b.sell};
  for (final id in {...stored.keys, ...next.branches.keys}) {
    final now = next.branches[id] ?? const <SoldOnChannel, bool>{};
    if (mapEquals(_ownOf(stored[id]), now)) continue;
    final delivery = stored[id]?.delivery;
    if (now.isEmpty && delivery == null) {
      clear.add(id);
      continue;
    }
    put.add((
      branchId: id,
      sell: ChannelOverride(
        pos: now[SoldOnChannel.pos],
        qr: now[SoldOnChannel.qr],
        online: now[SoldOnChannel.online],
        delivery: delivery,
        explicitNulls: {
          for (final c in SoldOnChannel.values)
            if (now[c] == null) c.name,
          if (delivery == null) 'delivery',
        },
      ),
    ));
  }
  return (
    settings: businessChanged
        ? ComboSettingsWrite(
            minMargin: rate,
            channels: ChannelToggles(
              pos: next.sell[SoldOnChannel.pos],
              qr: next.sell[SoldOnChannel.qr],
              online: next.sell[SoldOnChannel.online],
              delivery: saved.channels.delivery ?? true,
            ),
            explicitNulls: rate == null ? const {'min_margin'} : const {},
          )
        : null,
    put: put,
    clear: clear,
  );
}
