// The dose editor's pure half (the web's features/menu/groups/dose.ts): the
// rule's form, the checks the server makes said before the request, the exact
// bodies and how an amount reads.

import 'package:dashboard_api/dashboard_api.dart' show DoseStop, GroupAmount;
import 'package:dashboard_catalog_menu/src/groups/dose_model.dart';
import 'package:flutter_test/flutter_test.dart';

const _m = DoseMessages(
  required: 'required',
  whole: 'whole',
  oneDecimal: 'oneDecimal',
  minAtLeastZero: 'minAtLeastZero',
  maxAtLeastMin: 'maxAtLeastMin',
  maxTooLarge: 'maxTooLarge',
  stepAboveZero: 'stepAboveZero',
  defaultInRange: 'defaultInRange',
  unitTooLong: 'unitTooLong',
  swaps: 'swaps',
);

DoseDraft _draft({
  bool on = true,
  int decimals = 0,
  String min = '0',
  String max = '20',
  String step = '1',
  String start = '16',
  String unit = 'g',
}) => DoseDraft(
  on: on,
  decimals: decimals,
  min: min,
  max: max,
  step: step,
  start: start,
  unit: unit,
);

Map<String, String> _check(DoseDraft d, {bool swaps = false}) =>
    validateDose(d, _m, swaps: swaps);

void main() {
  test('off, the rule asks nothing', () {
    expect(_check(_draft(on: false, max: '', start: 'x')), isEmpty);
  });

  test('a rule that holds together may be saved', () {
    expect(_check(_draft()), isEmpty);
    expect(
      _check(_draft(decimals: 1, max: '20.5', step: '0.5', start: '17.5')),
      isEmpty,
    );
  });

  test('every number is needed, and is a number', () {
    final e = _check(_draft(min: '', max: ' ', step: 'x', start: ''));
    expect(e, {
      DoseField.min: 'required',
      DoseField.max: 'required',
      DoseField.step: 'required',
      DoseField.start: 'required',
    });
  });

  test('no more decimal places than the rule allows', () {
    expect(_check(_draft(start: '17.5')), {DoseField.start: 'whole'});
    expect(_check(_draft(decimals: 1, start: '17.55')), {
      DoseField.start: 'oneDecimal',
    });
  });

  test('the range, the step and the start, as the server checks them', () {
    expect(_check(_draft(min: '-1')), {DoseField.min: 'minAtLeastZero'});
    expect(_check(_draft(min: '8', max: '4', start: '8')), {
      DoseField.max: 'maxAtLeastMin',
    });
    expect(_check(_draft(max: '100001')), {DoseField.max: 'maxTooLarge'});
    expect(_check(_draft(step: '0')), {DoseField.step: 'stepAboveZero'});
    expect(_check(_draft(start: '21')), {DoseField.start: 'defaultInRange'});
    expect(_check(_draft(unit: 'thirteen chars')), {
      DoseField.unit: 'unitTooLong',
    });
  });

  test('a swap group cannot be a dose', () {
    expect(_check(_draft(), swaps: true), {DoseField.on: 'swaps'});
    expect(_check(_draft(on: false), swaps: true), isEmpty);
  });

  test('the body is the rule in real numbers, the unit tidied', () {
    final body = doseBody(
      _draft(decimals: 1, max: '20', step: '0.5', start: '17.5', unit: ' g '),
    );
    expect(body.toJson(), {
      'decimals': 1,
      'default': 17.5,
      'max': 20.0,
      'min': 0.0,
      'step': 0.5,
      'unit': 'g',
      // This editor shows these three, so they always go (`""` = no
      // Arabic word, which clears a stored one).
      'unit_ar': '',
      'optional': false,
      'stops': <Object?>[],
    });
    expect(doseBody(_draft(unit: '  ')).toJson().containsKey('unit'), isFalse);
  });

  test('a stored rule seeds the form and reads back the same', () {
    const stored = GroupAmount(default_: 16, max: 20, unit: 'g');
    final d = doseDraftOf(stored);
    expect(
      (d.on, d.decimals, d.min, d.max, d.step, d.start, d.unit),
      (true, 0, '0', '20', '1', '16', 'g'),
    );
    expect(sameRule(stored, doseBody(d)), isTrue);
    expect(sameRule(stored, doseBody(d..max = '21')), isFalse);
    expect(doseDraftOf(null).on, isFalse);
    // One decimal: the numbers show their place.
    const tenth = GroupAmount(default_: 17.5, max: 20, step: 0.5, decimals: 1);
    expect(doseDraftOf(tenth).start, '17.5');
    expect(doseDraftOf(tenth).max, '20.0');
  });

  test('an amount reads at the rule\'s precision', () {
    String plain(num n, int places) => n.toStringAsFixed(places);
    expect(
      doseRange(const GroupAmount(default_: 16, max: 20, unit: 'g'), plain),
      '0–20 g',
    );
    expect(
      doseRange(
        const GroupAmount(default_: 16, max: 20, min: 7.5, decimals: 1),
        plain,
      ),
      '7.5–20.0',
    );
  });

  test('a dose sells one live option', () {
    expect(doseOptionState([]), DoseOptions.none);
    expect(doseOptionState([false]), DoseOptions.none);
    expect(doseOptionState([true, false]), DoseOptions.one);
    expect(doseOptionState([true, true]), DoseOptions.many);
  });

  group('where the dial starts for each size', () {
    const rule = GroupAmount(default_: 16, max: 20, min: 8, unit: 'g');
    const m = BySizeMessages(
      required: 'required',
      whole: 'whole',
      oneDecimal: 'oneDecimal',
      range: 'range',
    );

    test('an empty size is the default and is left out of the body', () {
      final rows = [('Small', '14'), ('Large', ' '), ('Jumbo', '20')];
      expect(validateBySize(rule, rows, m), isEmpty);
      expect(bySizeBody(rows).toJson(), {
        'by_size': {'Small': 14.0, 'Jumbo': 20.0},
      });
    });

    test('outside the range, off the precision, not a number', () {
      final rows = [('S', '4'), ('M', '14.5'), ('L', 'x'), ('XL', '21')];
      expect(validateBySize(rule, rows, m), {
        0: 'range',
        1: 'whole',
        2: 'required',
        3: 'range',
      });
      const tenth = GroupAmount(default_: 16, max: 20, decimals: 1);
      expect(validateBySize(tenth, [('S', '14.55'), ('M', '14.5')], m), {
        0: 'oneDecimal',
      });
    });

    group('the most a size may be dialled to', () {
      const most = BySizeMessages(
        required: 'required',
        whole: 'whole',
        oneDecimal: 'oneDecimal',
        range: 'range',
        startAboveMost: 'above',
      );

      test('an empty most is the group max and is left out; sent, the map '
          'is always there', () {
        final rows = [('Single', '14'), ('Double', '')];
        expect(validateBySize(rule, rows, most, most: ['15', ' ']), isEmpty);
        expect(validateMostBySize(rule, rows, ['15', ' '], most), isEmpty);
        expect(bySizeBody(rows, most: ['15', ' ']).toJson(), {
          'by_size': {'Single': 14.0},
          'max_by_size': {'Single': 15.0},
        });
        expect(bySizeBody(rows, most: ['', '']).toJson(), {
          'by_size': {'Single': 14.0},
          'max_by_size': <String, Object?>{},
        });
        // Without it the body says nothing of the ceilings (they stay).
        expect(bySizeBody(rows).toJson(), {
          'by_size': {'Single': 14.0},
        });
      });

      test('a most with no start of its own; a start equal to the most', () {
        final rows = [('Single', ''), ('Double', '18')];
        // Single starts at the default (16), which 16 allows.
        expect(validateBySize(rule, rows, most, most: ['16', '18']), isEmpty);
        expect(validateMostBySize(rule, rows, ['16', '18'], most), isEmpty);
      });

      test('outside the range, off the precision, not a number', () {
        final rows = [('S', ''), ('M', ''), ('L', ''), ('XL', '')];
        final typed = ['4', '17.5', 'x', '21'];
        expect(validateMostBySize(rule, rows, typed, most), {
          0: 'range',
          1: 'whole',
          2: 'required',
          3: 'range',
        });
        expect(validateBySize(rule, rows, most, most: typed), isEmpty);
      });

      test('a start above the most: on the start when the size has one, '
          'else on the most', () {
        final rows = [('Single', '18'), ('Double', '')];
        final typed = ['15', '12'];
        expect(validateBySize(rule, rows, most, most: typed), {0: 'above'});
        expect(validateMostBySize(rule, rows, typed, most), {1: 'above'});
        // A number that does not hold on its own says only that.
        expect(validateBySize(rule, [('Single', '21')], most, most: ['15']), {
          0: 'range',
        });
        expect(
          validateMostBySize(rule, [('Single', '21')], ['15'], most),
          isEmpty,
        );
      });
    });
  });

  group('named stops', () {
    const sm = StopMessages(
      required: 'required',
      name: 'name',
      tooLong: 'tooLong',
      range: 'range',
      step: 'step',
      duplicate: 'duplicate',
      tooMany: 'tooMany',
    );
    // The sugar dial: 0 to 4 tsp in halves.
    const sugar = GroupAmount(
      min: 0,
      max: 4,
      step: 0.5,
      default_: 0,
      decimals: 1,
      unit: 'tsp',
    );
    StopDraft st(String label, String amount, {String ar = ''}) =>
        StopDraft(label: label, labelAr: ar, amount: amount);

    test('the dial in ticks, and what it can rest on (dose::fits)', () {
      final dial = dialOf(sugar);
      expect((dial.decimals, dial.min, dial.max, dial.step), (1, 0, 40, 5));
      expect(dialFits(dial, 0), isTrue);
      expect(dialFits(dial, 5), isTrue);
      expect(dialFits(dial, 40), isTrue);
      expect(dialFits(dial, 7), isFalse, reason: 'off the step');
      expect(dialFits(dial, 45), isFalse, reason: 'above the most');
      // The step counts from the least: 1 to 9 in twos rests on 3, not 2.
      final odd = dialOf(
        const GroupAmount(min: 1, max: 9, step: 2, default_: 1),
      );
      expect((dialFits(odd, 3), dialFits(odd, 2)), (true, false));
      expect(exactTicks(1, 0.5), 5);
      expect(exactTicks(1, 0.25), isNull);
      expect(exactTicks(0, 17.5), isNull);
    });

    test('the same refusals as the server (stops_problem), field by field', () {
      final dial = dialOf(sugar);
      expect(
        validateStops(dial, [
          st('Sada', '0'),
          st('Mazboot', '1', ar: 'مظبوط'),
        ], sm),
        isEmpty,
      );
      // The backend's own cases (dose.rs `stops_are_tidied_checked…`).
      expect(validateStops(dial, [st('Too much', '4.5')], sm), {
        StopField.amount(0): 'range',
      });
      expect(validateStops(dial, [st('Off the step', '0.7')], sm), {
        StopField.amount(0): 'step',
      });
      expect(validateStops(dial, [st('Finer than the dial', '0.25')], sm), {
        StopField.amount(0): 'step',
      });
      expect(validateStops(dial, [st('  ', '1')], sm), {
        StopField.label(0): 'name',
      });
      expect(validateStops(dial, [st('A', '1'), st('B', '1.0')], sm), {
        StopField.amount(1): 'duplicate',
      });
      expect(validateStops(dial, [st('A', '')], sm), {
        StopField.amount(0): 'required',
      });
      final long = 'x' * 41;
      expect(validateStops(dial, [st(long, '1', ar: long)], sm), {
        StopField.label(0): 'tooLong',
        StopField.labelAr(0): 'tooLong',
      });
      // 40 characters, Arabic ones counted as one each, are fine.
      expect(validateStops(dial, [st('x' * 40, '1', ar: 'ز' * 40)], sm), {});
      final thirteen = [
        for (var i = 0; i < 13; i++) st('S$i', (i * 0.5).toStringAsFixed(1)),
      ];
      expect(
        validateStops(
          dialOf(
            const GroupAmount(
              min: 0,
              max: 10,
              step: 0.5,
              default_: 0,
              decimals: 1,
            ),
          ),
          thirteen,
          sm,
        ),
        {StopField.list: 'tooMany'},
      );
      // No dial yet (the rule's own numbers are wrong): names and numbers
      // only.
      expect(validateStops(null, [st('', '99')], sm), {
        StopField.label(0): 'name',
      });
    });

    test('the body: names trimmed, a blank Arabic name left out, least '
        'first', () {
      final body = stopsBody([
        st(' Mazboot ', '1', ar: ' مظبوط '),
        st('Sada', '0', ar: '   '),
      ]);
      expect(
        [for (final s in body) s.toJson()],
        [
          {'amount': 0.0, 'label': 'Sada'},
          {'amount': 1.0, 'label': 'Mazboot', 'label_ar': 'مظبوط'},
        ],
      );
    });

    test(
      'a stored rule seeds optional and its stops; a change is a change',
      () {
        const stored = GroupAmount(
          min: 0,
          max: 4,
          step: 0.5,
          default_: 0,
          decimals: 1,
          unit: 'tsp',
          optional: true,
          stops: [
            DoseStop(label: 'Mazboot', labelAr: 'مظبوط', amount: 1),
            DoseStop(label: 'Sada', amount: 0),
          ],
        );
        final d = doseDraftOf(stored);
        expect(d.optional, isTrue);
        expect(
          [for (final s in d.stops) (s.label, s.labelAr, s.amount)],
          [('Sada', '', '0.0'), ('Mazboot', 'مظبوط', '1.0')],
          reason: 'least first, at the dial\'s decimals',
        );
        expect(sameRule(stored, doseBody(d)), isTrue, reason: 'any order');
        expect(
          sameRule(stored, doseBody(doseDraftOf(stored)..optional = false)),
          isFalse,
        );
        final renamed = doseDraftOf(stored);
        renamed.stops = [
          renamed.stops[0].copyWith(label: 'Plain'),
          renamed.stops[1],
        ];
        expect(sameRule(stored, doseBody(renamed)), isFalse);
        // A rule stored before stops existed says the same as none.
        const old = GroupAmount(default_: 16, max: 20);
        expect(sameRule(old, doseBody(doseDraftOf(old))), isTrue);
      },
    );

    test('the preset fills the whole form; it opens above zero only if '
        'someone moves it', () {
      final d = _draft();
      applyPreset(
        d,
        const GroupAmount(
          min: 0,
          max: 4,
          step: 0.5,
          default_: 0,
          decimals: 1,
          unit: 'tsp',
          unitAr: 'معلقة',
          optional: true,
          stops: [
            DoseStop(label: 'Sada', labelAr: 'سادة', amount: 0),
            DoseStop(label: 'Ala el-riha', labelAr: 'ع الريحة', amount: 0.5),
            DoseStop(label: 'Mazboot', labelAr: 'مظبوط', amount: 1),
            DoseStop(label: 'Ziyada', labelAr: 'زيادة', amount: 2),
          ],
        ),
      );
      expect(
        (d.on, d.decimals, d.min, d.max, d.step, d.start, d.unit, d.optional),
        (true, 1, '0.0', '4.0', '0.5', '0.0', 'tsp', true),
      );
      expect(d.unitAr, 'معلقة');
      expect([for (final s in d.stops) s.amount], ['0.0', '0.5', '1.0', '2.0']);
      expect(optionalOpensAboveZero(d), isFalse);
      expect(optionalOpensAboveZero(d..start = '1.0'), isTrue);
      expect(optionalOpensAboveZero(d..optional = false), isFalse);
      // The form's dial, once its numbers hold together.
      expect(dialOfDraft(d..start = '0')!.max, 40);
      expect(dialOfDraft(d..max = ''), isNull);
    });

    test('where a list comes from, and a stop read in each language', () {
      expect(stopsSourceKey('drink'), 'menu.dose.stops.fromDrink');
      expect(stopsSourceKey('branch'), 'menu.dose.stops.fromBranch');
      expect(stopsSourceKey('organisation'), 'menu.dose.stops.fromOrg');
      expect(stopsSourceKey('none'), 'menu.dose.stops.none');
      String text(num n, int places) => n.toStringAsFixed(places);
      const mazboot = DoseStop(label: 'Mazboot', labelAr: 'مظبوط', amount: 1);
      expect(
        stopText(mazboot, sugar, text, 'en'),
        'Mazboot · \u20661.0 tsp\u2069',
      );
      expect(
        stopText(mazboot, sugar, text, 'ar'),
        'مظبوط · \u20661.0 tsp\u2069',
      );
      const plain = DoseStop(label: 'Sada', amount: 0);
      expect(stopText(plain, sugar, text, 'ar'), 'Sada · \u20660.0 tsp\u2069');
      // With the unit's Arabic word, Arabic reads it right to left (only the
      // number kept whole); every other language reads the unit word.
      const arabic = GroupAmount(
        min: 0,
        max: 4,
        step: 0.5,
        default_: 0,
        decimals: 1,
        unit: 'tsp',
        unitAr: 'معلقة',
      );
      expect(
        stopText(mazboot, arabic, text, 'ar'),
        'مظبوط · \u20661.0\u2069 معلقة',
      );
      expect(
        stopText(mazboot, arabic, text, 'en'),
        'Mazboot · \u20661.0 tsp\u2069',
      );
    });
  });

  group('the unit in Arabic', () {
    const stored = GroupAmount(
      min: 0,
      max: 4,
      step: 0.5,
      default_: 0,
      decimals: 1,
      unit: 'tsp',
      unitAr: 'معلقة',
    );

    test('read in a language as dose::unit_in reads it', () {
      expect(unitIn('tsp', 'معلقة', 'ar'), 'معلقة');
      expect(unitIn('tsp', 'معلقة', 'en'), 'tsp');
      expect(unitIn(' tsp ', '  ', 'ar'), 'tsp', reason: 'none: the unit');
      expect(unitIn('', 'معلقة', 'ar'), 'معلقة');
      expect(unitIn('', 'معلقة', 'en'), '');
      expect(ruleUnitIn(stored, 'ar'), 'معلقة');
      expect(ruleUnitIn(const GroupAmount(default_: 0, max: 4), 'ar'), '');
    });

    test('a stored word seeds the form; the body sends it trimmed, and '
        '"" when empty', () {
      final d = doseDraftOf(stored);
      expect(d.unitAr, 'معلقة');
      expect(doseBody(d).toJson()['unit_ar'], 'معلقة');
      expect(doseBody(d..unitAr = '  ملعقة ').toJson()['unit_ar'], 'ملعقة');
      expect(doseBody(d..unitAr = '   ').toJson()['unit_ar'], '');
      // A rule stored without one opens empty and still sends "".
      expect(doseDraftOf(const GroupAmount(default_: 0, max: 4)).unitAr, '');
      expect(_draft().unitAr, '');
      expect(doseBody(_draft()).toJson()['unit_ar'], '');
    });

    test('a change of the word is a change; none stored equals empty', () {
      expect(sameRule(stored, doseBody(doseDraftOf(stored))), isTrue);
      expect(
        sameRule(stored, doseBody(doseDraftOf(stored)..unitAr = 'م')),
        isFalse,
      );
      expect(
        sameRule(stored, doseBody(doseDraftOf(stored)..unitAr = '')),
        isFalse,
        reason: 'clearing it is a save',
      );
      const none = GroupAmount(default_: 16, max: 20, unit: 'g');
      expect(sameRule(none, doseBody(doseDraftOf(none))), isTrue);
    });

    test('12 characters at most, like the unit; the dial still holds', () {
      final long = _draft()..unitAr = 'ثلاثة عشر حرف';
      expect(_check(long), {DoseField.unitAr: 'unitTooLong'});
      expect(_check(_draft()..unitAr = ' اثنا عشر حرف '), isEmpty);
      // A word too long never hides the dial the stops are checked against.
      expect(dialOfDraft(long), isNotNull);
    });
  });

  group('a server from before named stops (review S1)', () {
    test('a stored rule says it itself: this server always answers stops', () {
      const newer = GroupAmount(default_: 0, max: 4, stops: []);
      const older = GroupAmount(default_: 0, max: 4);
      expect(serverNamesStops(newer, presetsRead: false), isTrue);
      expect(serverNamesStops(older, presetsRead: true), isFalse);
    });

    test('not a dose yet: only once GET /dose-presets has answered', () {
      expect(serverNamesStops(null, presetsRead: true), isTrue);
      expect(
        serverNamesStops(null, presetsRead: false),
        isFalse,
        reason: 'a 404, a failure, or not answered yet',
      );
    });

    test('its body leaves out the Arabic word, optional and the stops', () {
      final d = _draft()
        ..unitAr = 'جم'
        ..optional = true
        ..stops = [StopDraft(label: 'Half', amount: '10')];
      expect(doseBody(d, namedStops: false).toJson(), {
        'decimals': 0,
        'default': 16.0,
        'max': 20.0,
        'min': 0.0,
        'step': 1.0,
        'unit': 'g',
      });
      // What that server answers back (none of them) is the same rule: an
      // unchanged form writes nothing.
      const stored = GroupAmount(
        min: 0,
        max: 20,
        step: 1,
        default_: 16,
        decimals: 0,
        unit: 'g',
      );
      expect(
        sameRule(stored, doseBody(doseDraftOf(stored), namedStops: false)),
        isTrue,
      );
      expect(doseBody(d).toJson(), containsPair('optional', true));
    });
  });
}
