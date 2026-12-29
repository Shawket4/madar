import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The system's half of the branch hub on this device: its key storage, and
/// staying reachable. Sequencing only: the core decides what is needed
/// ([HubSetupView]) and does nothing at all where the branch has no hub.
abstract class HubHost {
  /// The secret kept, or null when there is none. Throws when the storage
  /// cannot be read, which is not the same.
  Future<String?> read();

  Future<void> write(String secret);

  /// Keep running and reachable with the screen off (Android).
  Future<void> keepAwake({required bool on});

  /// Keep the screen on (an iPad counts only while it is awake in front).
  Future<void> screenOn({required bool on});
}

/// The runner's own code, on `madar/hub_device`.
class HubChannel implements HubHost {
  const HubChannel();

  static const _channel = MethodChannel('madar/hub_device');

  @override
  Future<String?> read() => _channel.invokeMethod<String>('read');

  @override
  Future<void> write(String secret) => _channel.invokeMethod('write', secret);

  @override
  Future<void> keepAwake({required bool on}) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await _channel.invokeMethod<void>('keepAwake', on);
  }

  @override
  Future<void> screenOn({required bool on}) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    await _channel.invokeMethod<void>('screenOn', on);
  }
}

/// Does what [HubSetupView] asks of the app, each time something may have
/// changed (a start, a sign-in, coming back to the front). Safe to call often:
/// it only acts on a difference, and a failure is tried again on the next call.
class HubDevice {
  HubDevice({
    required HubSetupView Function() setup,
    required String Function() newSecret,
    required Future<void> Function(String secret) unlock,
    required Future<void> Function() unlockDesktop,
    HubHost host = const HubChannel(),
    bool? desktop,
  }) : _setup = setup,
       _newSecret = newSecret,
       _unlock = unlock,
       _unlockDesktop = unlockDesktop,
       _host = host,
       _desktop =
           desktop ??
           (defaultTargetPlatform == TargetPlatform.windows ||
               defaultTargetPlatform == TargetPlatform.linux);

  final HubSetupView Function() _setup;
  final String Function() _newSecret;
  final Future<void> Function(String secret) _unlock;
  final Future<void> Function() _unlockDesktop;
  final HubHost _host;

  /// Windows and Linux: the core keeps the secret itself.
  final bool _desktop;

  bool _awake = false;
  bool _screenOn = false;
  Future<void> _serial = Future<void>.value();

  Future<void> ensure() => _serial = _serial.then((_) => _ensure());

  Future<void> _ensure() async {
    try {
      final setup = _setup();
      if (setup.asked && setup.needsSecret) {
        await (_desktop ? _unlockDesktop() : _unlockHere());
      }
      if (_desktop) return;
      if (setup.keepAwake != _awake) {
        await _host.keepAwake(on: setup.keepAwake);
        _awake = setup.keepAwake;
      }
      if (setup.screenOn != _screenOn) {
        await _host.screenOn(on: setup.screenOn);
        _screenOn = setup.screenOn;
      }
    } on Object {
      // The next call tries again. Nothing is logged here: what failed may
      // have been holding the secret.
    }
  }

  Future<void> _unlockHere() async {
    var secret = await _host.read();
    if (secret == null) {
      // Only what the storage really gives back is used: a secret that did not
      // stick would make this a new device to the branch at every start.
      await _host.write(_newSecret());
      secret = await _host.read();
      if (secret == null) return;
    }
    await _unlock(secret);
  }
}
