/// Mock handlers of the choice editor's API, the backend's way (the contract
/// of `/choices*` and `/choice-templates`): the document is stored and
/// answered whole, a save is one request, `choice::check` answers its
/// problems (a 422 `CHOICE_INVALID` with `vars.problems` on a save, all of
/// them on a preview), a stale `revision` is a 409 `CHOICE_CHANGED`.
///
/// The choices are the area's modifier groups read as documents (an item's own
/// options from before choices are none of them), and a save writes the group
/// back, so the Choices page, the editor and Pricing agree. The checks here are a faithful subset: a name, at least
/// one named choice, unique names, the amount range, a replace category.
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';
import 'groups_mock.dart' show GroupsSeed;

const String _read = 'menu.items.read';
const String _edit = 'menu.items.edit';

const String choiceInvalid = 'CHOICE_INVALID';
const String choiceChanged = 'CHOICE_CHANGED';

void registerChoicesMocks(MockServer server, MockDb db) {
  GroupsSeed.loadInto(db);
  final b = ChoicesBackend(db);
  server
    ..on('GET', '/choice-templates', (req) {
      req.requireCap(_read);
      return MockResponse.ok(b.templates(req.q('item_id')));
    })
    ..on('GET', '/choices', (req) {
      req.requireCap(_read);
      return MockResponse.ok([
        for (final d in b.all())
          if (d['owner_item_id'] == null ||
              d['owner_item_id'] == req.q('item_id'))
            b.summary(d),
      ]);
    })
    ..on('GET', '/choices/{id}', (req) {
      req.requireCap(_read);
      return MockResponse.ok(b.get(req, req.param('id')));
    })
    ..on('POST', '/choices/preview', (req) {
      req.requireCap(_read);
      return MockResponse.ok(b.preview(req.json, req.q('lang') ?? 'en'));
    })
    ..on('POST', '/choices', (req) {
      req.requireCap(_edit);
      return MockResponse.created(b.save(req, null));
    })
    ..on('PUT', '/choices/{id}', (req) {
      req.requireCap(_edit);
      return MockResponse.ok(b.save(req, req.param('id')));
    })
    ..on('DELETE', '/choices/{id}', (req) {
      req.requireCap(_edit);
      b.get(req, req.param('id'));
      b.remove(req.param('id'));
      return MockResponse.empty();
    });
}

class ChoicesBackend {
  ChoicesBackend(this.db);

  final MockDb db;

  /// The seeded Milk group's id: the Choices page's `?edit=` finds it.
  static final String milkId = MenuSeedIds.group('milk');

  /// What a save stored of a document that its group has no place for.
  final Map<String, Map<String, Object?>> docs = {};

  MockTable get _groups => db[MenuTables.groups];

  /// Every shared choice, in the till's order.
  List<Map<String, Object?>> all() => [
    for (final g
        in _groups.rows.toList()
          ..sort((a, b) => (a['sort'] as int) - (b['sort'] as int)))
      if (g['is_item_options'] != true) _docOf(g),
  ];

  void remove(String id) {
    docs.remove(id);
    _groups.delete(id);
  }

  Map<String, Object?> _docOf(MockRow g) {
    final amount = g['amount'] as Map?;
    final names = (g['name_translations'] as Map?) ?? const {};
    final base = {
      'id': g['id'],
      'revision': 'r1',
      'name': g['name'],
      if (names['ar'] != null) 'name_ar': names['ar'],
      'kind': amount == null ? 'list' : 'amount',
      'is_active': g['is_active'] ?? true,
      'sort': g['sort'] ?? 0,
      if (amount == null)
        'pick': {
          'min': g['min_selections'] ?? 0,
          if (g['max_selections'] != null) 'max': g['max_selections'],
        }
      else
        'amount': {
          'min': amount['min'] ?? 0,
          'max': amount['max'],
          'step': amount['step'] ?? 1,
          'start': amount['default'] ?? amount['min'] ?? 0,
          if (amount['unit'] != null) 'unit': amount['unit'],
        },
      'stock': {'effect': 'none'},
      'used_on': [
        for (final l in db[MenuTables.groupLinks].rows)
          if (l['group_id'] == g['id'])
            {
              'item_id': l['menu_item_id'],
              'item_name': db[MenuTables.menuItems].find(
                l['menu_item_id']! as String,
              )?['name'],
            },
      ],
      'branches': <Object?>[],
      'prices': <Object?>[],
      'facts': {'sold': false, 'legacy_private': false},
      ...?docs[g['id']],
    };
    return {
      ...base,
      'options': [
        for (final o in (g['options'] as List).cast<Map<String, Object?>>())
          {
            'recipe': <Object?>[],
            'staff_default': false,
            ..._stored(base, o['id']),
            'id': o['id'],
            'name': o['name'],
            if ((o['name_translations'] as Map?)?['ar'] != null)
              'name_ar': (o['name_translations']! as Map)['ar'],
            'price': o['price'] ?? 0,
            'is_active': o['is_active'] ?? true,
          },
      ],
    };
  }

  static Map<String, Object?> _stored(Map<String, Object?> doc, Object? id) {
    for (final o in (doc['options'] as List?) ?? const []) {
      if ((o as Map)['id'] == id) return o.cast<String, Object?>();
    }
    return const {};
  }

  /// Writes [doc] into its group (a new one gets a group).
  void _write(MockRequest req, Map<String, Object?> doc) {
    final id = doc['id']! as String;
    final pick = (doc['pick'] as Map?) ?? const {};
    final row = _groups.find(id);
    final old = {
      for (final o
          in ((row?['options'] as List?) ?? const [])
              .cast<Map<String, Object?>>())
        o['id']: o,
    };
    final values = <String, Object?>{
      'name': doc['name'],
      'name_translations': {
        'en': doc['name'],
        if (doc['name_ar'] != null) 'ar': doc['name_ar'],
      },
      'is_active': doc['is_active'] ?? true,
      if (doc['kind'] != 'amount') ...{
        'min_selections': pick['min'] ?? 0,
        'max_selections': pick['max'],
        'is_required': ((pick['min'] as num?) ?? 0) >= 1,
      },
      'options': [
        for (final (i, o) in ((doc['options'] as List?) ?? const []).indexed)
          <String, Object?>{
            'recipe': <Object?>[],
            'cost_incomplete': false,
            ...?old[(o as Map)['id']],
            'id': o['id'],
            'name': o['name'],
            'name_translations': {
              'en': o['name'],
              if (o['name_ar'] != null) 'ar': o['name_ar'],
            },
            'price': o['price'] ?? 0,
            'is_active': o['is_active'] ?? true,
            'sort': i,
          },
      ],
    };
    if (row != null) {
      row.addAll(values);
      return;
    }
    _groups.insert({
      'id': id,
      'org_id': req.orgId,
      'selection_type': pick['max'] == 1 ? 'single' : 'multi',
      'min_selections': 0,
      'max_selections': null,
      'is_required': false,
      'effect': 'adds',
      'sort': _groups.rows.length,
      ...values,
    }, timestamps: false);
  }

  int _revision = 1;
  int _next = 1;

  Map<String, Object?> get(MockRequest req, String id) {
    final g = _groups.find(id);
    if (g == null) req.notFound();
    return _docOf(g);
  }

  Map<String, Object?> summary(Map<String, Object?> d) => {
    'id': d['id'],
    'name': d['name'],
    if (d['name_ar'] != null) 'name_ar': d['name_ar'],
    'kind': d['kind'],
    if (d['template'] != null) 'template': d['template'],
    if (d['owner_item_id'] != null) 'owner_item_id': d['owner_item_id'],
    'is_active': d['is_active'] ?? true,
    'effect': (d['stock'] as Map?)?['effect'] ?? 'none',
    'option_count': (d['options'] as List?)?.length ?? 0,
    'used_on_count': (d['used_on'] as List?)?.length ?? 0,
    'sold': false,
    'legacy_private': false,
  };

  List<Map<String, Object?>> templates(String? itemId) => [
    _offer('milk', 'list', {
      'name': 'Milk',
      'name_ar': 'اللبن',
      'template': 'milk',
      'pick': {'min': 1, 'max': 1},
      'stock': {'effect': 'none'},
      'options': [_opt('Full cream'), _opt('Skimmed'), _opt('Oat')],
    }),
    _offer('beans', 'list', null, reason: 'no_bean_category'),
    _offer('extras', 'list', {
      'name': 'Extras',
      'template': 'extras',
      'pick': {'min': 0},
      'stock': {'effect': 'recipe'},
      'options': [_opt('Extra shot')],
    }),
    _offer('sugar', 'amount', {
      'name': 'Sugar',
      'name_ar': 'سكر',
      'template': 'sugar',
      'amount': {
        'min': 0,
        'max': 4,
        'step': 0.5,
        'start': 0,
        'unit': 'tsp',
        'unit_ar': 'معلقة',
        'if_untouched': 'sell_none',
        'stops': [
          {'label': 'Sada', 'label_ar': 'سادة', 'amount': 0},
          {'label': 'Mazboot', 'label_ar': 'مظبوط', 'amount': 1},
        ],
        'price_per_unit': 0,
        'unit_recipe': <Object?>[],
      },
      'stock': {'effect': 'none'},
    }),
    _offer('espresso', 'amount', null, reason: 'no_bean_category'),
  ];

  Map<String, Object?> _opt(String name) => {
    'id':
        '00000000-0000-4000-8000-0000000002${(_next++).toString().padLeft(2, '0')}',
    'name': name,
    'price': 0,
    'is_active': true,
    'staff_default': false,
    'recipe': <Object?>[],
  };

  Map<String, Object?> _offer(
    String key,
    String kind,
    Map<String, Object?>? doc, {
    String? reason,
  }) => {
    'key': key,
    'kind': kind,
    'fits': doc != null,
    'reason': ?reason,
    if (doc != null)
      'doc': {
        'is_active': true,
        'sort': 0,
        'options': <Object?>[],
        'used_on': <Object?>[],
        'branches': <Object?>[],
        'prices': <Object?>[],
        ...doc,
        'kind': kind,
      },
  };

  /// A faithful subset of `choice::check`.
  List<Map<String, Object?>> check(Map<String, Object?> doc) {
    final out = <Map<String, Object?>>[];
    void add(String step, String field, String code, [bool blocking = true]) =>
        out.add({
          'step': step,
          'field': field,
          'code': code,
          'blocking': blocking,
        });
    final name = (doc['name'] as String? ?? '').trim();
    if (name.isEmpty) add('kind', 'name', 'name_required');
    if (name.length > 80) add('kind', 'name', 'name_too_long');
    final stock = (doc['stock'] as Map?) ?? const {};
    if (doc['kind'] == 'amount') {
      final a = (doc['amount'] as Map?) ?? const {};
      final min = (a['min'] as num?) ?? 0;
      final max = (a['max'] as num?) ?? 0;
      if (min < 0 || min >= max) {
        add('amount', 'amount.max', 'amount_range_invalid');
      }
    } else {
      final options = (doc['options'] as List?) ?? const [];
      if (options.isEmpty) add('options', 'options', 'options_empty');
      final seen = <String>{};
      for (final (i, o) in options.indexed) {
        final n = ((o as Map)['name'] as String? ?? '').trim();
        if (n.isEmpty) {
          add('options', 'options[$i].name', 'option_name_required');
        } else if (!seen.add(n.toLowerCase())) {
          add('options', 'options[$i].name', 'option_name_duplicate');
        }
      }
      if (stock['effect'] == 'replace' && stock['category_id'] == null) {
        add('stock', 'stock.category_id', 'stock_category_required');
      }
      if (stock['effect'] == 'recipe' &&
          options.every((o) => ((o as Map)['recipe'] as List? ?? []).isEmpty)) {
        add('stock', 'stock', 'stock_no_ingredients', false);
      }
    }
    return out;
  }

  Map<String, Object?> preview(Map<String, Object?> doc, String lang) {
    final ar = lang == 'ar';
    final title = ar && doc['name_ar'] != null
        ? doc['name_ar']! as String
        : (doc['name'] as String? ?? '');
    final isAmount = doc['kind'] == 'amount';
    final pick = (doc['pick'] as Map?) ?? const {'min': 1, 'max': 1};
    final rows = <Map<String, Object?>>[
      if (!isAmount)
        for (final o in (doc['options'] as List?) ?? const [])
          if ((o as Map)['is_active'] != false &&
              (o['name'] as String? ?? '').isNotEmpty)
            {
              'option_id': o['id'],
              'label': ar && o['name_ar'] != null ? o['name_ar'] : o['name'],
              'price': o['price'] ?? 0,
            },
    ];
    final a = doc['amount'] as Map?;
    Map<String, Object?> sheet() => {
      'title': title,
      'caption': isAmount
          ? 'amount_dial'
          : (pick['min'] == 1 && pick['max'] == 1
                ? 'pick_exactly_one'
                : 'pick_any'),
      'required': !isAmount && ((pick['min'] as num?) ?? 0) >= 1,
      'rows': rows,
      if (isAmount && a != null)
        'dial': {
          'min': a['min'],
          'max': a['max'],
          'step': a['step'],
          'start': a['start'],
          if (a['unit'] != null) 'unit': a['unit'],
          'stops': a['stops'] ?? <Object?>[],
        },
    };
    return {
      'sheets': {
        'till': sheet(),
        'storefront': sheet(),
        'receipt_lines': [for (final r in rows.take(3)) '${r['label']}'],
      },
      'problems': check(doc),
      'stock_sample': <Object?>[],
    };
  }

  Map<String, Object?> save(MockRequest req, String? id) {
    // The create's idempotency key is the request's, never the document's (as on the server).
    final body = Map<String, Object?>.of(req.json)..remove('client_ref');
    final stored = id == null ? null : get(req, id);
    if (stored != null &&
        body['revision'] != null &&
        body['revision'] != stored['revision']) {
      req.conflict('Someone else saved this choice', code: choiceChanged);
    }
    final blocking = [
      for (final p in check(body))
        if (p['blocking'] == true) p,
    ];
    if (blocking.isNotEmpty) {
      req.unprocessable(
        'The choice needs fixing',
        code: choiceInvalid,
        vars: {'problems': blocking},
      );
    }
    final newId =
        id ??
        '00000000-0000-4000-8000-0000000003${(_next++).toString().padLeft(2, '0')}';
    final saved = {
      ...body,
      'id': newId,
      'revision': 'r${++_revision}',
      'facts': {'sold': false, 'legacy_private': false},
    };
    docs[newId] = saved;
    _write(req, saved);
    return saved;
  }
}
