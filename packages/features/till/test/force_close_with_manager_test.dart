// Closing somebody else's till in a shop with a main device: a person with no
// right to it asks a manager's PIN from the same screen. In every other shop
// they are not offered it, as always.

import 'package:feature_till/src/till_providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _mona = ApprovalView(
  id: 'ap-1',
  capability: 'till.force_close',
  approverId: 'm1',
  approverName: 'Mona',
);

class _Fake implements MadarBridge {
  _Fake({required this.hub});

  final bool hub;
  final List<String> calls = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #hubStatus:
        return HubStatusView(isOn: hub, here: false, ready: hub, problem: '');
      case #can:
        return false;
      case #canAskManager:
        return true;
      case #tr:
        return a[#key];
      case #forceCloseTill:
        calls.add('alone');
        return Future<void>.error(
          const MadarError.forbidden(resource: 'approval', action: 'Why'),
        );
      case #forceCloseTillApproved:
        calls.add((a[#approval] as ApprovalView?)?.approverName ?? 'nobody');
        return Future<void>.value();
      case #branchOpenTills:
        return Future<List<BranchOpenTillView>>.value(const []);
    }
    return null;
  }
}

void main() {
  test('offered to someone with no right to it only where a main device can '
      'check the PIN', () {
    expect(mayForceClose(_Fake(hub: false)), isFalse);
    expect(mayForceClose(_Fake(hub: true)), isTrue);
  });

  test('refused, asked, closed with the manager on it', () async {
    final fake = _Fake(hub: true);
    final why = <String>[];
    final done = await forceCloseAsking(fake, 't-9', 'left open', (w) async {
      why.add(w);
      return _mona;
    });
    expect(done, isTrue);
    expect(why, ['Why']);
    expect(fake.calls, ['alone', 'Mona']);
  });

  test('nobody gave a PIN: nothing is closed', () async {
    final fake = _Fake(hub: true);
    final done = await forceCloseAsking(
      fake,
      't-9',
      'left open',
      (_) async => null,
    );
    expect(done, isFalse);
    expect(fake.calls, ['alone']);
  });

  test('with no one to ask it is refused as today', () async {
    await expectLater(
      forceCloseAsking(_Fake(hub: false), 't-9', 'left open', null),
      throwsA(isA<MadarError_Forbidden>()),
    );
  });
}
