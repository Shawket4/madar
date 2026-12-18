/// Mock handlers of the choice editor's API, the backend's way (the contract
/// of `/choices*` and `/choice-templates`): the document is stored and
/// answered whole, a save is one request, `choice::check` answers its
/// problems (a 422 `CHOICE_INVALID` with `vars.problems` on a save, all of
/// them on a preview), a stale `revision` is a 409 `CHOICE_CHANGED`.
///
/// Seeded with one choice, "Milk" ([ChoicesBackend.milkId]), a list that
/// replaces nothing. The checks here are a faithful subset: a name, at least
/// one named choice, unique names, the amount range, a replace category.
///
/// [registerChoicesApiMissing] turns the unit into a backend from before the
/// choice API: every route is the framework's 404, so the editor falls back
/// to the old one.
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';


const String _read = 'menu.items.read';
const String _edit = 'menu.items.edit';

const String choiceInvalid = 'CHOICE_INVALID';
const String choiceChanged = 'CHOICE_CHANGED';

const List<(String, String)> _routes = [
  ('GET', '/choices'),
  ('GET', '/choices/{id}'),
  ('POST', '/choices'),
  ('PUT', '/choices/{id}'),
  ('POST', '/choices/preview'),
  ('GET', '/choice-templates'),
  ('DELETE', '/choices/{id}'),
];

void registerChoicesMocks(MockServer server, MockDb db) {
  final b = ChoicesBackend();
  server
    ..on('GET', '/choice-templates', (req) {
      req.requireCap(_read);
      return MockResponse.ok(b.templates(req.q('item_id')));
    })
    ..on('GET', '/choices', (req) {
      req.requireCap(_read);
      return MockResponse.ok([
        for (final d in b.docs.values)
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
      b.docs.remove(req.param('id'));
      return MockResponse.empty();
    });
}

/// The backend from before the choice API: no such route (actix's 404).
void registerChoicesApiMissing(MockServer server) {
  for (final (method, path) in _routes) {
    server.on(method, path, (req) => req.notFound());
  }
}

class ChoicesBackend {
  ChoicesBackend() {
    docs[milkId] = {
      'id': milkId,
      'revision': 'r1',
      'name': 'Milk',
      'name_ar': 'اللبن',
      'kind': 'list',
      'is_active': true,
      'sort': 0,
      'pick': {'min': 1, 'max': 1},
      'stock': {'effect': 'none'},
      'options': [
        for (final (i, n) in ['Full cream', 'Skimmed', 'Oat'].indexed)
          {
            'id': '00000000-0000-4000-8000-00000000010$i',
            'name': n,
            'price': i == 2 ? 1500 : 0,
            'is_active': true,
            'staff_default': false,
            'recipe': <Object?>[],
          },
      ],
      'used_on': <Object?>[],
      'branches': <Object?>[],
      'prices': <Object?>[],
      'facts': {'sold': false, 'legacy_private': false},
    };
  }

  /// The seeded Milk group's id: the groups page's `?edit=` finds it.
  static final String milkId = MenuSeedIds.group('milk');

  final Map<String, Map<String, Object?>> docs = {};
  int _revision = 1;
  int _next = 1;

  Map<String, Object?> get(MockRequest req, String id) {
    final d = docs[id];
    if (d == null) req.notFound();
    return d;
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
      'options': [
        _opt('Full cream'),
        _opt('Skimmed'),
        _opt('Oat'),
      ],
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
    'id': '00000000-0000-4000-8000-0000000002${(_next++).toString().padLeft(2, '0')}',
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
        'receipt_lines': [
          for (final r in rows.take(3)) '${r['label']}',
        ],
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
    final newId = id ?? '00000000-0000-4000-8000-0000000003${(_next++).toString().padLeft(2, '0')}';
    final saved = {
      ...body,
      'id': newId,
      'revision': 'r${++_revision}',
      'facts': {'sold': false, 'legacy_private': false},
    };
    docs[newId] = saved;
    return saved;
  }
}
