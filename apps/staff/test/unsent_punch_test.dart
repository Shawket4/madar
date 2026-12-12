// Staff review r2 S2: a punch the server keeps failing is never dropped and
// never silent. After about an hour the core names it, with its time; the
// person reads it on Home (tap: try again) and the top-bar pill turns red,
// "Not sent", until it lands.
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:staff_core/staff_core.dart';

import 'support.dart';

void main() {
  useCoreWords();
  setUpAll(initializeDateFormatting);

  const words =
      "Your clock-out at 03:02 PM hasn't reached the server yet. "
      'The phone keeps trying; tell your manager if it goes on.';

  testWidgets('a punch not sent for an hour is named on Home and in the pill', (
    t,
  ) async {
    final c = await pumpApp(
      t,
      lang: 'en',
      who: 'e1',
      core: (core) => core.edit = (v) {
        v['queued'] = 1;
        v['queued_punches'] = 1;
        v['unsent'] = [words];
        v['stuck'] = [words];
      },
    );
    await frames(t);
    expect(c.read(dawamProvider).unsent, [words]);
    expect(find.text(words), findsOneWidget, reason: 'on Home');
    // The pill (its word may be in its semantics on a narrow phone).
    final pill = t.widget<MadarOutboxPill>(find.byType(MadarOutboxPill));
    expect((pill.state, pill.label), (OutboxState.stuck, 'Not sent'));
    final before = testCore.syncs;
    await t.tap(find.text(words));
    await frames(t);
    expect(testCore.syncs, greaterThan(before), reason: 'tap tries again');
    await finish(t);
  });

  testWidgets('queued punches that are only waiting say Queued', (t) async {
    await pumpApp(
      t,
      lang: 'en',
      who: 'e1',
      core: (core) => core.edit = (v) {
        v['queued'] = 1;
        v['queued_punches'] = 1;
      },
    );
    await frames(t);
    final pill = t.widget<MadarOutboxPill>(find.byType(MadarOutboxPill));
    expect((pill.state, pill.label), (OutboxState.queued, 'Queued'));
    await finish(t);
  });
}
