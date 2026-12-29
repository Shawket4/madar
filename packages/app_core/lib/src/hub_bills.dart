import 'package:app_core/src/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Every bill someone in the shop is charging, or whose payment has to be
/// looked at, by the ticket's id and by the bill's own key (a bill opened
/// here and not yet at the server goes by that). Always empty in a shop with
/// no main device. The core says which and in which words.
final hubBillsProvider = Provider<Map<String, HubBillView>>((ref) {
  ref.watch(ticketTickProvider);
  final bills = ref.watch(bridgeProvider).hubBills();
  if (bills.isEmpty) return const {};
  return {
    for (final b in bills) ...{b.billKey: b, b.ticketId: b},
  };
});
