// MENU-ITEMS-117..122: a category's picture in the category editor and on
// the Categories tab (the web's `features/menu/category-image-field.tsx`,
// `docs/fdash/inventory/catalog_menu.md` §1k): which picture the
// category shows and why, and the three things an owner can do about it:
// pick one from the built-in library, upload their own, go back to
// automatic. Driven through the real shell on the mock backend.
import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/shared/asset_jobs.dart';
import 'package:dashboard_catalog_menu/src/mock/category_picture_mock.dart';
import 'package:dashboard_catalog_menu/src/shared/category_image_field.dart';
import 'package:dashboard_catalog_menu/src/shared/category_picture.dart';
import 'package:dashboard_catalog_menu/src/shared/sortable.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const String _image = '/categories/{id}/image';
const String _upload = '/uploads/categories/{category_id}';
const String _library = '/category-images';
const String _art = '/category-images/{file}';
const String _job = '/assets/jobs/{id}';

final List<int> _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

Future<DashHarness> _open(
  WidgetTester tester, {
  ({MockServer server, MockDb db})? seeded,
  String locale = 'en',
  Persona persona = Persona.owner,
}) async {
  final h = await pumpItems(
    tester,
    seeded: seeded,
    locale: locale,
    persona: persona,
  );
  await openCategories(h);
  return h;
}

/// Opens the editor of the category whose card reads [title].
Future<void> _edit(DashHarness h, String title) async {
  await openCardMenu(h, title);
  await pickMenu(h, h.t('common.edit'));
}

/// [f] in the row of the category called [name].
Finder inRow(String name, Finder f) => find.descendant(
  of: find.byWidgetPredicate((w) => w is MenuSortableRow && w.name == name),
  matching: f,
);

Finder get _field => find.byType(CategoryImageField);
Finder _inField(Finder f) => find.descendant(of: _field, matching: f);
Finder get _fieldArt => _inField(find.byType(MadarCategoryArt));
Finder get _fieldPhoto => _inField(find.byKey(CategoryPicture.photoKey));
Finder get _libraryGrid => find.byKey(CategoryImageField.libraryKey);
Finder _kind(String key) => find.byKey(CategoryImageField.kindKey(key));

/// The address of the photograph [photo] finds (decoded for its tile).
String _photoUrl(WidgetTester tester, Finder photo) {
  var provider = tester.widget<Image>(photo).image;
  if (provider is ResizeImage) provider = provider.imageProvider;
  return (provider as NetworkImage).url;
}

/// How many times the drawing of [key] was read from the server.
int _artReads(DashHarness h, String key) => callsOf(
  h,
  'GET',
  _art,
).where((c) => c.path == '/category-images/$key.svg').length;

String _reason(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(CategoryImageField.reasonKey)).data!;

void main() {
  group('which picture, and why', () {
    testWidgets(
      'MENU-ITEMS-118 a picture matched from the name says so and draws '
      "the library's art",
      (tester) async {
        final h = await _open(tester);
        await _edit(h, 'Bakery');
        expect(_inField(find.text('Picture')), findsOneWidget);
        expect(_reason(tester), 'Picked automatically from the name');
        expect(
          _inField(find.text("Shown on the till's category boxes.")),
          findsOneWidget,
        );
        // The art is read from the server that listed it, once (the card
        // behind the dialog shows the same drawing), and drawn in the page's
        // ink.
        expect(_artReads(h, 'bakery'), 1);
        final art = tester.widget<MadarCategoryArt>(_fieldArt);
        expect(art.svg, mockCategoryArt);
        expect(art.color, tester.element(_field).madarColors.textPrimary);
        // Nothing to go back to: it is automatic already.
        expect(_inField(find.text('Back to automatic')), findsNothing);
        expect(_inField(find.text('Choose from the library')), findsOneWidget);
        expect(_inField(find.text('Upload your own')), findsOneWidget);
      },
    );

    testWidgets(
      'MENU-ITEMS-118 the other reasons: from its items, from an item, '
      'chosen, none',
      (tester) async {
        final s = itemsServer();
        final cats = s.db[MenuTables.categories];
        cats
          ..update(category('hot'), {
            'auto_image': {
              'source': 'matched',
              'catalog_key': 'coffee',
              'matched_by': 'items',
            },
          })
          ..update(category('iced'), {
            'auto_image': {
              'source': 'item',
              'item_id': item('cortado'),
              'url': 'https://cdn.madar.test/cortado.webp',
            },
          })
          ..update(category('juice'), {
            'image_url': 'https://cdn.madar.test/own.webp',
          })
          ..update(category('bakery'), {'image_catalog_key': 'croissants'})
          ..update(category('breakfast'), {
            'auto_image': {'source': 'none'},
          })
          // A source this build does not know is no picture.
          ..update(category('dessert'), {
            'auto_image': {'source': 'hologram', 'url': 'https://x.test/y'},
          });
        final h = await _open(tester, seeded: s);

        Future<void> expectReason(
          String card,
          String reason, {
          bool art = false,
          String? photo,
          bool chosen = false,
        }) async {
          await _edit(h, card);
          expect(_reason(tester), reason, reason: card);
          expect(_fieldArt, art ? findsOneWidget : findsNothing, reason: card);
          if (photo == null) {
            expect(_fieldPhoto, findsNothing, reason: card);
          } else {
            expect(_photoUrl(tester, _fieldPhoto), photo, reason: card);
          }
          expect(
            _inField(find.text('Back to automatic')),
            chosen ? findsOneWidget : findsNothing,
            reason: card,
          );
          await h.tap(inSurface(find.text('Cancel')));
        }

        await expectReason(
          'Hot Coffee',
          'Picked automatically from the items in it',
          art: true,
        );
        await expectReason(
          'Iced Coffee',
          'From an item in this category',
          photo: 'https://cdn.madar.test/cortado.webp',
        );
        await expectReason(
          'Fresh Juice',
          'Chosen by you',
          photo: 'https://cdn.madar.test/own.webp',
          chosen: true,
        );
        await expectReason('Bakery', 'Chosen by you', art: true, chosen: true);
        await expectReason('Breakfast', 'No picture yet');
        await expectReason('Desserts', 'No picture yet');
      },
    );

    testWidgets('MENU-ITEMS-118 a new category has no picture to change yet', (
      tester,
    ) async {
      final h = await _open(tester);
      await h.tapText('New category');
      expect(_field, findsNothing);
      expect(
        inSurface(
          find.text(
            'A picture is picked automatically once the category is saved. '
            'You can change it then.',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('MENU-ITEMS-118 / 119 in Arabic', (tester) async {
      final h = await _open(tester, locale: 'ar');
      await _edit(h, 'مخبوزات');
      expect(_reason(tester), 'اختيرت تلقائيًا من الاسم');
      expect(_inField(find.text('الصورة')), findsOneWidget);
      expect(_inField(find.text('اختر من المكتبة')), findsOneWidget);
      expect(_inField(find.text('ارفع صورتك')), findsOneWidget);
      await h.tap(_inField(find.text('اختر من المكتبة')));
      // The kinds are named in Arabic.
      expect(
        find.descendant(
          of: _kind('croissants'),
          matching: find.text('كرواسون'),
        ),
        findsOneWidget,
      );
    });
  });

  group('the Categories tab', () {
    testWidgets("MENU-ITEMS-117 each card shows the category's picture", (
      tester,
    ) async {
      final s = itemsServer();
      s.db[MenuTables.categories]
        ..update(category('juice'), {
          'image_url': 'https://cdn.madar.test/own.webp',
        })
        ..update(category('breakfast'), {
          'auto_image': {'source': 'none'},
        });
      await _open(tester, seeded: s);
      // The library's art for a match.
      expect(inRow('Bakery', find.byType(MadarCategoryArt)), findsOneWidget);
      // The shop's own picture.
      expect(
        _photoUrl(
          tester,
          inRow('Fresh Juice', find.byKey(CategoryPicture.photoKey)),
        ),
        'https://cdn.madar.test/own.webp',
      );
      // No picture: the tag, as before.
      expect(inRow('Breakfast', find.byType(MadarCategoryArt)), findsNothing);
      expect(
        inRow('Breakfast', find.byKey(CategoryPicture.photoKey)),
        findsNothing,
      );
      expect(
        inRow(
          'Breakfast',
          find.byWidgetPredicate((w) => w is DashIcon && w.name == 'tag'),
        ),
        findsOneWidget,
      );
    });

  });

  group('choosing from the library', () {
    testWidgets(
      'MENU-ITEMS-119 / 120 lists every kind, searches in both languages, '
      'pins the pick and closes',
      (tester) async {
        final h = await _open(tester);
        await _edit(h, 'Bakery');
        expect(_libraryGrid, findsNothing);
        // Read once: the combined categories under the list draw from it too.
        expect(callsOf(h, 'GET', _library), hasLength(1));
        await h.tap(_inField(find.text('Choose from the library')));
        expect(callsOf(h, 'GET', _library), hasLength(1));
        expect(_libraryGrid, findsOneWidget);
        expect(find.bySemanticsLabel('Picture library'), findsOneWidget);
        // The one it shows now is marked.
        expect(
          tester.getSemantics(_kind('bakery')).flagsCollection.isSelected,
          Tristate.isTrue,
        );
        expect(
          tester.getSemantics(_kind('coffee')).flagsCollection.isSelected,
          Tristate.isFalse,
        );

        // Every kind is there: the first rows in view, the rest a scroll away.
        final seen = <String>{};
        void look() => seen.addAll([
          for (final (key, _, _) in mockCategoryKinds)
            if (_kind(key).evaluate().isNotEmpty) key,
        ]);
        look();
        expect(seen, contains('coffee'));
        expect(seen, isNot(contains('shisha')));
        await h.scrollUntilVisible(
          _kind('shisha'),
          delta: 60,
          scrollable: find.descendant(
            of: _libraryGrid,
            matching: find.byType(Scrollable),
          ),
        );
        look();
        expect(seen, {for (final (key, _, _) in mockCategoryKinds) key});
        expect(_artReads(h, 'shisha'), 1);

        final search = labelIn(_field, 'Search pictures');
        List<String> shown() => [
          for (final (key, _, _) in mockCategoryKinds)
            if (_kind(key).evaluate().isNotEmpty) key,
        ];
        await h.enterText(search, '  CREAM ');
        expect(shown(), ['ice_cream']);
        // An Arabic word finds the kind while the page is in English…
        await h.enterText(search, 'كرواسون');
        expect(shown(), ['croissants']);
        // …written as people type it (haa for taa marbuta, a bare alef).
        await h.enterText(search, 'شيشه');
        expect(shown(), ['shisha']);
        await h.enterText(search, 'zzz');
        expect(shown(), isEmpty);
        expect(_inField(find.text('No picture matches')), findsOneWidget);

        await h.enterText(search, 'croi');
        await h.tap(_kind('croissants'));
        final put = lastCall(h, 'PUT', _image);
        expect(put.path, '/categories/${category('bakery')}/image');
        expect(put.body, {'catalog_key': 'croissants'});
        // The list is read again, the editor follows it, the library closes.
        expect(_reason(tester), 'Chosen by you');
        expect(_libraryGrid, findsNothing);
        expect(_inField(find.text('Back to automatic')), findsOneWidget);
        expect(_fieldArt, findsOneWidget);
        expect(_artReads(h, 'croissants'), 1);
        // Opened again, the search starts empty.
        await h.tap(_inField(find.text('Choose from the library')));
        expect(_kind('coffee'), findsOneWidget);
        expect(
          tester.getSemantics(_kind('croissants')).flagsCollection.isSelected,
          Tristate.isTrue,
        );
      },
    );

    testWidgets('MENU-ITEMS-119 (intent) pointing at Choose from the library '
        'warms the library; opening it asks nothing more', (tester) async {
      final h = await _open(tester);
      await _edit(h, 'Bakery');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      expect(callsOf(h, 'GET', _library), hasLength(1));
      final choose = _inField(find.text('Choose from the library'));
      await mouse.moveTo(tester.getCenter(choose.hitTestable()));
      await h.settle();
      expect(callsOf(h, 'GET', _library), hasLength(1));
      await h.tap(choose);
      expect(_libraryGrid, findsOneWidget);
      expect(callsOf(h, 'GET', _library), hasLength(1));
    });

    testWidgets(
      'MENU-ITEMS-120 a pick the server refuses says why and keeps the '
      'library open',
      (tester) async {
        final s = itemsServer();
        final h = await _open(tester, seeded: s);
        await _edit(h, 'Bakery');
        await h.tap(_inField(find.text('Choose from the library')));
        // Deleted elsewhere while the editor was open.
        s.db[MenuTables.categories].update(category('bakery'), {
          'deleted_at': '2026-12-03T09:00:00Z',
        });
        await h.tap(_kind('coffee'));
        expect(_libraryGrid, findsOneWidget);
        await h.expectToast(
          h.refusalWords(MockResponse.notFound('Category not found')),
        );
      },
    );
  });

  group('back to automatic', () {
    testWidgets(
      'MENU-ITEMS-122 clears the choice; the automatic picture is back',
      (tester) async {
        final s = itemsServer();
        s.db[MenuTables.categories].update(category('bakery'), {
          'image_catalog_key': 'croissants',
        });
        final h = await _open(tester, seeded: s);
        await _edit(h, 'Bakery');
        expect(_reason(tester), 'Chosen by you');
        await h.tap(_inField(find.text('Back to automatic')));
        expect(
          lastCall(h, 'DELETE', _image).path,
          '/categories/${category('bakery')}/image',
        );
        expect(_reason(tester), 'Picked automatically from the name');
        expect(_inField(find.text('Back to automatic')), findsNothing);
      },
    );
  });

  group('uploading your own', () {
    testWidgets(
      'MENU-ITEMS-121 uploads now, waits for the picture to be prepared, '
      'then shows it',
      (tester) async {
        final h = await _open(tester);
        await _edit(h, 'Bakery');
        h.files.imageQueue.add(
          PickedFile(name: 'mine.png', bytes: _png, mimeType: 'image/png'),
        );
        await h.tap(_inField(find.text('Upload your own')));
        final post = lastCall(h, 'POST', _upload);
        expect(post.path, '/uploads/categories/${category('bakery')}');
        expect(_reason(tester), 'Your picture is being prepared…');
        expect(callsOf(h, 'GET', _job), hasLength(1));
        await tester.pump(assetPollEvery);
        await h.settle();
        expect(callsOf(h, 'GET', _job), hasLength(2));
        expect(_reason(tester), 'Chosen by you');
        expect(_fieldPhoto, findsOneWidget);
        expect(_inField(find.text('Back to automatic')), findsOneWidget);
        await h.flushTimers();
      },
    );

    testWidgets('MENU-ITEMS-121 nothing picked: nothing sent', (tester) async {
      final h = await _open(tester);
      await _edit(h, 'Bakery');
      await h.tap(_inField(find.text('Upload your own')));
      expect(callsOf(h, 'POST', _upload), isEmpty);
      expect(_reason(tester), 'Picked automatically from the name');
    });

    testWidgets('MENU-ITEMS-121 not an image, or too large: said under the '
        'buttons, nothing sent', (tester) async {
      final h = await _open(tester);
      await _edit(h, 'Bakery');
      h.files.imageQueue.add(
        const PickedFile(
          name: 'menu.pdf',
          bytes: [1, 2, 3],
          mimeType: 'application/pdf',
        ),
      );
      await h.tap(_inField(find.text('Upload your own')));
      expect(
        _inField(find.text('Selected file must be an image')),
        findsOneWidget,
      );
      h.files.imageQueue.add(
        PickedFile(
          name: 'big.png',
          bytes: List<int>.filled(5 * 1024 * 1024 + 1, 0),
          mimeType: 'image/png',
        ),
      );
      await h.tap(_inField(find.text('Upload your own')));
      expect(
        _inField(find.text('Image size exceeds 5MB limit')),
        findsOneWidget,
      );
      expect(callsOf(h, 'POST', _upload), isEmpty);
    });

    testWidgets('MENU-ITEMS-121 a picture that could not be prepared says so', (
      tester,
    ) async {
      final s = itemsServer();
      final h = await _open(tester, seeded: s);
      await _edit(h, 'Bakery');
      h.files.imageQueue.add(
        PickedFile(name: 'mine.png', bytes: _png, mimeType: 'image/png'),
      );
      await h.tap(_inField(find.text('Upload your own')));
      for (final job in s.db['asset_jobs'].where((j) => true)) {
        job['fail'] = 'unsupported image';
      }
      await tester.pump(assetPollEvery);
      await h.settle();
      expect(_inField(find.text('unsupported image')), findsOneWidget);
      expect(_reason(tester), 'Picked automatically from the name');
      await h.flushTimers();
    });

    testWidgets('MENU-ITEMS-121 an upload the server refuses says why', (
      tester,
    ) async {
      final s = itemsServer();
      final h = await _open(tester, seeded: s);
      await _edit(h, 'Bakery');
      s.db[MenuTables.categories].update(category('bakery'), {
        'deleted_at': '2026-12-03T09:00:00Z',
      });
      h.files.imageQueue.add(
        PickedFile(name: 'mine.png', bytes: _png, mimeType: 'image/png'),
      );
      await h.tap(_inField(find.text('Upload your own')));
      expect(
        _inField(
          find.text(
            h.refusalWords(MockResponse.notFound('Category not found')),
          ),
        ),
        findsOneWidget,
      );
      expect(_reason(tester), 'Picked automatically from the name');
    });

    testWidgets(
      'MENU-ITEMS-121 (divergence) a picture still not ready after a minute: the '
      'section stops waiting',
      (tester) async {
        final s = itemsServer();
        final h = await _open(tester, seeded: s);
        await _edit(h, 'Bakery');
        h.files.imageQueue.add(
          PickedFile(name: 'mine.png', bytes: _png, mimeType: 'image/png'),
        );
        await h.tap(_inField(find.text('Upload your own')));
        // A job that stays in the queue.
        for (final job in s.db['asset_jobs'].where((j) => true)) {
          job['polls'] = -1000;
        }
        expect(_reason(tester), 'Your picture is being prepared…');
        // No second upload while the first is being prepared.
        h.files.imageQueue.add(
          PickedFile(name: 'again.png', bytes: _png, mimeType: 'image/png'),
        );
        await h.tap(_inField(find.text('Upload your own')));
        expect(callsOf(h, 'POST', _upload), hasLength(1));

        await tester.pump(assetPollEvery);
        await h.settle();
        expect(callsOf(h, 'GET', _job), hasLength(2));
        expect(_reason(tester), 'Your picture is being prepared…');
        s.db.clock.advance(assetPollLimit);
        await tester.pump(assetPollEvery);
        await h.settle();
        expect(callsOf(h, 'GET', _job), hasLength(3));
        expect(_reason(tester), 'Picked automatically from the name');
        // …and it has stopped asking.
        await tester.pump(assetPollEvery);
        await h.settle();
        expect(callsOf(h, 'GET', _job), hasLength(3));
      },
    );

    testWidgets('MENU-ITEMS-121 the dialog closed while the picture is being '
        'prepared: nothing keeps asking', (tester) async {
      final h = await _open(tester);
      await _edit(h, 'Bakery');
      h.files.imageQueue.add(
        PickedFile(name: 'mine.png', bytes: _png, mimeType: 'image/png'),
      );
      await h.tap(_inField(find.text('Upload your own')));
      expect(callsOf(h, 'GET', _job), hasLength(1));
      await h.tap(inSurface(find.text('Cancel')));
      expect(_field, findsNothing);
      await tester.pump(assetPollEvery);
      await h.settle();
      expect(callsOf(h, 'GET', _job), hasLength(1));
    });

    testWidgets('MENU-ITEMS-121 an upload closes the library', (tester) async {
      final h = await _open(tester);
      await _edit(h, 'Bakery');
      await h.tap(_inField(find.text('Choose from the library')));
      expect(_libraryGrid, findsOneWidget);
      h.files.imageQueue.add(
        PickedFile(name: 'mine.png', bytes: _png, mimeType: 'image/png'),
      );
      await h.tap(_inField(find.text('Upload your own')));
      expect(_libraryGrid, findsNothing);
      await tester.pump(assetPollEvery);
      await h.settle();
      await h.flushTimers();
    });
  });

  group('when things are not as expected', () {
    testWidgets(
      'MENU-ITEMS-119 (divergence) the library cannot be read: it says so, and Retry '
      'reads it again',
      (tester) async {
        final s = itemsServer();
        final refusal = MockResponse.error(500, 'boom');
        s.server.fail('GET', _library, refusal, times: null);
        final h = await _open(tester, seeded: s);
        await _edit(h, 'Bakery');
        await h.tap(_inField(find.text('Choose from the library')));
        expect(_libraryGrid, findsNothing);
        expect(_inField(find.text(h.refusalWords(refusal))), findsOneWidget);
        expect(_inField(find.text('No picture matches')), findsNothing);
        s.server.clearFailures();
        final reads = callsOf(h, 'GET', _library).length;
        await h.tap(_inField(find.text('Retry')));
        expect(_libraryGrid, findsOneWidget);
        expect(callsOf(h, 'GET', _library), hasLength(reads + 1));
      },
    );

    testWidgets(
      'MENU-ITEMS-117 (divergence) a drawing that cannot be read: the tag on the '
      'card, and it is read again the next time it shows',
      (tester) async {
        final s = itemsServer();
        s.server.fail(
          'GET',
          _art,
          MockResponse.error(500, 'boom'),
          times: null,
        );
        final h = await _open(tester, seeded: s);
        expect(inRow('Bakery', find.byType(MadarCategoryArt)), findsNothing);
        expect(
          inRow(
            'Bakery',
            find.byWidgetPredicate((w) => w is DashIcon && w.name == 'tag'),
          ),
          findsOneWidget,
        );
        expect(_artReads(h, 'bakery'), 1);
        // Away and back: the drawing is asked for again, and shows.
        s.server.clearFailures();
        await h.go(itemsPath);
        await openCategories(h);
        expect(_artReads(h, 'bakery'), 2);
        expect(inRow('Bakery', find.byType(MadarCategoryArt)), findsOneWidget);
      },
    );

    testWidgets('MENU-ITEMS-117 a server from before resolved pictures: the '
        "category's own picture, as before", (tester) async {
      final s = itemsServer();
      s.db[MenuTables.categories].update(category('juice'), {
        'image_url': 'https://cdn.madar.test/own.webp',
      });
      s.server.on(
        'GET',
        '/categories',
        (req) => MockResponse.ok(
          s.db[MenuTables.categories].query(
            filters: {'org_id': sabahOrg},
            where: (c) => c['deleted_at'] == null,
            sort: 'display_order',
          ),
        ),
      );
      final h = await _open(tester, seeded: s);
      expect(find.byType(MadarCategoryArt), findsNothing);
      expect(callsOf(h, 'GET', _art), isEmpty);
      expect(
        _photoUrl(tester, inRow('Fresh Juice', find.byType(Image))),
        'https://cdn.madar.test/own.webp',
      );
      expect(
        inRow(
          'Bakery',
          find.byWidgetPredicate((w) => w is DashIcon && w.name == 'tag'),
        ),
        findsOneWidget,
      );
      await _edit(h, 'Bakery');
      expect(_reason(tester), 'No picture yet');
    });
  });
}
