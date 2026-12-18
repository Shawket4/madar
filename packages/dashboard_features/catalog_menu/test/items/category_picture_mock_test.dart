// The mock backend's category pictures, called through the generated API:
// every category answers with the picture it resolves to and why, in the
// backend's order (`MadarRust/src/menu/category_image.rs`): the shop's pick
// from the library, its own upload, the automatic match, an item's picture,
// nothing.
import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/mock/category_picture_mock.dart';
import 'package:dashboard_catalog_menu/src/mock/register.dart';
import 'package:flutter_test/flutter_test.dart';

({MockServer server, MockDb db, DashboardApi api}) _api({
  Persona persona = Persona.owner,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerCatalogMenuMocks(server, db);
  return (server: server, db: db, api: DashboardApi(server));
}

String get _org => SeedIds.sabahOrg;
String _cat(String k) => MenuSeedIds.category(k);

Matcher _status(int code) =>
    isA<ApiException>().having((e) => e.status, 'status', code);

Future<Category> _read(DashboardApi api, String key) async =>
    (await api.menu.listCategories(
      orgId: _org,
    )).firstWhere((c) => c.id == _cat(key));

ApiFilePart _png() => const ApiFilePart(
  field: 'image',
  filename: 'own.png',
  bytes: [0x89, 0x50, 0x4E, 0x47],
  contentType: 'image/png',
);

void main() {
  group('GET /categories: the resolved picture', () {
    test('the seed names match the library, by name', () async {
      final s = _api();
      final rows = await s.api.menu.listCategories(orgId: _org);
      final got = {
        for (final c in rows)
          c.name: (c.resolvedImage?.source, c.resolvedImage?.catalogKey),
      };
      expect(got, {
        'Hot Coffee': ('matched', 'hot_drinks'),
        'Iced Coffee': ('matched', 'iced_coffee'),
        'Tea & More': ('matched', 'tea'),
        'Fresh Juice': ('matched', 'juices'),
        'Bakery': ('matched', 'bakery'),
        'Desserts': ('matched', 'desserts'),
        'Breakfast': ('matched', 'breakfast'),
      });
      final bakery = rows.firstWhere((c) => c.name == 'Bakery');
      expect(bakery.resolvedImage!.matchedBy, 'name');
      expect(bakery.resolvedImage!.url, categoryArtUrl('bakery'));
      expect(bakery.imageCatalogKey, isNull);
    });

    test(
      'the order: the pick, the upload, the match, an item, nothing',
      () async {
        final s = _api();
        final cats = s.db[MenuTables.categories];
        // A name the library does not know, with no item that has a picture.
        cats.update(_cat('tea'), {'name': 'Zone A'});
        for (final m in s.db[MenuTables.menuItems].where(
          (m) => m['category_id'] == _cat('tea'),
        )) {
          m['image_url'] = null;
        }
        expect((await _read(s.api, 'tea')).resolvedImage!.source, 'none');
        expect((await _read(s.api, 'tea')).resolvedImage!.url, isNull);

        // One of its items has a picture: the first by name that has one.
        final items =
            s.db[MenuTables.menuItems]
                .where((m) => m['category_id'] == _cat('tea'))
                .toList()
              ..sort(
                (a, b) =>
                    (a['name']! as String).compareTo(b['name']! as String),
              );
        items.last['image_url'] = 'https://cdn.madar.test/last.webp';
        items[1]['image_url'] = 'https://cdn.madar.test/second.webp';
        var image = (await _read(s.api, 'tea')).resolvedImage!;
        expect(image.source, 'item');
        expect(image.itemId, items[1]['id']);
        expect(image.url, 'https://cdn.madar.test/second.webp');

        // What the server's automatic match says wins over the item.
        cats.update(_cat('tea'), {'name': 'Tea & More'});
        expect((await _read(s.api, 'tea')).resolvedImage!.source, 'matched');

        // The shop's own picture wins over the match.
        cats.update(_cat('tea'), {
          'image_url': 'https://cdn.madar.test/own.webp',
        });
        image = (await _read(s.api, 'tea')).resolvedImage!;
        expect(image.source, 'override_upload');
        expect(image.url, 'https://cdn.madar.test/own.webp');

        // The shop's pick wins over its own picture.
        cats.update(_cat('tea'), {'image_catalog_key': 'croissants'});
        image = (await _read(s.api, 'tea')).resolvedImage!;
        expect(image.source, 'override_catalog');
        expect(image.catalogKey, 'croissants');
        expect(image.url, categoryArtUrl('croissants'));
      },
    );

    test('a test may say what the automatic gates answered', () async {
      final s = _api();
      s.db[MenuTables.categories].update(_cat('tea'), {
        'auto_image': {
          'source': 'matched',
          'catalog_key': 'coffee',
          'matched_by': 'items',
        },
      });
      final image = (await _read(s.api, 'tea')).resolvedImage!;
      expect(
        (image.source, image.catalogKey, image.matchedBy),
        ('matched', 'coffee', 'items'),
      );
      // …and the row a client reads never carries the mock's own field.
      final raw = await s.server.send(
        ApiRequest(
          method: 'GET',
          path: '/categories',
          query: {
            'org_id': [_org],
          },
        ),
      );
      expect(
        String.fromCharCodes(raw.bodyBytes),
        isNot(contains('auto_image')),
      );
    });
  });

  group('GET /category-images', () {
    test('the library: every kind with its names and its art', () async {
      final s = _api();
      final lib = await s.api.menu.listCategoryImages();
      expect(lib.version, 1);
      expect(lib.kinds.length, greaterThanOrEqualTo(12));
      final coffee = lib.kinds.firstWhere((k) => k.key == 'coffee');
      expect(coffee.name, 'Coffee');
      expect(coffee.nameTranslations, {'en': 'Coffee', 'ar': 'قهوة'});
      expect(coffee.imageUrl, categoryArtUrl('coffee'));
      // Every kind's art is served, as SVG text, to anyone.
      for (final k in lib.kinds) {
        final bytes = await s.api.menu.getCategoryImageArt(
          file: '${k.key}.svg',
        );
        expect(String.fromCharCodes(bytes), startsWith('<svg '), reason: k.key);
      }
      await expectLater(
        s.api.menu.getCategoryImageArt(file: 'unicorn.svg'),
        throwsA(_status(404)),
      );
    });

    test('whoever may read the menu reads the library', () async {
      final s = _api(persona: Persona.limited);
      expect((await s.api.menu.listCategoryImages()).kinds, isNotEmpty);
    });
  });

  group('PUT / DELETE /categories/{id}/image', () {
    test(
      'a pick is pinned; an unknown key is refused; clear goes back',
      () async {
        final s = _api();
        final pinned = await s.api.menu.setCategoryImage(
          id: _cat('bakery'),
          body: const SetCategoryImageRequest(catalogKey: 'croissants'),
        );
        expect(pinned.imageCatalogKey, 'croissants');
        expect(pinned.resolvedImage!.source, 'override_catalog');
        await expectLater(
          s.api.menu.setCategoryImage(
            id: _cat('bakery'),
            body: const SetCategoryImageRequest(catalogKey: 'unicorn'),
          ),
          throwsA(
            isA<ApiException>()
                .having((e) => e.status, 'status', 422)
                .having((e) => e.code, 'code', 'CATEGORY_IMAGE_UNKNOWN_KEY'),
          ),
        );
        expect((await _read(s.api, 'bakery')).imageCatalogKey, 'croissants');

        // Back to automatic drops the pick AND the shop's own picture.
        s.db[MenuTables.categories].update(_cat('bakery'), {
          'image_url': 'https://cdn.madar.test/own.webp',
        });
        final cleared = await s.api.menu.clearCategoryImage(id: _cat('bakery'));
        expect(cleared.imageCatalogKey, isNull);
        expect(cleared.imageUrl, isNull);
        expect(cleared.resolvedImage!.source, 'matched');
        expect(cleared.resolvedImage!.catalogKey, 'bakery');
      },
    );

    test(
      'refusals: no capability, another org, a category that is gone',
      () async {
        final limited = _api(persona: Persona.limited);
        await expectLater(
          limited.api.menu.setCategoryImage(
            id: _cat('bakery'),
            body: const SetCategoryImageRequest(catalogKey: 'coffee'),
          ),
          throwsA(_status(403)),
        );
        await expectLater(
          limited.api.menu.clearCategoryImage(id: _cat('bakery')),
          throwsA(_status(403)),
        );
        final s = _api();
        await expectLater(
          s.api.menu.setCategoryImage(
            id: 'no-such-category',
            body: const SetCategoryImageRequest(catalogKey: 'coffee'),
          ),
          throwsA(_status(404)),
        );
        await expectLater(
          s.api.menu.clearCategoryImage(id: 'no-such-category'),
          throwsA(_status(404)),
        );
      },
    );
  });

  group('POST /uploads/categories/{category_id}', () {
    test('accepted for processing; the pick steps aside; then the picture is '
        "the shop's own", () async {
      final s = _api();
      await s.api.menu.setCategoryImage(
        id: _cat('bakery'),
        body: const SetCategoryImageRequest(catalogKey: 'croissants'),
      );
      final res = await s.api.uploads.uploadCategoryImage(
        categoryId: _cat('bakery'),
        body: UploadImageMultipart(image: _png()),
      );
      expect(res.status, 'processing');
      // The pick is gone at once; until the picture is ready it is automatic.
      var row = await _read(s.api, 'bakery');
      expect(row.imageCatalogKey, isNull);
      expect(row.resolvedImage!.source, 'matched');
      // Processing on the first look, done on the second.
      expect(
        (await s.api.assets.getJob(id: res.assetJobId)).status,
        'processing',
      );
      expect((await s.api.assets.getJob(id: res.assetJobId)).status, 'done');
      row = await _read(s.api, 'bakery');
      expect(row.resolvedImage!.source, 'override_upload');
      expect(row.resolvedImage!.url, isNotEmpty);
      expect(row.imageUrl, row.resolvedImage!.url);
    });

    test('refusals: no file, no capability, a category that is gone', () async {
      final s = _api();
      await expectLater(
        s.api.uploads.uploadCategoryImage(
          categoryId: _cat('bakery'),
          body: const UploadImageMultipart(
            image: ApiFilePart(
              field: 'image',
              filename: 'empty.png',
              bytes: [],
            ),
          ),
        ),
        throwsA(_status(400)),
      );
      await expectLater(
        s.api.uploads.uploadCategoryImage(
          categoryId: 'no-such-category',
          body: UploadImageMultipart(image: _png()),
        ),
        throwsA(_status(404)),
      );
      final limited = _api(persona: Persona.limited);
      await expectLater(
        limited.api.uploads.uploadCategoryImage(
          categoryId: _cat('bakery'),
          body: UploadImageMultipart(image: _png()),
        ),
        throwsA(_status(403)),
      );
    });
  });

  test('a category write answers with its picture too', () async {
    final s = _api();
    final made = await s.api.menu.createCategory(
      body: CreateCategoryRequest(orgId: _org, name: 'Mystery'),
    );
    expect(made.resolvedImage!.source, 'none');
    final renamed = await s.api.menu.updateCategory(
      id: made.id,
      body: const UpdateCategoryRequest(name: 'Desserts 2'),
    );
    expect(renamed.resolvedImage, isNotNull);
    final ordered = await s.api.menu.reorderCategories(
      body: ReorderCategoriesRequest(
        orgId: _org,
        orderedIds: [
          for (final c in await s.api.menu.listCategories(orgId: _org)) c.id,
        ],
      ),
    );
    expect(ordered.every((c) => c.resolvedImage != null), isTrue);
  });
}
