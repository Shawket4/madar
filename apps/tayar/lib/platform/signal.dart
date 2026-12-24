import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/providers.dart';

/// Whether the phone has a network at all, as it tells it. A network is not yet
/// an answer: that is the core's to find out.
final networkProvider = StreamProvider<bool>(
  (_) => Connectivity().onConnectivityChanged.map(
    (all) => all.any((one) => one != ConnectivityResult.none),
  ),
);

/// Out of the basement: the words that wait go out, and the list is asked for,
/// without waiting for the next round. Watch it once, over the app.
final signalProvider = Provider<void>((ref) {
  ref.listen(networkProvider, (before, now) {
    if (before?.value == false && now.value == true) {
      unawaited(ref.read(pictureProvider.notifier).refresh());
    }
  });
});
