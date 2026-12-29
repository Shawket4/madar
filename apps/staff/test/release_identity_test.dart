// The store identity (PS-6, SA-7, APP-2, APP-4): the name under the icon is
// "Dawam by Madar" / "دوام بواسطة مدار" on both platforms, in the phone's
// language; the permission prompts name Dawam in both languages; the icons
// are not Flutter's template. These live in native project files no widget
// test renders, so this test reads them.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:staff_core/testing.dart';

String _read(String path) => File(path).readAsStringSync();

/// `"key" = "value";` pairs of an iOS `.strings` file.
Map<String, String> _strings(String path) => {
  for (final m in RegExp(
    r'^"([^"]+)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;',
    multiLine: true,
  ).allMatches(_read(path)))
    m.group(1)!: m.group(2)!,
};

/// A plist `<key>` followed by its `<string>`.
String? _plist(String xml, String key) => RegExp(
  '<key>$key</key>\\s*<string>([^<]*)</string>',
).firstMatch(xml)?.group(1);

void main() {
  final en = coreWord('staff.dawam_by_madar');
  final ar = coreWord('staff.dawam_by_madar', arabic: true);

  test('the core names the product', () {
    expect(en, 'Dawam by Madar');
    expect(ar, 'دوام بواسطة مدار');
  });

  // CL-4, AT-5: the notice a new phone accepts says what tracking does —
  // about every 15 minutes on shift and when they leave the branch, never
  // after clock-out — as the iOS prompts do.
  test('the in-app location notice says when the location is checked', () {
    for (final (arabic, every, leave, never) in [
      (
        false,
        'about every 15 minutes',
        'leave your branch',
        'never after you clock out',
      ),
      (
        true,
        'كل 15 دقيقة تقريباً',
        'تخرج من فرعك',
        'عمره ما بيتشاف بعد ما تسجل انصراف',
      ),
    ]) {
      final line = coreWord('staff.privacy_pings', arabic: arabic);
      expect(line, contains(every), reason: line);
      expect(line, contains(leave), reason: line);
      expect(line.toLowerCase(), contains(never), reason: line);
    }
  });

  // Google Play rejected 1.2.x for "missing prominent disclosure" (2026-12-28):
  // the notice shown before the "Always" prompt must say this in so many words.
  test('the notice says location is used with the app closed', () {
    final en = coreWord('staff.privacy_background');
    expect(en, contains('collects location data to enable'));
    expect(en, contains('even when the app is closed or not in use'));
    final ar = coreWord('staff.privacy_background', arabic: true);
    expect(ar, contains('موقعك'));
    expect(ar, contains('التطبيق مقفول أو مش مستخدم'));
  });

  group('Android', () {
    const res = 'android/app/src/main/res';

    // Dawam 1.2.4 never got "Allow all the time" on Android 11 and later: the
    // background permission was asked together with the foreground ones, and
    // Android refuses that without a word, so every shift read "tracking off".
    test('background location is asked alone, by the host', () {
      final host = _read(
        'android/app/src/main/kotlin/com/madar/dawam/MainActivity.kt',
      );
      expect(host, contains('"requestAlways" -> requestAlways(result)'));
      final asked = RegExp(
        r'requestPermissions\(arrayOf\(([^)]*)\)',
      ).allMatches(host).map((m) => m.group(1));
      expect(asked, ['Manifest.permission.ACCESS_BACKGROUND_LOCATION']);
      // Both phones go through the one ask: no Android branch around it.
      final boot = _read('lib/boot.dart');
      final always = boot.substring(
        boot.indexOf('Future<bool> alwaysLocation'),
      );
      expect(
        always.substring(0, always.indexOf('Stream<DawamFix> track()')),
        allOf(contains('host.requestAlways()'), isNot(contains('isIOS'))),
      );
    });

    test('the launcher label is the localised app_name', () {
      expect(
        _read('android/app/src/main/AndroidManifest.xml'),
        contains('android:label="@string/app_name"'),
      );
      expect(_read('$res/values/strings.xml'), contains('>$en<'));
      expect(_read('$res/values-ar/strings.xml'), contains('>$ar<'));
    });

    test('an adaptive icon with a themed layer, not the template', () {
      final xml = _read('$res/mipmap-anydpi-v26/ic_launcher.xml');
      // Brand v2 draws the layers as vector drawables (PNG fallbacks per
      // density stay below); either kind is an adaptive icon.
      expect(
        xml,
        anyOf(
          contains('@drawable/ic_launcher_foreground'),
          contains('@mipmap/ic_launcher_foreground'),
        ),
      );
      expect(xml, contains('<monochrome'));
      for (final dpi in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        for (final f in [
          'ic_launcher',
          'ic_launcher_foreground',
          'ic_launcher_monochrome',
        ]) {
          expect(File('$res/mipmap-$dpi/$f.png').existsSync(), isTrue);
        }
      }
      // Flutter's template icon, byte for byte (the audit's finding):
      // 442 bytes, FNV-1a 0xcc80822407dd8469.
      final bytes = File('$res/mipmap-mdpi/ic_launcher.png').readAsBytesSync();
      var h = 0xcbf29ce484222325;
      for (final b in bytes) {
        h = (h ^ b) * 0x100000001b3;
      }
      expect(h, isNot(0xcc80822407dd8469));
    });
  });

  group('iOS', () {
    final plist = _read('ios/Runner/Info.plist');

    test('the display name and the languages the app speaks', () {
      expect(_plist(plist, 'CFBundleDisplayName'), en);
      expect(plist, contains('<key>CFBundleLocalizations</key>'));
      expect(plist, contains('<string>ar</string>'));
    });

    test('each language names the app and asks for location as Dawam', () {
      for (final (lang, name, product) in [
        ('en', en, 'Dawam'),
        ('ar', ar, 'دوام'),
      ]) {
        final s = _strings('ios/Runner/$lang.lproj/InfoPlist.strings');
        expect(s['CFBundleDisplayName'], name, reason: lang);
        for (final k in [
          'NSLocationWhenInUseUsageDescription',
          'NSLocationAlwaysAndWhenInUseUsageDescription',
        ]) {
          expect(s[k], startsWith(product), reason: '$lang $k');
          // A key the .strings file translates must exist in Info.plist.
          expect(_plist(plist, k), isNotNull, reason: k);
        }
      }
      expect(
        _plist(plist, 'NSLocationWhenInUseUsageDescription'),
        isNot(contains('Madar uses')),
      );
    });

    // CL-4: the prompts say what the phone does — checks where they are
    // regularly on shift and when they leave the branch (even closed), never
    // after clock-out — and the background modes that do it stay declared.
    test('the location prompts say what tracking does, in both languages', () {
      for (final (lang, regularly, leave, never) in [
        (
          'en',
          'regularly',
          'leave your branch',
          'never checks after you clock out',
        ),
        ('ar', 'كل شوية', 'تخرج من فرعك', 'عمره ما بيشوفه بعد ما تسجّل انصراف'),
      ]) {
        final s = _strings('ios/Runner/$lang.lproj/InfoPlist.strings');
        final always = s['NSLocationAlwaysAndWhenInUseUsageDescription']!;
        final using = s['NSLocationWhenInUseUsageDescription']!;
        for (final t in [always, using]) {
          expect(t.toLowerCase(), contains(regularly), reason: '$lang: $t');
          expect(t.toLowerCase(), contains(never), reason: '$lang: $t');
        }
        expect(always, contains(leave), reason: '$lang: $always');
        expect(using, isNot(contains('only')), reason: 'not only at punches');
      }
      expect(
        _plist(plist, 'NSLocationAlwaysAndWhenInUseUsageDescription'),
        _strings(
          'ios/Runner/en.lproj/InfoPlist.strings',
        )['NSLocationAlwaysAndWhenInUseUsageDescription'],
        reason: 'the base string is the English one',
      );
      final modes = RegExp(
        r'<key>UIBackgroundModes</key>\s*<array>([\s\S]*?)</array>',
      ).firstMatch(plist)!.group(1)!;
      expect(modes, contains('<string>location</string>'));
      expect(modes, contains('<string>remote-notification</string>'));
    });

    // TestFlight holds every build on "Missing Compliance" without it; the
    // app uses only standard HTTPS/TLS (rustls, the platform), which is exempt.
    test('export compliance is declared', () {
      expect(
        plist,
        matches(RegExp(r'<key>ITSAppUsesNonExemptEncryption</key>\s*<false/>')),
      );
    });

    // App Store: the privacy manifest. No tracking; the required-reason
    // APIs the app's own code and the Rust core call (plugins ship their
    // own); the data the app collects, each linked to the person, never for
    // tracking, only to make the app work.
    test('the privacy manifest is declared and bundled', () {
      final m = _read('ios/Runner/PrivacyInfo.xcprivacy');
      expect(m, matches(RegExp(r'<key>NSPrivacyTracking</key>\s*<false/>')));
      expect(
        m,
        matches(RegExp(r'<key>NSPrivacyTrackingDomains</key>\s*<array/>')),
      );
      for (final (api, reason) in [
        ('UserDefaults', 'CA92.1'),
        ('FileTimestamp', 'C617.1'),
        ('SystemBootTime', '35F9.1'),
        ('DiskSpace', 'E174.1'),
      ]) {
        expect(
          m,
          matches(
            RegExp(
              '<string>NSPrivacyAccessedAPICategory$api</string>\\s*'
              '<key>NSPrivacyAccessedAPITypeReasons</key>\\s*<array>\\s*'
              '<string>${RegExp.escape(reason)}</string>',
            ),
          ),
          reason: api,
        );
      }
      final collected = RegExp(
        r'<string>NSPrivacyCollectedDataType(\w+)</string>\s*'
        r'<key>NSPrivacyCollectedDataTypeLinked</key>\s*<true/>\s*'
        r'<key>NSPrivacyCollectedDataTypeTracking</key>\s*<false/>\s*'
        r'<key>NSPrivacyCollectedDataTypePurposes</key>\s*<array>\s*'
        r'<string>NSPrivacyCollectedDataTypePurposeAppFunctionality</string>\s*'
        r'</array>',
      ).allMatches(m).map((x) => x.group(1)).toSet();
      // OtherUserContent: the notes typed into leave, excuse, swap and
      // advance requests (Magd's App Store answers list it too).
      expect(collected, {
        'PreciseLocation',
        'PhoneNumber',
        'Name',
        'DeviceID',
        'OtherUserContent',
      });

      final pbx = _read('ios/Runner.xcodeproj/project.pbxproj');
      expect(pbx, contains('PrivacyInfo.xcprivacy in Resources */,'));
      expect(pbx, contains('path = PrivacyInfo.xcprivacy;'));
    });

    test('the localised strings are bundled (project file)', () {
      final pbx = _read('ios/Runner.xcodeproj/project.pbxproj');
      expect(pbx, contains('InfoPlist.strings in Resources'));
      expect(pbx, contains('path = ar.lproj/InfoPlist.strings'));
      expect(pbx, contains('path = en.lproj/InfoPlist.strings'));
      // Firebase config is optional: copied by a script, never a resource.
      expect(pbx, isNot(contains('GoogleService-Info.plist in Resources')));
    });
  });
}
