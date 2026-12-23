// The admin area's tables name their columns whole on a 1440 screen.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

void main() {
  for (final (path, persona, column) in const [
    ('/people', Persona.owner, 'staff.baseSalary'),
    ('/orgs', Persona.platform, 'orgs.customBranding'),
  ]) {
    for (final lang in ['en', 'ar']) {
      testWidgets('$path $lang', (tester) async {
        final h = await pumpAdmin(tester, path, persona: persona, locale: lang);
        final table = find.byWidgetPredicate((w) => w is DashDataTable);
        expect(table, findsOneWidget);
        final cut = [
          for (final p in tester.renderObjectList<RenderParagraph>(
            find.descendant(of: table, matching: find.byType(RichText)),
          ))
            if (p.didExceedMaxLines) p.text.toPlainText(),
        ];
        final header = h.t(column);
        expect(
          find.descendant(
            of: table,
            matching: find.textContaining(
              RegExp(RegExp.escape(header), caseSensitive: false),
            ),
          ),
          findsWidgets,
        );
        expect(
          cut.map((s) => s.toLowerCase()),
          isNot(contains(contains(header.toLowerCase()))),
        );
        expect(tester.takeException(), isNull);
        await h.shot('headers${path.replaceAll('/', '-')}');
      });
    }
  }
}
