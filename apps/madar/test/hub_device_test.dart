import 'package:flutter_test/flutter_test.dart';
import 'package:madar/app/hub_device.dart';
import 'package:rust_bridge/rust_bridge.dart';

HubSetupView _view({
  bool asked = true,
  bool needsSecret = false,
  bool keepAwake = false,
  bool screenOn = false,
}) => HubSetupView(
  asked: asked,
  isOn: keepAwake || screenOn,
  needsSecret: needsSecret,
  keyListed: !needsSecret,
  keepAwake: keepAwake,
  screenOn: screenOn,
  links: 0,
);

class _Host implements HubHost {
  String? kept;
  bool broken = false;
  bool forgets = false;
  final calls = <String>[];

  @override
  Future<String?> read() async {
    calls.add('read');
    if (broken) throw StateError('locked');
    return kept;
  }

  @override
  Future<void> write(String secret) async {
    calls.add('write');
    if (!forgets) kept = secret;
  }

  @override
  Future<void> keepAwake({required bool on}) async => calls.add('awake $on');

  @override
  Future<void> screenOn({required bool on}) async => calls.add('screen $on');
}

void main() {
  late _Host host;
  late HubSetupView view;
  late List<String> unlocked;
  var made = 0;
  HubDevice device({bool desktop = false}) => HubDevice(
    setup: () => view,
    newSecret: () => 'secret-${++made}',
    unlock: (s) async => unlocked.add(s),
    unlockDesktop: () async => unlocked.add('desktop'),
    host: host,
    desktop: desktop,
  );

  setUp(() {
    host = _Host();
    unlocked = [];
    made = 0;
  });

  test('a branch with no hub touches nothing', () async {
    view = _view(asked: false);
    final d = device();
    await d.ensure();
    await d.ensure();
    expect(host.calls, isEmpty);
    expect(unlocked, isEmpty);
  });

  test('the first secret is stored, read back and used; then reused', () async {
    view = _view(needsSecret: true);
    await device().ensure();
    await device().ensure();
    expect(unlocked, ['secret-1', 'secret-1']);
    expect(host.calls, ['read', 'write', 'read', 'read']);
  });

  test('a storage that cannot be read never loses the secret', () async {
    view = _view(needsSecret: true);
    host
      ..kept = 'good'
      ..broken = true;
    final d = device();
    await d.ensure();
    expect(unlocked, isEmpty);
    expect(host.kept, 'good');
    host.broken = false;
    await d.ensure();
    expect(unlocked, ['good']);
  });

  test('a secret that does not stick is not used', () async {
    view = _view(needsSecret: true);
    host.forgets = true;
    await device().ensure();
    expect(unlocked, isEmpty);
  });

  test('Windows and Linux leave it to the core', () async {
    view = _view(needsSecret: true, keepAwake: true);
    await device(desktop: true).ensure();
    expect(unlocked, ['desktop']);
    expect(host.calls, isEmpty);
  });

  test('the service follows the switch, once each way', () async {
    final d = device();
    view = _view(keepAwake: true);
    await d.ensure();
    await d.ensure();
    view = _view(asked: false);
    await d.ensure();
    expect(host.calls, ['awake true', 'awake false']);
    view = _view(screenOn: true);
    await d.ensure();
    expect(host.calls.last, 'screen true');
  });
}
