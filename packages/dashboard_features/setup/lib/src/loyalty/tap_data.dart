/// "Tap to identify" (NFC stands) on Settings › Loyalty: the card's reads and
/// its vocabulary (the web's `features/rewards/tap/{use-tap,util}.ts`).
///
/// A stand is one printed tag at a counter. Its address is what the tag holds
/// and what its printed code holds; it belongs to a BRANCH, so the card has
/// nothing to read in "All branches".
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../qr/qr_output.dart';
import '../qr/qr_providers.dart' show kQrCodeStaleTime;

/// The query-key paths (the web's Orval keys start with the path).
abstract final class TapPaths {
  static const String settings = '/loyalty/taps/settings';
}

/// The till picker's value for "every till at the branch" (`device_id: null`
/// on the wire).
const String kEveryTill = 'all';

/// The server's rule for a stand's name (`clean_name`): 1 to 60 characters.
const int kStandNameMax = 60;

/// [raw] as the server would keep it, or null when it would refuse it.
String? cleanStandName(String raw) {
  final name = raw.trim();
  return name.isEmpty || name.runes.length > kStandNameMax ? null : name;
}

/// One till a stand may ring.
typedef TillOption = ({String id, String label});

/// The tills a stand may ring: the branch's live POS installs (the server
/// refuses anything else, `LOYALTY_TAP_TILL_INVALID`), named by code and by
/// label where they have one.
List<TillOption> tillOptions(Iterable<Device>? devices) => [
  for (final d in devices ?? const <Device>[])
    if (d.kind == DeviceKind.pos && d.retiredAt == null)
      (
        id: d.id,
        label: (d.label?.trim().isEmpty ?? true)
            ? d.code
            : '${d.code} · ${d.label!.trim()}',
      ),
];

/// `GET /loyalty/taps/settings?branch_id=` (useGetLoyaltyTapSettings).
///
/// A notifier, so each write's answer (always the branch's whole settings)
/// replaces the cached read as the web's `setQueryData` does: nothing is
/// refetched after a write.
class TapSettingsNotifier extends AsyncNotifier<TapSettings> {
  TapSettingsNotifier(this.branchId);

  final String branchId;

  @override
  Future<TapSettings> build() {
    ref
      ..webCache()
      ..watch(realtimeEpochProvider(TapPaths.settings));
    return ref
        .watch(apiProvider)
        .loyalty
        .getLoyaltyTapSettings(branchId: branchId);
  }

  /// The settings a write answered with.
  void write(TapSettings settings) => state = AsyncData(settings);
}

final tapSettingsProvider = AsyncNotifierProvider.autoDispose
    .family<TapSettingsNotifier, TapSettings, String>(TapSettingsNotifier.new);

/// One stand's code: the stand, its address (a new address is a new code)
/// and how it comes out.
typedef TapQrKey = ({String standId, String url, QrRenderParams params});

/// `GET /loyalty/taps/stands/{id}/qr` with the render query. Asked for only
/// when someone presses (or rests on) "Printable code"; never stale, never
/// retried, like every other code.
final tapStandQrProvider = FutureProvider.autoDispose
    .family<QrResponse, TapQrKey>((ref, k) {
      ref.webCache(staleTime: kQrCodeStaleTime);
      final p = k.params;
      return ref
          .watch(apiProvider)
          .loyalty
          .loyaltyTapStandQr(
            id: k.standId,
            card: p.card,
            dpi: p.dpi,
            unbranded: p.unbranded,
            centreLogo: p.centreLogo,
          );
    }, retry: (_, _) => null);

/// What the route's prefetch warms for [branchId]: the card's own read, with
/// its own key, and only for who would see the card (the web's
/// `/rewards/programme` case). Never a stand's code.
final tapSettingsWarmProvider = FutureProvider.autoDispose.family<void, String>(
  (ref, branchId) async {
    if (!ref.read(authzProvider).can(Cap.loyaltyTapManage)) return;
    await ref.watch(tapSettingsProvider(branchId).future);
  },
);
