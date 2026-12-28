// The dashboard's sign-in words a refusal by what it is: a paused business,
// a network that blocks the server, or no connection (the dashboard has no
// offline sign-in), never "no permission" or the till's teller sentence.
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge_dashboard/rust_bridge_dashboard.dart';

class _Bridge implements MadarBridge {
  @override
  String tr({required String key}) => key;

  @override
  String? planRefusalWords({required String resource}) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final b = _Bridge();

  test('a missing right reads "not allowed"', () {
    expect(
      b.humanMessage(
        const MadarError.forbidden(resource: 'api', action: 'Forbidden'),
      ),
      'err.not_allowed',
    );
  });

  test('a paused business says it is paused', () {
    expect(
      b.humanMessage(
        const MadarError.forbidden(
          resource: 'ORG_SUSPENDED',
          action: 'This organization is suspended.',
        ),
      ),
      'login.org_suspended',
    );
  });

  test('a network block reads as one', () {
    expect(
      b.humanMessage(
        const MadarError.offline(
          detail:
              'blocked before reaching the Madar server (403 without a Madar answer)',
        ),
      ),
      'err.blocked_upstream',
    );
  });

  test('no connection says it needs a connection', () {
    expect(
      b.humanMessage(const MadarError.offline(detail: 'connection refused')),
      'err.needs_connection',
    );
  });
}
