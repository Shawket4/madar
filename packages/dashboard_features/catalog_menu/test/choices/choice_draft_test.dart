// The choice document model: JSON in and out (the contract's snake_case
// keys), the pick presets, EGP text, the kind switch, new option ids and the
// clean-up when an option goes.
import 'dart:math';

import 'package:dashboard_catalog_menu/src/choices/choice_draft.dart';
import 'package:flutter_test/flutter_test.dart';

const String _oat = '00000000-0000-4000-8000-000000000001';
const String _skim = '00000000-0000-4000-8000-000000000002';
const String _milkCat = '00000000-0000-4000-8000-0000000000c1';
const String _oatMilk = '00000000-0000-4000-8000-0000000000e1';
const String _latte = '00000000-0000-4000-8000-0000000000d1';
const String _branch = '00000000-0000-4000-8000-0000000000b1';

Map<String, Object?> listJson() => {
  'id': '00000000-0000-4000-8000-0000000000a1',
  'revision': 'r7',
  'name': 'Milk',
  'name_ar': 'اللبن',
  'kind': 'list',
  'template': 'milk',
  'is_active': true,
  'sort': 2,
  'pick': {'min': 1, 'max': 1},
  'stock': {'effect': 'replace', 'category_id': _milkCat},
  'options': [
    {
      'id': _oat,
      'name': 'Oat',
      'name_ar': 'شوفان',
      'price': 1500,
      'is_active': true,
      'staff_default': true,
      'pours_ingredient_id': _oatMilk,
      'takes_out_ingredient_id': _oatMilk,
      'recipe': [
        {'ingredient_id': _oatMilk, 'quantity': 200.0, 'size_label': 'Large'},
      ],
      'sale_record': 'addon',
    },
    {
      'id': _skim,
      'name': 'Skimmed',
      'price': 0,
      'is_active': false,
      'staff_default': false,
      'recipe': <Object?>[],
    },
  ],
  'used_on': [
    {
      'item_id': _latte,
      'sort': 0,
      'offers_all': false,
      'offered_option_ids': [_oat],
      'pick': {'min': 0, 'max': 1},
      'sizes': [
        {'label': 'Single', 'start': 7.0, 'max': 15.0},
      ],
      'stops': [
        {'label': 'Sada', 'label_ar': 'سادة', 'amount': 0.0},
      ],
      'item_name': 'Latte',
      'item_name_ar': 'لاتيه',
      'category_id': '00000000-0000-4000-8000-0000000000f1',
      'size_labels': ['Single', 'Double'],
    },
  ],
  'branches': <Object?>[],
  'prices': [
    {
      'option_id': _oat,
      'branch_id': _branch,
      'channel': 'outside',
      'price': 1700,
      'is_available': true,
    },
  ],
  'facts': {'sold': true, 'till_type': 'milk_type', 'legacy_private': false},
};

Map<String, Object?> amountJson() => {
  'name': 'Sugar',
  'kind': 'amount',
  'template': 'sugar',
  'owner_item_id': _latte,
  'is_active': true,
  'sort': 0,
  'amount': {
    'min': 0.0,
    'max': 4.0,
    'step': 0.5,
    'start': 0.0,
    'unit': 'tsp',
    'unit_ar': 'معلقة',
    'if_untouched': 'sell_none',
    'stops': [
      {'label': 'Mazboot', 'label_ar': 'مظبوط', 'amount': 1.0},
    ],
    'price_per_unit': 25,
    'unit_recipe': [
      {'ingredient_id': _oatMilk, 'quantity': 5.0},
    ],
    'unit_option_id': _skim,
  },
  'stock': {'effect': 'recipe'},
  'options': <Object?>[],
  'used_on': <Object?>[],
  'branches': [
    {
      'branch_id': _branch,
      'stops': [
        {'label': 'Sada', 'amount': 0.0},
      ],
    },
  ],
  'prices': <Object?>[],
};

void main() {
  group('the document JSON mirrors the contract', () {
    test('a list choice survives fromJson then toJson, key for key', () {
      final j = listJson();
      expect(ChoiceDraft.fromJson(j).toJson(), equals(j));
    });

    test('an amount choice survives fromJson then toJson, key for key', () {
      final j = amountJson();
      expect(ChoiceDraft.fromJson(j).toJson(), equals(j));
    });

    test('an absent value is an absent key, never a null', () {
      final j = ChoiceDraft.fromJson({
        'name': 'Extras',
        'kind': 'list',
        'pick': {'min': 0},
        'stock': {'effect': 'none'},
      }).toJson();
      expect(j.containsKey('id'), isFalse);
      expect(j.containsKey('revision'), isFalse);
      expect(j.containsKey('name_ar'), isFalse);
      expect(j.containsKey('amount'), isFalse);
      expect((j['pick']! as Map).containsKey('max'), isFalse);
      expect((j['stock']! as Map).containsKey('category_id'), isFalse);
    });

    test('the fields the server fills are carried and sent back', () {
      final d = ChoiceDraft.fromJson(listJson());
      expect(d.sold, isTrue);
      expect(d.facts!.tillType, 'milk_type');
      expect(d.usedOn.single.itemName, 'Latte');
      expect(d.usedOn.single.sizeLabels, ['Single', 'Double']);
      expect(d.revision, 'r7');
    });
  });

  group('how many can be picked', () {
    test('the four presets are the stored min and max', () {
      expect(DraftPick.of(PickPreset.exactlyOne).toJson(), {
        'min': 1,
        'max': 1,
      });
      expect(DraftPick.of(PickPreset.oneAtMost).toJson(), {'min': 0, 'max': 1});
      expect(DraftPick.of(PickPreset.any).toJson(), {'min': 0});
      expect(DraftPick.of(PickPreset.between, min: 1, max: 3).toJson(), {
        'min': 1,
        'max': 3,
      });
    });

    test('a stored rule reads back as its radio', () {
      expect(const DraftPick(min: 1, max: 1).preset, PickPreset.exactlyOne);
      expect(const DraftPick(min: 0, max: 1).preset, PickPreset.oneAtMost);
      expect(const DraftPick(min: 0).preset, PickPreset.any);
      expect(const DraftPick(min: 1, max: 3).preset, PickPreset.between);
      expect(const DraftPick(min: 2).preset, PickPreset.between);
      expect(const DraftPick(min: 0, max: 3).preset, PickPreset.between);
    });
  });

  group('money', () {
    test('piastres become EGP text with two decimals', () {
      expect(egpText(0), '0.00');
      expect(egpText(1500), '15.00');
      expect(egpText(1705), '17.05');
      expect(egpText(5), '0.05');
    });

    test('EGP text becomes piastres; nonsense is null', () {
      expect(parseEgp('15'), 1500);
      expect(parseEgp('15.5'), 1550);
      expect(parseEgp('15.50'), 1550);
      expect(parseEgp('15,50'), 1550);
      expect(parseEgp('.5'), 50);
      expect(parseEgp(''), isNull);
      expect(parseEgp('abc'), isNull);
      expect(parseEgp('1.234'), isNull);
    });

    test('amounts print as a person writes them', () {
      expect(amountText(18), '18');
      expect(amountText(0.5), '0.5');
      expect(amountText(17.5), '17.5');
    });
  });

  group('the empty documents and the kind switch', () {
    test('a new list is "Exactly one" with one blank named-later row', () {
      final d = ChoiceDraft.empty(DraftKind.list, random: Random(1));
      expect(d.pick, const DraftPick(min: 1, max: 1));
      expect(d.options, hasLength(1));
      expect(d.options.single.name, '');
      expect(d.amount, isNull);
      expect(d.isNew, isTrue);
    });

    test('a new amount has a dial and no options', () {
      final d = ChoiceDraft.empty(DraftKind.amount);
      expect(d.amount, isNotNull);
      expect(d.pick, isNull);
      expect(d.options, isEmpty);
    });

    test('switching to amount clears the list fields and keeps the name', () {
      final d = ChoiceDraft.fromJson(listJson()).switchedTo(DraftKind.amount);
      expect(d.kind, DraftKind.amount);
      expect(d.name, 'Milk');
      expect(d.pick, isNull);
      expect(d.options, isEmpty);
      expect(d.prices, isEmpty);
      expect(d.stock.effect, DraftEffect.none);
      expect(d.stock.categoryId, isNull);
      expect(d.amount, isNotNull);
      // The drink stays, its per-choice settings go.
      expect(d.usedOn.single.itemId, _latte);
      expect(d.usedOn.single.offersAll, isTrue);
      expect(d.usedOn.single.offeredOptionIds, isEmpty);
      expect(d.usedOn.single.pick, isNull);
      expect(d.usedOn.single.sizes, isEmpty);
      expect(d.usedOn.single.stops, isNull);
      // The id and revision stay: it is the same choice.
      expect(d.id, isNotNull);
      expect(d.revision, 'r7');
    });

    test('switching to list clears the dial and the levels', () {
      final d = ChoiceDraft.fromJson(amountJson()).switchedTo(DraftKind.list);
      expect(d.amount, isNull);
      expect(d.branches, isEmpty);
      expect(d.stock.effect, DraftEffect.none);
      expect(d.pick, const DraftPick(min: 1, max: 1));
      expect(d.ownerItemId, _latte);
    });

    test('switching to the same kind changes nothing', () {
      final d = ChoiceDraft.fromJson(listJson());
      expect(identical(d.switchedTo(DraftKind.list), d), isTrue);
    });

    test('a template fills the document and keeps the typed name', () {
      final blank = ChoiceDraft.empty(DraftKind.list).copyWith(name: 'Mine');
      final t = ChoiceDraft.fromJson(amountJson());
      final d = blank.withTemplate(t);
      expect(d.kind, DraftKind.amount);
      expect(d.name, 'Mine');
      expect(d.amount!.unit, 'tsp');
      expect(d.template, 'sugar');
    });
  });

  group('option ids', () {
    test('new ids are v4 uuids and differ', () {
      final re = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      final ids = {for (var i = 0; i < 50; i++) newOptionId()};
      expect(ids, hasLength(50));
      expect(ids.every(re.hasMatch), isTrue);
    });

    test('a blank option row gets a fresh id each time', () {
      expect(DraftOption.blank().id, isNot(DraftOption.blank().id));
    });

    test('a copy as new has new option ids and no id or revision', () {
      final src = ChoiceDraft.fromJson(listJson());
      final copy = src.copiedAsNew();
      expect(copy.id, isNull);
      expect(copy.revision, isNull);
      expect(copy.usedOn, isEmpty);
      expect(copy.prices, isEmpty);
      expect(
        copy.options
            .map((o) => o.id)
            .toSet()
            .intersection(src.options.map((o) => o.id).toSet()),
        isEmpty,
      );
      expect(copy.options.first.name, 'Oat');
    });
  });

  group('removing an option', () {
    test('its price rows and its place in every allow-list go too', () {
      final d = ChoiceDraft.fromJson(listJson()).withoutOption(_oat);
      expect(d.options.map((o) => o.id), [_skim]);
      expect(d.prices, isEmpty);
      expect(d.usedOn.single.offeredOptionIds, isEmpty);
      // An allow-list left empty offers everything again.
      expect(d.usedOn.single.offersAll, isTrue);
    });

    test('another option stays in the allow-list', () {
      final j = listJson();
      ((j['used_on']! as List).single as Map)['offered_option_ids'] = [
        _oat,
        _skim,
      ];
      final d = ChoiceDraft.fromJson(j).withoutOption(_oat);
      expect(d.usedOn.single.offeredOptionIds, [_skim]);
      expect(d.usedOn.single.offersAll, isFalse);
    });
  });

  group('steps, changes and problems', () {
    test('a list walks options, an amount walks the amount', () {
      expect(ChoiceDraft.empty(DraftKind.list).steps(), [
        DraftStep.kind,
        DraftStep.options,
        DraftStep.prices,
        DraftStep.stock,
        DraftStep.usedOn,
        DraftStep.review,
      ]);
      expect(
        ChoiceDraft.empty(DraftKind.amount).steps().contains(DraftStep.amount),
        isTrue,
      );
    });

    test('without inventory the stock step is left out', () {
      expect(
        ChoiceDraft.empty(DraftKind.list).steps(inventory: false),
        isNot(contains(DraftStep.stock)),
      );
    });

    test('changedSteps names the steps whose content differs', () {
      final base = ChoiceDraft.fromJson(listJson());
      expect(base.changedSteps(base), isEmpty);
      final renamed = base.copyWith(name: 'Milks');
      expect(renamed.changedSteps(base), {DraftStep.kind});
      final dearer = base.copyWith(
        options: [base.options.first.copyWith(price: 2000), base.options.last],
      );
      expect(dearer.changedSteps(base), {DraftStep.prices});
      final pours = base.copyWith(
        options: [
          base.options.first.copyWith(poursIngredientId: null),
          base.options.last,
        ],
      );
      expect(pours.changedSteps(base), {DraftStep.stock});
      final fewer = base.copyWith(usedOn: const []);
      expect(fewer.changedSteps(base), {DraftStep.usedOn});
    });

    test('problems group by step and blocking is told from a warning', () {
      final ps = [
        const DraftProblem(
          step: DraftStep.kind,
          field: 'name',
          code: 'name_required',
          blocking: true,
        ),
        DraftProblem.fromJson({
          'step': 'used_on',
          'field': 'used_on[2].sizes[0].max',
          'code': 'doubles_up',
          'blocking': false,
        }),
      ];
      final by = problemsByStep(ps);
      expect(by.keys, {DraftStep.kind, DraftStep.usedOn});
      expect(anyBlocking(ps), isTrue);
      expect(anyBlocking(ps, DraftStep.usedOn), isFalse);
      expect(ps.last.usedOnIndex, 2);
      expect(ps.first.usedOnIndex, isNull);
    });
  });

  group('the stock effect', () {
    ChoiceDraft anyNumber({int min = 0, int? max}) =>
        ChoiceDraft.fromJson(listJson()).copyWith(
          pick: DraftPick(min: min, max: max),
        );

    test('replace on "Any number" falls back to One at most', () {
      final d = anyNumber().withEffect(DraftEffect.replace);
      expect(d.pick, const DraftPick(min: 0, max: 1));
      expect(d.stock.effect, DraftEffect.replace);
    });

    test('replace on a required "Between" falls back to Exactly one', () {
      final d = anyNumber(min: 1, max: 3).withEffect(DraftEffect.replace);
      expect(d.pick, const DraftPick(min: 1, max: 1));
    });

    test('replace keeps Exactly one and One at most as they are', () {
      for (final p in [
        const DraftPick(min: 1, max: 1),
        const DraftPick(min: 0, max: 1),
      ]) {
        final d = ChoiceDraft.fromJson(
          listJson(),
        ).copyWith(pick: p).withEffect(DraftEffect.replace);
        expect(d.pick, p);
      }
    });

    test('a stored staff allowance survives every unrelated edit', () {
      final base = ChoiceDraft.fromJson(listJson());
      expect(base.options.first.staffDefault, isTrue);
      final edits = [
        base.copyWith(pick: const DraftPick(min: 0)),
        base.copyWith(name: 'Other'),
        base.withEffect(DraftEffect.none),
        base.withEffect(DraftEffect.recipe),
        base.withEffect(DraftEffect.replace),
        base.switchedTo(DraftKind.list),
      ];
      for (final d in edits) {
        expect(d.options.first.staffDefault, isTrue);
      }
    });

    test('leaving replace clears the pours; recipe keeps its lines only', () {
      final d = ChoiceDraft.fromJson(listJson());
      expect(d.options.first.poursIngredientId, isNotNull);
      final none = d.withEffect(DraftEffect.none);
      expect(none.stock.categoryId, isNull);
      expect(none.options.first.poursIngredientId, isNull);
      expect(none.options.first.recipe, isEmpty);
    });
  });
}
