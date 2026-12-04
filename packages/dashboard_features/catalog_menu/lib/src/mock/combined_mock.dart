/// Mock handlers for combined categories (`/menu/combined`), behaving like
/// MadarRust `src/menu/combined.rs`:
///
/// | route | gate |
/// |---|---|
/// | `GET /combined-categories?org_id` | `menu.categories.read`, same org |
/// | `POST /combined-categories` | `menu.categories.create`, same org, the branch when one is named |
/// | `PATCH /combined-categories/{id}` | `menu.categories.edit`, same org, its branch |
/// | `DELETE /combined-categories/{id}` | `menu.categories.delete`, same org, its branch |
/// | `PUT /combined-categories/order` | `menu.categories.edit`, same org, the branch when one is named |
/// | `PUT`/`DELETE /combined-categories/{id}/hidden-branches/{branch_id}` | `menu.categories.edit`, same org, that branch |
///
/// The list is stored, never ruled here: which ones a branch lists, their
/// order on the page and what a till shows are madar-shared's, asked by the
/// page through the bridge.
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';
import 'category_picture_mock.dart';

/// `CombinedCategory` rows as the API answers them (`category_ids` and
/// `hidden_branch_ids` inline).
const String combinedTable = 'combined_categories';

/// The server's limits (`MAX_MEMBERS`, `MAX_PER_ORG`).
const int combinedMaxMembers = 200;
const int combinedMaxPerOrg = 200;

/// Seed ids: `drinks` and `bites` are the organisation's (New Cairo hides
/// `bites`), `zamalek_morning` exists at Zamalek only.
String combinedSeedId(String key) => mockUuid('combined-category:$key');

void _seed(MockDb db) {
  final table = db[combinedTable];
  if (!table.isEmpty) return;
  const at = '2026-09-01T09:00:00Z';
  String cat(String key) => MenuSeedIds.category(key);
  MockRow row(
    String key,
    String name,
    String ar,
    int order,
    List<String> members, {
    String? branch,
    List<String> hidden = const [],
  }) => {
    'id': combinedSeedId(key),
    'org_id': SeedIds.sabahOrg,
    'branch_id': branch,
    'name': name,
    'name_translations': {'en': name, 'ar': ar},
    'display_order': order,
    'image_catalog_key': null,
    'category_ids': [for (final m in members) cat(m)],
    'hidden_branch_ids': hidden,
    'created_at': at,
    'updated_at': at,
  };
  table.insertAll([
    row('drinks', 'Drinks', 'مشروبات', 0, ['hot', 'iced', 'tea']),
    row(
      'bites',
      'Quick bites',
      'وجبات خفيفة',
      1,
      ['bakery', 'dessert'],
      hidden: [SeedIds.newCairo],
    ),
    row('zamalek_morning', 'Morning counter', 'ركن الصباح', 0, [
      'breakfast',
      'hot',
    ], branch: SeedIds.zamalek),
  ]);
}

void registerCombinedMocks(MockServer server, MockDb db) {
  _seed(db);
  final table = db[combinedTable];

  Never refused(MockRequest req, String code, String reason) =>
      req.unprocessable(reason, code: code);

  /// `load`: the organisation's first, then by order, name and id; deleted
  /// member categories and hides of branches that are gone are left out.
  List<MockRow> load(String org) {
    final rows = table.where((k) => k['org_id'] == org)
      ..sort((a, b) {
        final byScope = compareJson(
          a['branch_id'] == null ? 0 : 1,
          b['branch_id'] == null ? 0 : 1,
        );
        if (byScope != 0) return byScope;
        if (a['branch_id'] != b['branch_id']) {
          return compareJson(a['branch_id'], b['branch_id']);
        }
        for (final f in ['display_order', 'name', 'id']) {
          final c = compareJson(a[f], b[f]);
          if (c != 0) return c;
        }
        return 0;
      });
    return rows;
  }

  MockRow out(MockRow k) => {
    ...k,
    'category_ids': [
      for (final id in (k['category_ids']! as List).cast<String>())
        if (db[MenuTables.categories].find(id)?['deleted_at'] == null &&
            db[MenuTables.categories].find(id) != null)
          id,
    ],
    'hidden_branch_ids': [
      for (final id in (k['hidden_branch_ids']! as List).cast<String>())
        if (db['branches'].find(id) != null) id,
    ]..sort(),
  };

  MockRow fetch(MockRequest req, String id) =>
      table.find(id) ?? req.notFound('Combined category not found');

  /// `require_branch_access` + `branch_of_org`.
  void branchOf(MockRequest req, String org, String branch) {
    req.requireBranch(branch);
    if (db['branches'].find(branch)?['org_id'] != org) {
      req.notFound('Branch not found');
    }
  }

  String cleanName(MockRequest req, Object? raw) {
    final name = raw is String ? raw.trim() : '';
    if (name.isEmpty || name.runes.length > 80) {
      refused(
        req,
        'COMBINED_CATEGORY_NAME',
        "A combined category's name is 1 to 80 characters",
      );
    }
    return name;
  }

  String? cleanPicture(MockRequest req, Object? raw) {
    final key = raw is String ? raw.trim() : '';
    if (key.isEmpty) return null;
    if (!mockCategoryKinds.any((k) => k.$1 == key)) {
      refused(
        req,
        'CATEGORY_IMAGE_UNKNOWN_KEY',
        'No picture named "$key" in the catalogue',
      );
    }
    return key;
  }

  /// Each category once, where it first stands; each a live category of
  /// the organisation.
  List<String> cleanMembers(MockRequest req, String org, Object? raw) {
    final ids = <String>[];
    for (final id in ((raw as List?) ?? const []).cast<String>()) {
      if (!ids.contains(id)) ids.add(id);
    }
    if (ids.length > combinedMaxMembers) {
      refused(
        req,
        'COMBINED_CATEGORY_TOO_MANY',
        'A combined category holds at most $combinedMaxMembers categories',
      );
    }
    for (final id in ids) {
      final c = db[MenuTables.categories].find(id);
      if (c == null || c['org_id'] != org || c['deleted_at'] != null) {
        refused(
          req,
          'COMBINED_CATEGORY_UNKNOWN_CATEGORY',
          '$id is not a category of this menu',
        );
      }
    }
    return ids;
  }

  /// `ensure_translations_json`: the map always holds the English name.
  Map<String, Object?> translations(Object? sent, String name) => {
    if (sent is Map) ...sent.cast<String, Object?>(),
    'en': name,
  };

  server.on('GET', '/combined-categories', (req) {
    req.requireCap('menu.categories.read');
    final org = req.q('org_id');
    if (org == null) {
      req.badRequest('Query deserialize error: missing field `org_id`');
    }
    req.requireSameOrg(org);
    return MockResponse.ok([for (final k in load(org)) out(k)]);
  });

  server.on('POST', '/combined-categories', (req) {
    req.requireCap('menu.categories.create');
    final body = req.json;
    final org = body['org_id'] as String?;
    req.requireSameOrg(org);
    final branch = body['branch_id'] as String?;
    if (branch != null) branchOf(req, org!, branch);
    final name = cleanName(req, body['name']);
    final picture = cleanPicture(req, body['image_catalog_key']);
    final members = cleanMembers(req, org!, body['category_ids']);
    if (table.where((k) => k['org_id'] == org).length >= combinedMaxPerOrg) {
      refused(
        req,
        'COMBINED_CATEGORY_TOO_MANY',
        'An organization holds at most $combinedMaxPerOrg combined categories',
      );
    }
    final scope = table.where(
      (k) => k['org_id'] == org && k['branch_id'] == branch,
    );
    final now = db.nowIso;
    final row = table.insert({
      'org_id': org,
      'branch_id': branch,
      'name': name,
      'name_translations': translations(body['name_translations'], name),
      'display_order': scope.isEmpty
          ? 0
          : scope
                    .map((k) => k['display_order']! as int)
                    .reduce((a, b) => a > b ? a : b) +
                1,
      'image_catalog_key': picture,
      'category_ids': members,
      'hidden_branch_ids': <String>[],
      'created_at': now,
      'updated_at': now,
    }, timestamps: false);
    return MockResponse.created(out(row));
  });

  // Registered before `/{id}` routes read `order` as an id.
  server.on('PUT', '/combined-categories/order', (req) {
    req.requireCap('menu.categories.edit');
    final body = req.json;
    final org = body['org_id'] as String?;
    req.requireSameOrg(org);
    final branch = body['branch_id'] as String?;
    if (branch != null) req.requireBranch(branch);
    final ids = ((body['ordered_ids'] as List?) ?? const []).cast<String>();
    final expected = [
      for (final k in table.where(
        (k) => k['org_id'] == org && k['branch_id'] == branch,
      ))
        k['id']! as String,
    ]..sort();
    if (([...ids]..sort()).join(',') != expected.join(',')) {
      req.badRequest(
        "ordered_ids must contain exactly the scope's combined categories",
      );
    }
    for (final (n, id) in ids.indexed) {
      table.find(id)!['display_order'] = n;
    }
    return MockResponse.ok([for (final k in load(org!)) out(k)]);
  });

  server.on('PATCH', '/combined-categories/{id}', (req) {
    req.requireCap('menu.categories.edit');
    final k = fetch(req, req.param('id'));
    final org = k['org_id']! as String;
    req.requireSameOrg(org);
    if (k['branch_id'] case final String branch) req.requireBranch(branch);
    final body = req.json;
    final name = body['name'] == null ? null : cleanName(req, body['name']);
    final picture = body.containsKey('image_catalog_key')
        ? (cleanPicture(req, body['image_catalog_key']),)
        : null;
    final members = body['category_ids'] == null
        ? null
        : cleanMembers(req, org, body['category_ids']);
    // A rename refills the translations from the new name; translations
    // sent alone replace the map (the name stays its English).
    if (name != null) {
      k['name_translations'] = translations(
        body['name_translations'] ?? k['name_translations'],
        name,
      );
      k['name'] = name;
    } else if (body['name_translations'] != null) {
      k['name_translations'] = translations(
        body['name_translations'],
        k['name']! as String,
      );
    }
    if (picture != null) k['image_catalog_key'] = picture.$1;
    if (members != null) k['category_ids'] = members;
    k['updated_at'] = db.nowIso;
    return MockResponse.ok(out(k));
  });

  server.on('DELETE', '/combined-categories/{id}', (req) {
    req.requireCap('menu.categories.delete');
    final k = fetch(req, req.param('id'));
    req.requireSameOrg(k['org_id'] as String?);
    if (k['branch_id'] case final String branch) req.requireBranch(branch);
    table.delete(k['id']! as String);
    return MockResponse.empty();
  });

  /// `hide_target`: one of the organisation's, at a branch of it the caller
  /// may act at.
  MockRow hideTarget(MockRequest req) {
    req.requireCap('menu.categories.edit');
    final k = fetch(req, req.param('id'));
    final org = k['org_id']! as String;
    req.requireSameOrg(org);
    branchOf(req, org, req.param('branch_id'));
    if (k['branch_id'] != null) {
      refused(
        req,
        'COMBINED_CATEGORY_NOT_ORG_WIDE',
        "Only the organization's combined categories can be hidden at a "
            "branch; a branch's own is deleted instead",
      );
    }
    return k;
  }

  server.on('PUT', '/combined-categories/{id}/hidden-branches/{branch_id}', (
    req,
  ) {
    final k = hideTarget(req);
    final branch = req.param('branch_id');
    final hidden = (k['hidden_branch_ids']! as List).cast<String>();
    if (!hidden.contains(branch)) k['hidden_branch_ids'] = [...hidden, branch];
    return MockResponse.ok(out(k));
  });

  server.on('DELETE', '/combined-categories/{id}/hidden-branches/{branch_id}', (
    req,
  ) {
    final k = hideTarget(req);
    final branch = req.param('branch_id');
    k['hidden_branch_ids'] = [
      for (final b in (k['hidden_branch_ids']! as List).cast<String>())
        if (b != branch) b,
    ];
    return MockResponse.ok(out(k));
  });
}
