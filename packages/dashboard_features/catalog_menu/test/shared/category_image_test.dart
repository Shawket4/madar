// The pure parts of a category's picture: how a resolved picture is drawn,
// and the library's search (the web's `categoryPictureKind`, `foldForSearch`
// and `kindName`).
import 'package:dashboard_api/dashboard_api.dart'
    show CategoryImage, CategoryImageKind;
import 'package:dashboard_catalog_menu/src/shared/asset_jobs.dart';
import 'package:dashboard_catalog_menu/src/shared/category_image_field.dart';
import 'package:dashboard_catalog_menu/src/shared/category_picture.dart';
import 'package:design_system/design_system.dart' show foldForSearch;
import 'package:flutter_test/flutter_test.dart';

CategoryImage _image(
  String source, {
  String? url = 'https://x.test/p',
  String? key,
}) => CategoryImage(source: source, url: url, catalogKey: key);

CategoryImageKind _kind(String key, String en, [String? ar]) =>
    CategoryImageKind(
      key: key,
      name: en,
      nameTranslations: {'en': en, 'ar': ?ar},
      imageUrl: 'https://x.test/$key.svg',
    );

void main() {
  group('categoryPictureKind', () {
    test('a drawing for a pick or a match that names its kind', () {
      expect(
        categoryPictureKind(_image('override_catalog', key: 'coffee')),
        CategoryPictureKind.art,
      );
      expect(
        categoryPictureKind(_image('matched', key: 'coffee')),
        CategoryPictureKind.art,
      );
    });

    test("a photograph for the shop's own picture or an item's", () {
      expect(
        categoryPictureKind(_image('override_upload')),
        CategoryPictureKind.photo,
      );
      expect(categoryPictureKind(_image('item')), CategoryPictureKind.photo);
    });

    test('nothing: no answer, no address, no kind, an unknown source', () {
      expect(categoryPictureKind(null), CategoryPictureKind.none);
      expect(categoryPictureKind(_image('none')), CategoryPictureKind.none);
      expect(
        categoryPictureKind(_image('matched', key: 'coffee', url: null)),
        CategoryPictureKind.none,
      );
      expect(
        categoryPictureKind(_image('override_upload', url: '')),
        CategoryPictureKind.none,
      );
      expect(categoryPictureKind(_image('matched')), CategoryPictureKind.none);
      expect(
        categoryPictureKind(_image('matched', key: '')),
        CategoryPictureKind.none,
      );
      expect(
        categoryPictureKind(_image('hologram', key: 'coffee')),
        CategoryPictureKind.none,
      );
    });
  });

  group('foldForSearch', () {
    test('lower case, one space, no ends', () {
      expect(foldForSearch('  Ice   CREAM '), 'ice cream');
    });

    test('Arabic as people type it', () {
      // Vowel marks and tatweel go.
      expect(foldForSearch('قَهْوَة'), 'قهوه');
      expect(foldForSearch('شـــاي'), 'شاي');
      // Every alef is one alef; taa marbuta is haa; alef maqsura is yaa.
      expect(foldForSearch('أإآٱ'), 'اااا');
      expect(foldForSearch('شيشة'), foldForSearch('شيشه'));
      expect(foldForSearch('حلوى'), foldForSearch('حلوي'));
    });
  });

  group('searchCategoryKinds', () {
    final kinds = [
      _kind('ice_cream', 'Ice cream', 'آيس كريم'),
      _kind('hot_drinks', 'Hot drinks', 'مشروبات ساخنة'),
      _kind('shisha', 'Shisha', 'شيشة'),
    ];
    List<String> found(String q) => [
      for (final k in searchCategoryKinds(kinds, q)) k.key,
    ];

    test('nothing typed: every kind, in the library order', () {
      expect(found(''), ['ice_cream', 'hot_drinks', 'shisha']);
      expect(found('   '), ['ice_cream', 'hot_drinks', 'shisha']);
    });

    test('the name, the key and every translation, in any language', () {
      expect(found('CREAM'), ['ice_cream']);
      expect(found('hot dr'), ['hot_drinks']);
      expect(found('ايس'), ['ice_cream']);
      expect(found('ساخنه'), ['hot_drinks']);
      expect(found('sh'), ['shisha']);
      expect(found('zzz'), isEmpty);
    });
  });

  group('categoryKindName', () {
    test("the page's language, else English", () {
      final k = _kind('tea', 'Tea', 'شاي');
      expect(categoryKindName(k, 'ar'), 'شاي');
      expect(categoryKindName(k, 'ar-EG'), 'شاي');
      expect(categoryKindName(k, 'en'), 'Tea');
      expect(categoryKindName(k, 'fr'), 'Tea');
      expect(categoryKindName(_kind('tea', 'Tea'), 'ar'), 'Tea');
      expect(categoryKindName(_kind('tea', 'Tea', ''), 'ar'), 'Tea');
    });
  });

  group('imageMimeOf', () {
    test('by the file name, any case', () {
      expect(imageMimeOf('a.PNG'), 'image/png');
      expect(imageMimeOf('a.jpg'), 'image/jpeg');
      expect(imageMimeOf('a.b.jpeg'), 'image/jpeg');
      expect(imageMimeOf('a.webp'), 'image/webp');
      expect(imageMimeOf('menu.pdf'), 'application/octet-stream');
      expect(imageMimeOf('noext'), 'application/octet-stream');
    });
  });
}
