// A USB-serial receipt printer at 9600 baud, the speed used when none is set:
// a receipt takes minutes, and one that came out is never a failed print.

import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// 200 mm of paper, 72 bytes a dot row: two minutes on the wire.
const int _bytes = 72 * 1600;

class _Fake implements MadarBridge {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (invocation.memberName == #renderReceipt) {
      return Future.value(Uint8List(_bytes));
    }
    return fakeCanInvocation(invocation, () => null);
  }
}

class _Receipt implements ReceiptView {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The wire: 10 bits a byte, or a call that never returns.
class _Serial implements UsbPrinterBackend {
  _Serial({this.hangs = false});

  final bool hangs;

  @override
  Future<void> send(String id, Uint8List bytes, {int? baud}) => hangs
      ? Completer<void>().future
      : Future<void>.delayed(
          Duration(milliseconds: bytes.length * 10 * 1000 ~/ 9600),
        );

  @override
  Future<List<UsbPrinterInfo>> list() async => const [];

  @override
  Future<bool> requestPermission(String id) async => true;
}

class _Usb extends PrinterService {
  _Usb(super._bridge, this.wire);

  final _Serial wire;

  @override
  PrinterTransport? activeTransport() => UsbPrinterTransport(wire, id: 'usb1');
}

void main() {
  for (final hangs in [false, true]) {
    testWidgets(
      hangs
          ? 'a USB call that never returns still ends as failed'
          : 'a long receipt at 9600 baud is printed, not failed',
      (tester) async {
        final bridge = _Fake();
        PrintState? said;
        unawaited(
          printReceiptView(
            bridge,
            _Usb(bridge, _Serial(hangs: hangs)),
            _Receipt(),
            kickDrawer: false,
          ).then((s) => said = s),
        );
        await tester.pump(const Duration(seconds: 60));
        expect(said, isNull, reason: 'still on the wire');
        await tester.pump(const Duration(seconds: 180));
        expect(said, hangs ? PrintState.failed : PrintState.printed);
      },
    );
  }
}
