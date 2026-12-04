// The dose editor's pure half (the web's features/menu/groups/dose.ts): the
// rule's form, the checks the server makes said before the request, the exact
// bodies and how an amount reads.

import 'package:dashboard_api/dashboard_api.dart' show GroupAmount;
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
}
