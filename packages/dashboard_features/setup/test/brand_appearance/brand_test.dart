// `/settings/brand` Brand (SET-BRD-001 … 021), driven through the app shell
// on the mock server.
import 'dart:typed_data';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/brand_appearance/brand_data.dart';
import 'package:dashboard_setup/src/brand_appearance/card_face.dart';
import 'package:dashboard_setup/src/shared/social_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'support.dart';

const String _sabahUrl = 'https://sabah-coffee.madar-pos.cloud';

Finder _links() => inBrand(find.byType(SocialLinksFields));
Finder _field(int i) =>
    find.descendant(of: _links(), matching: find.byType(EditableText)).at(i);
String _text(WidgetTester tester, int i) =>
    tester.widget<EditableText>(_field(i)).controller.text;
Finder _choose(String uploader) => inKey(uploader, find.text('Choose Image'));
Finder _replace(String uploader) => inKey(
  uploader,
  find.byWidgetPredicate((w) => w is DashIconButton && w.icon == 'upload'),
);
Finder _card() => inBrand(find.byType(BrandCardFace));
Finder _inCard(Finder f) => find.descendant(of: _card(), matching: f);

/// Sabah with [changes] applied to its row before the page opens.
({MockServer server, MockDb db}) _sabah([Map<String, Object?>? changes]) {
  final m = setupMockServer();
  if (changes != null) m.db['orgs'].update(SeedIds.sabahOrg, changes);
  return m;
}

void main() {
  group('page', () {
    testWidgets('SET-BRD-001 the pane header: "Brand" and its description', (
      tester,
    ) async {
      final h = await pumpBrand(tester);
      expect(inBrand(find.text('Brand')), findsOneWidget);
      expect(inBrand(find.text(h.t('settings.brandDesc'))), findsOneWidget);
      expect(h.server.callsTo(orgRoute, method: 'GET'), isNotEmpty);
      expect(h.server.callsTo(orgRoute).map((c) => c.path).toSet(), {
        '/orgs/${SeedIds.sabahOrg}',
      });
    });

    testWidgets('a failed read says so, with Retry: never an empty shop', (
      tester,
    ) async {
      final m = setupMockServer();
      m.server.fail('GET', orgRoute, MockResponse.error(500, 'boom'));
      final h = await pumpBrand(tester, backend: m);
      expect(byKey('brand-failed'), findsOneWidget);
      expect(byKey('brand-logo'), findsNothing);
      await h.tap(inBrand(find.text('Retry')));
      expect(byKey('brand-logo'), findsOneWidget);
    });

    testWidgets("who can't read the business is told so, and nothing is "
        'asked', (tester) async {
      final h = await pumpBrand(tester, persona: Persona.manager);
      expect(find.byType(Restricted), findsOneWidget);
      expect(byKey('brand-logo'), findsNothing);
      expect(h.location.path, '/settings/brand');
    });

    testWidgets('its links and addresses moved: a link to them', (
      tester,
    ) async {
      final h = await pumpBrand(tester);
      await h.tap(byKey('brand-links-moved'));
      expect(h.location.path, '/settings/links-qr');
    });

    testWidgets('Remove asks first, then clears the picture alone', (
      tester,
    ) async {
      final logo = 'data:image/png;base64,${base64Of(samplePng)}';
      final h = await pumpBrand(tester, backend: _sabah({'logo_url': logo}));
      await h.tap(
        inKey(
          'brand-logo',
          find.byWidgetPredicate(
            (w) => w is DashIconButton && w.icon != 'upload',
          ),
        ),
      );
      expect(find.text(h.t('settings.removeLogo')), findsOneWidget);
      await h.tap(
        find.descendant(
          of: find.byType(DashConfirmDialog),
          matching: find.text(h.t('common.remove')),
        ),
      );
      expect(h.server.callsTo(orgRoute, method: 'PATCH').single.body, {
        'logo_url': null,
      });
    });

    testWidgets('SET-BRD-004 the tier notice when custom branding is off', (
      tester,
    ) async {
      final h = await pumpBrand(
        tester,
        backend: _sabah({'custom_branding': false}),
      );
      expect(inBrand(find.text(h.t('settings.brandTierOff'))), findsOneWidget);
      expect(
        inBrand(find.text(h.t('settings.brandTierOffHint'))),
        findsOneWidget,
      );
      expect(inKey('brand-tier-off', find.byType(DashIcon)), findsOneWidget);
    });

    testWidgets('SET-BRD-004 no notice on the branding tier', (tester) async {
      final h = await pumpBrand(tester);
      expect(inBrand(find.text(h.t('settings.brandTierOff'))), findsNothing);
    });
  });

  group('uploads', () {
    testWidgets('SET-BRD-005 Logo: header, the current logo, the hint', (
      tester,
    ) async {
      final logo = 'data:image/png;base64,${base64Of(samplePng)}';
      final h = await pumpBrand(tester, backend: _sabah({'logo_url': logo}));
      expect(inBrand(find.text('Logo')), findsOneWidget);
      expect(inBrand(find.text(h.t('settings.logoHint'))), findsOneWidget);
      expect(
        tester.widget<DashImageUploader>(inBrand(byKey('brand-logo'))).value,
        logo,
      );
      expect(inKey('brand-logo', find.byType(Image)), findsOneWidget);
      expect(_choose('brand-logo'), findsNothing);
    });

    testWidgets('SET-BRD-006 upload a logo: the file, Uploading…, the toast, '
        'the re-read, the logo on the card', (tester) async {
      final m = setupMockServer();
      final h = await pumpBrand(tester, backend: m);
      final reads = h.server.callsTo(orgRoute, method: 'GET').length;
      expect(_inCard(byKey('card-logo')), findsNothing);
      queueImage(h);
      final gate = m.server.hold('PUT', logoRoute);
      await h.tap(_choose('brand-logo'));
      expect(inKey('brand-logo', find.text('Uploading...')), findsOneWidget);
      gate.release();
      await h.settle();
      final put = h.server.callsTo(logoRoute, method: 'PUT').single;
      expect(put.path, '/orgs/${SeedIds.sabahOrg}/logo');
      expect(put.files.single.field, 'logo');
      expect(put.files.single.contentType, 'image/png');
      expect(put.files.single.bytes, samplePng);
      await h.expectToast('Logo updated');
      expect(
        h.server.callsTo(orgRoute, method: 'GET').length,
        reads + 1,
        reason: 'the org is read again',
      );
      expect(_inCard(byKey('card-logo')), findsOneWidget);
      expect(inKey('brand-logo', find.byType(Image)), findsOneWidget);
    });

    testWidgets('SET-BRD-008 not an image, or over 5 MB: refused in red under '
        'the box, nothing sent', (tester) async {
      final h = await pumpBrand(tester);
      queueImage(h, name: 'notes.txt', mimeType: 'text/plain');
      await h.tap(_choose('brand-logo'));
      expect(
        inKey('brand-logo', find.text('Selected file must be an image')),
        findsOneWidget,
      );
      expect(
        inKey('brand-logo', find.text(h.t('settings.logoHint'))),
        findsNothing,
      );
      queueImage(h, bytes: Uint8List(5 * 1024 * 1024 + 1));
      await h.tap(_choose('brand-logo'));
      expect(
        inKey('brand-logo', find.text('Image size exceeds 5MB limit')),
        findsOneWidget,
      );
      expect(h.server.callsTo(logoRoute), isEmpty);
    });

    testWidgets('SET-BRD-009 a failed upload toasts the server\'s '
        'words and shows the same words under the box', (tester) async {
      final logo = 'data:image/png;base64,${base64Of(samplePng)}';
      final m = _sabah({'logo_url': logo});
      const words = 'The image is too large to store';
      m.server.fail('PUT', logoRoute, MockResponse.error(413, words));
      final h = await pumpBrand(tester, backend: m);
      queueImage(h);
      await h.tap(_replace('brand-logo'));
      await h.expectToast(words);
      expect(inKey('brand-logo', find.text(words)), findsOneWidget);
      expect(
        inKey('brand-logo', find.text(h.t('settings.logoHint'))),
        findsNothing,
      );
      expect(
        tester.widget<DashImageUploader>(inBrand(byKey('brand-logo'))).value,
        logo,
        reason: 'the previous logo stays',
      );
    });

    testWidgets('SET-BRD-010 Card image: header, hint, upload, toast, the '
        'band on the card', (tester) async {
      final h = await pumpBrand(tester);
      expect(inBrand(find.text('Card image')), findsOneWidget);
      expect(inBrand(find.text(h.t('settings.cardImageHint'))), findsOneWidget);
      expect(_inCard(byKey('card-band')), findsNothing);
      final reads = h.server.callsTo(orgRoute, method: 'GET').length;
      queueImage(h, name: 'band.jpg', mimeType: 'image/jpeg');
      await h.tap(_choose('brand-card-image'));
      final put = h.server.callsTo(cardImageRoute, method: 'PUT').single;
      expect(put.path, '/orgs/${SeedIds.sabahOrg}/card-image');
      expect(put.files.single.field, 'image');
      await h.expectToast('Card image updated');
      expect(h.server.callsTo(orgRoute, method: 'GET').length, reads + 1);
      expect(_inCard(byKey('card-band')), findsOneWidget);
    });

    testWidgets('SET-BRD-010 card image refusals: not an image', (
      tester,
    ) async {
      final h = await pumpBrand(tester);
      queueImage(h, name: 'clip.mp4', mimeType: 'video/mp4');
      await h.tap(_choose('brand-card-image'));
      expect(
        inKey('brand-card-image', find.text('Selected file must be an image')),
        findsOneWidget,
      );
      expect(h.server.callsTo(cardImageRoute), isEmpty);
    });

    testWidgets('SET-BRD-021 (divergence) the same file can be chosen twice; '
        'a picker cancel sends nothing', (tester) async {
      final h = await pumpBrand(tester);
      await h.tap(_choose('brand-logo'));
      expect(h.server.callsTo(logoRoute), isEmpty, reason: 'cancelled');
      queueImage(h);
      await h.tap(_choose('brand-logo'));
      await h.expectToast('Logo updated');
      queueImage(h);
      await h.tap(_replace('brand-logo'));
      await h.expectToast('Logo updated');
      expect(h.server.callsTo(logoRoute, method: 'PUT'), hasLength(2));
    });
  });

  group('card preview', () {
    testWidgets('SET-BRD-018 the card face: 3 of 5 stamps, the line, the '
        'member, the program and the org', (tester) async {
      final h = await pumpBrand(tester);
      expect(
        inBrand(find.text('How the loyalty card will look')),
        findsOneWidget,
      );
      expect(_inCard(find.text('Sabah Coffee')), findsOneWidget);
      expect(_inCard(find.text('LOYALTY')), findsOneWidget);
      expect(_inCard(find.text('3')), findsOneWidget);
      expect(_inCard(find.text('of 5 orders')), findsOneWidget);
      expect(
        _inCard(find.text('2 more orders to your next reward.')),
        findsOneWidget,
      );
      expect(_inCard(find.text('MEMBER')), findsOneWidget);
      expect(_inCard(find.text('MEMBER NAME')), findsOneWidget);
      final stamps = tester.widget<StampRow>(_inCard(find.byType(StampRow)));
      expect((stamps.earned, stamps.target), (3, 5));
      // Two to go are numbered; the three done carry a check.
      expect(_inCard(find.text('4')), findsOneWidget);
      expect(_inCard(find.text('5')), findsOneWidget);
      expect(
        _inCard(
          find.byWidgetPredicate((w) => w is DashIcon && w.name == 'check'),
        ),
        findsNWidgets(3),
      );
      expect(h.t('nav.loyalty'), 'Loyalty');
    });

    testWidgets('SET-BRD-019 the card wears the org\'s colours', (
      tester,
    ) async {
      await pumpBrand(tester);
      final face = tester.widget<BrandCardFace>(_card());
      expect(face.brand.background, '#FFF7ED');
      expect(face.brand.foreground, '#431407');
      expect(face.brand.accent, '#C2410C');
      final box = tester.widget<Container>(
        find.descendant(of: _card(), matching: find.byType(Container)).first,
      );
      expect((box.decoration! as BoxDecoration).color, const Color(0xFFFFF7ED));
    });

    testWidgets('SET-BRD-019 an unreadable foreground is replaced by paper', (
      tester,
    ) async {
      await pumpBrand(
        tester,
        backend: _sabah({
          'brand_background': '#0B3D2E',
          'brand_foreground': '#123A2C',
          'brand_accent': 'teal',
        }),
      );
      final face = tester.widget<BrandCardFace>(_card());
      expect(face.brand.foreground, madarPaper);
      expect(face.brand.isDark, isTrue);
      expect(face.brand.accent, madarTealLight);
    });

    testWidgets('SET-BRD-020 the footnote under the preview', (tester) async {
      final h = await pumpBrand(tester);
      expect(inBrand(find.text(h.t('settings.brandDerived'))), findsOneWidget);
    });

    testWidgets('SET-BRD-018 Arabic: the card reads right to left', (
      tester,
    ) async {
      final h = await pumpBrand(tester, locale: 'ar');
      expect(_inCard(find.text(h.t('loyalty.member'))), findsOneWidget);
      final name = tester.getTopRight(_inCard(find.text('Sabah Coffee')));
      final card = tester.getTopRight(_card());
      expect(card.dx - name.dx, lessThan(40), reason: 'starts on the right');
    });
  });
}
