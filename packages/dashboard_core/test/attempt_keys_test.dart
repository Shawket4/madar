// One idempotency key per act (FDASH-W2-11; the web's attempt-key.test.ts).
import 'package:dashboard_api/dashboard_api.dart' show ApiException;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a v4 uuid', () {
    expect(
      newAttemptKey(),
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
    expect(newAttemptKey(), isNot(newAttemptKey()));
  });

  test('the same act keeps its key; another act gets a new one; a success '
      'spends it', () {
    var n = 0;
    final keys = AttemptKeys(mint: () => 'k${++n}');
    final act = {'amount': 5000, 'note': 'float'};
    expect(keys.keyFor(act), 'k1');
    // Tried again (a lost answer, a second press): the same key.
    expect(keys.keyFor({'note': 'float', 'amount': 5000}), 'k1');
    // Another amount is another act.
    expect(keys.keyFor({'amount': 6000, 'note': 'float'}), 'k2');
    // Back to the first: its key, so the server finds it if it landed.
    expect(keys.keyFor(act), 'k1');
    keys.settle(act);
    expect(keys.keyFor(act), 'k3');
    keys.reset();
    expect(keys.keyFor({'amount': 6000, 'note': 'float'}), 'k4');
  });

  test('a save with no answer goes out again as it was; a refused one is '
      'made anew under its key; a success ends both', () async {
    var n = 0;
    var read = 10;
    final keys = AttemptKeys(mint: () => 'k${++n}');
    final sent = <String>[];
    Future<void> save([int? status]) =>
        keys.save('typed', () => '${keys.keyFor('typed')}:$read', (body) async {
          sent.add(body);
          if (status != null) {
            throw ApiException(status: status, code: 'X', message: 'x');
          }
        });

    await expectLater(save(0), throwsA(isA<ApiException>()));
    expect(keys.unanswered('typed'), isTrue);
    read = 4; // The page was read again.
    await expectLater(save(502), throwsA(isA<ApiException>()));
    await expectLater(save(422), throwsA(isA<ApiException>()));
    expect(keys.unanswered('typed'), isFalse);
    await save();
    await save();
    expect(sent, ['k1:10', 'k1:10', 'k1:10', 'k1:4', 'k2:4']);
  });
}
