/// Mock handlers for a category's picture, the backend's way
/// (`MadarRust/src/menu/category_image.rs`, `uploads/handlers.rs`).
///
/// Every category answers with the picture it resolves to and why
/// (`resolved_image`), in the backend's order: the shop's pick from the
/// built-in library (`image_catalog_key`), its own picture (`image_url`), the
/// automatic match, the first of its items (by name) that has a picture,
/// nothing.
///
/// | route | backend | gate |
/// |---|---|---|
/// | `GET /category-images` | `list_category_images` | `menu.categories.read` |
/// | `GET /category-images/{file}` | `get_category_image_art` | none (public) |
/// | `PUT /categories/{id}/image` | `set_category_image` | `menu.categories.edit`, same org |
/// | `DELETE /categories/{id}/image` | `clear_category_image` | `menu.categories.edit`, same org |
/// | `POST /uploads/categories/{category_id}` | `upload_category_image` | `menu.categories.edit`, org |
///
/// The real match is madar-shared's `category_image` rule, which runs on the
/// server. The mock does not run it: it holds the rule's answers for the
/// names it seeds ([_matchedByName]), and a test that wants another answer
/// from the automatic gates puts it on the row as `auto_image` (a field of
/// the mock's own, never sent). Its library is a part of the real one: the
/// same keys and names, with a stand-in drawing for each.
library;

import 'dart:convert';

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';
import 'items_mock.dart' show assetJobsTable;

/// What the server's rule answers for the names the mock seeds.
const Map<String, String> _matchedByName = {
  'Hot Coffee': 'hot_drinks',
  'Iced Coffee': 'iced_coffee',
  'Tea & More': 'tea',
  'Fresh Juice': 'juices',
  'Bakery': 'bakery',
  'Desserts': 'desserts',
  'Breakfast': 'breakfast',
};

/// The mock's part of the built-in library: `(key, English, Arabic)`, the
/// real catalogue's keys and names, in its order.
const List<(String, String, String)> mockCategoryKinds = [
  ('coffee', 'Coffee', 'قهوة'),
  ('hot_drinks', 'Hot drinks', 'مشروبات ساخنة'),
  ('iced_coffee', 'Iced coffee', 'قهوة مثلجة'),
  ('tea', 'Tea', 'شاي'),
  ('juices', 'Juices', 'عصائر'),
  ('smoothies', 'Smoothies', 'سموذي'),
  ('bakery', 'Bakery', 'مخبوزات'),
  ('croissants', 'Croissants', 'كرواسون'),
  ('desserts', 'Desserts', 'حلويات'),
  ('cakes', 'Cakes', 'كيك'),
  ('ice_cream', 'Ice cream', 'آيس كريم'),
  ('breakfast', 'Breakfast', 'فطار'),
  ('sandwiches', 'Sandwiches', 'ساندوتشات'),
  ('shisha', 'Shisha', 'شيشة'),
];

/// Where a kind's art is served (the address `GET /category-images` lists).
String categoryArtUrl(String key) =>
    'https://api.madar.test/category-images/$key.svg?v=mock';

/// A stand-in drawing in the library's frame (one ink, a 2.5 line, a 14%
/// wash): a cup, the same for every kind.
const String mockCategoryArt =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" fill="none" '
    'stroke="#101820" stroke-width="2.5" stroke-linecap="round" '
    'stroke-linejoin="round"><g fill="#101820" fill-opacity=".14" '
    'stroke="none"><path d="M11 21h22v7a11 11 0 0 1-22 0z"/></g> '
    '<path d="M11 21h22v7a11 11 0 0 1-22 0z"/> '
    '<path d="M33 23h3a4.5 4.5 0 0 1 0 9h-3.6"/><path d="M8 43h28"/></svg>';

bool _isKind(String? key) => mockCategoryKinds.any((k) => k.$1 == key);

bool _has(Object? url) => url is String && url.trim().isNotEmpty;

/// The picture [category] resolves to, in the backend's order.
Map<String, Object?> resolvedCategoryImage(MockDb db, MockRow category) {
  final key = category['image_catalog_key'] as String?;
  if (_isKind(key)) {
    return {
      'source': 'override_catalog',
      'catalog_key': key,
      'url': categoryArtUrl(key!),
    };
  }
  if (_has(category['image_url'])) {
    return {'source': 'override_upload', 'url': category['image_url']};
  }
  // What the automatic gates answered: a test's own word, else the rule's
  // answer for a seeded name.
  final said = category['auto_image'];
  if (said is Map) {
    final kind = said['catalog_key'] as String?;
    return {
      ...said.cast<String, Object?>(),
      if (kind != null) 'url': categoryArtUrl(kind),
    };
  }
  final matched = _matchedByName[category['name']];
  if (matched != null) {
    return {
      'source': 'matched',
      'catalog_key': matched,
      'matched_by': 'name',
      'url': categoryArtUrl(matched),
    };
  }
  final items =
      db[MenuTables.menuItems]
          .where(
            (m) =>
                m['category_id'] == category['id'] &&
                m['deleted_at'] == null &&
                m['is_active'] != false &&
                _has(m['image_url']),
          )
          .toList()
        ..sort((a, b) {
          final byName = (a['name']! as String).compareTo(b['name']! as String);
          return byName != 0
              ? byName
              : (a['id']! as String).compareTo(b['id']! as String);
        });
  if (items.isNotEmpty) {
    return {
      'source': 'item',
      'item_id': items.first['id'],
      'url': items.first['image_url'],
    };
  }
  return {'source': 'none'};
}

/// [category] as a client reads it: the row, its resolved picture, and none
/// of the mock's own fields.
Map<String, Object?> categoryOut(MockDb db, MockRow category) =>
    {...category, 'resolved_image': resolvedCategoryImage(db, category)}
      ..remove('auto_image');

void registerCategoryPictureMocks(MockServer server, MockDb db) {
  MockRow live(MockRequest req, String id) {
    final row = db[MenuTables.categories].find(id);
    if (row == null || row['deleted_at'] != null) {
      req.notFound('Category not found');
    }
    return row;
  }

  // GET /category-images: the built-in library.
  server.on('GET', '/category-images', (req) {
    req.requireCap('menu.categories.read');
    return MockResponse.ok({
      'version': 1,
      'kinds': [
        for (final (key, en, ar) in mockCategoryKinds)
          {
            'key': key,
            'name': en,
            'name_translations': {'en': en, 'ar': ar},
            'image_url': categoryArtUrl(key),
          },
      ],
    });
  });

  // GET /category-images/{file}: a kind's art. Public: the same drawings for
  // every shop.
  server.on('GET', '/category-images/{file}', (req) {
    final file = req.param('file');
    final key = file.endsWith('.svg') ? file.substring(0, file.length - 4) : '';
    if (!_isKind(key)) req.notFound('No such category picture');
    return MockResponse.bytes(
      utf8.encode(mockCategoryArt),
      contentType: 'image/svg+xml',
    );
  });

  // PUT /categories/{id}/image: pin the category to a kind of the library.
  server.on('PUT', '/categories/{id}/image', (req) {
    req.requireCap('menu.categories.edit');
    final c = live(req, req.param('id'));
    req.requireSameOrg(c['org_id'] as String?);
    final key = (req.json['catalog_key'] as String?)?.trim();
    if (!_isKind(key)) {
      req.fail(
        MockResponse.error(
          422,
          'No picture named "${req.json['catalog_key']}" in the catalogue',
          code: 'CATEGORY_IMAGE_UNKNOWN_KEY',
        ),
      );
    }
    c['image_catalog_key'] = key;
    c['updated_at'] = db.nowIso;
    return MockResponse.ok(categoryOut(db, c));
  });

  // DELETE /categories/{id}/image: back to automatic. The pick and the
  // shop's own picture both go.
  server.on('DELETE', '/categories/{id}/image', (req) {
    req.requireCap('menu.categories.edit');
    final c = live(req, req.param('id'));
    req.requireSameOrg(c['org_id'] as String?);
    c['image_catalog_key'] = null;
    c['image_url'] = null;
    c['updated_at'] = db.nowIso;
    return MockResponse.ok(categoryOut(db, c));
  });

  // POST /uploads/categories/{category_id}: accepted for processing. The
  // shop's own picture is its latest choice, so a pick made before it steps
  // aside at once (the picture itself arrives when the job is done).
  server.on('POST', '/uploads/categories/{category_id}', (req) {
    req.requireCap('menu.categories.edit');
    final id = req.param('category_id');
    final c = live(req, id);
    if (!req.persona.isPlatform && req.persona.orgId != c['org_id']) {
      req.fail(MockResponse.forbidden('Category belongs to a different org'));
    }
    final file = req.file('image');
    if (file == null || file.bytes.isEmpty) {
      req.badRequest('No image field found in upload');
    }
    c['image_catalog_key'] = null;
    final job = db[assetJobsTable].insert({
      'org_id': c['org_id'],
      'category_id': id,
      'polls': 0,
      'status': 'processing',
      'error': null,
    });
    return MockResponse.ok({
      'image_url': c['image_url'],
      'asset_job_id': job['id'],
      'status': 'processing',
    });
  });
}
