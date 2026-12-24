import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

// The edition delivers nothing, so nobody orders by phone: a cart is never a
// caller's. Only what the Sell screen, its cart and the customers name is here.

final phoneDraftProvider = NotifierProvider<PhoneDraftNotifier, PhoneDraft?>(
  PhoneDraftNotifier.new,
);

class PhoneDraftNotifier extends Notifier<PhoneDraft?> {
  @override
  PhoneDraft? build() => null;
  Future<void> save() async {}
  Future<void> remove() async {}
}

class PhoneOrderState {
  const PhoneOrderState();
  bool get placing => false;
}

final phoneOrderProvider =
    NotifierProvider<PhoneOrderNotifier, PhoneOrderState>(
      PhoneOrderNotifier.new,
    );

class PhoneOrderNotifier extends Notifier<PhoneOrderState> {
  @override
  PhoneOrderState build() => const PhoneOrderState();
  Future<void> settled() async {}
}

class PhoneTile extends StatelessWidget {
  const PhoneTile({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class CallerLine extends StatelessWidget {
  const CallerLine({required this.onTap, super.key});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

Future<void> showPhoneOrderForm(
  BuildContext context, {
  bool newCall = false,
}) async {}
