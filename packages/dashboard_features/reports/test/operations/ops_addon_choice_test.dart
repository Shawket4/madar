// Release C.1 (C9): the add-on report by choice: the grouping key and label
// (a name-only row falls back to its type), the dose amount in English and
// Arabic, the choice-grouped order, the export's amount.
import 'package:dashboard_api/dashboard_api.dart' show AddonSalesRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_reports/src/operations/ops_addon_choice.dart';
import 'package:flutter_test/flutter_test.dart';

final Strings _strings = Strings({
  'en': {'menu.addonTypes.milk': 'Milk'},
  'ar': {'menu.addonTypes.milk': 'اللبن'},
});
final Translator _en = Translator(_strings, 'en');
final Translator _ar = Translator(_strings, 'ar');

AddonSalesRow _row({
  String id = 'o1',
  String name = 'Coffee',
  String type = 'milk',
  String? groupId,
  String? groupName,
  Map<String, Object?>? groupAr,
  int? ticks,
  int? decimals,
  String? unit,
  String? unitAr,
}) => AddonSalesRow(
  addonItemId: id,
  addonName: name,
  addonNameTranslations: const {'ar': 'بن'},
  addonType: type,
  quantitySold: 3,
  revenue: 900,
  groupId: groupId,
  groupName: groupName,
  groupNameTranslations: groupAr,
  doseTicks: ticks,
  doseDecimals: decimals,
  doseUnit: unit,
  doseUnitAr: unitAr,
);

final AddonSalesRow _dose = _row(
  groupId: 'g1',
  groupName: 'Coffee dose',
  groupAr: const {'ar': 'جرعة البن'},
  ticks: 12405,
  decimals: 1,
  unit: 'g',
  unitAr: 'جم',
);
final AddonSalesRow _plain = _row(id: 'o2', name: 'Oat Milk');

void main() {
  group('add-ons by choice', () {
    test('groups by the choice, else by the type', () {
      expect(opsChoiceKey(_dose), 'g:g1');
      expect(opsChoiceKey(_plain), 't:milk');
      expect(opsChoiceKey(_row(groupId: 'g1')), opsChoiceKey(_dose));
    });

    test('labels by the choice name (Arabic on Arabic), else the type', () {
      expect(opsChoiceLabel(_en, _dose, 'en'), 'Coffee dose');
      expect(opsChoiceLabel(_ar, _dose, 'ar'), 'جرعة البن');
      expect(opsChoiceLabel(_en, _plain, 'en'), 'Milk');
      expect(opsChoiceLabel(_en, _row(type: 'syrup_type'), 'en'), 'Syrup');
    });

    test('the dose amount with its unit; nothing for a non-dose row', () {
      expect(opsDoseAmount(_dose), closeTo(1240.5, 1e-9));
      final en = DashFormat(lang: 'en');
      expect(opsDoseText(en, _dose, 'en'), '1,240.5 g');
      expect(opsDoseText(DashFormat(lang: 'ar'), _dose, 'ar'), endsWith('جم'));
      expect(opsDoseExportText(_dose, 'en'), '1240.5 g');
      expect(
        opsDoseExportText(_row(ticks: 3000, decimals: 1, unit: 'g'), 'en'),
        '300 g',
      );
      expect(opsDoseAmount(_plain), isNull);
      expect(opsDoseText(en, _plain, 'en'), '');
      expect(opsDoseExportText(_plain, 'en'), '');
      expect(opsHasDose([_plain]), isFalse);
      expect(opsHasDose([_plain, _dose]), isTrue);
    });

    test('keeps each choice together, choices A to Z, order kept inside', () {
      final a1 = _row(id: 'a1', groupId: 'ga', groupName: 'Alpha');
      final b1 = _row(id: 'b1', groupId: 'gb', groupName: 'Beta');
      final a2 = _row(id: 'a2', groupId: 'ga', groupName: 'Alpha');
      final out = opsGroupByChoice(_en, [b1, a1, _plain, a2], 'en');
      expect([for (final r in out) r.addonItemId], ['a1', 'a2', 'b1', 'o2']);
    });

    test('a row id keeps option, choice and recorded name apart', () {
      expect(opsAddonRowKey(_dose), 'o1|g1|Coffee');
      expect(opsAddonRowKey(_dose), isNot(opsAddonRowKey(_plain)));
    });
  });
}
