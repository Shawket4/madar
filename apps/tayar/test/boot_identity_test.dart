// What the phones and the stores know of the app. It lives in native project
// files that no widget test draws, so this one reads them.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tayar/platform/phone.dart';
import 'package:tayar/platform/vault.dart';

String _read(String path) => File(path).readAsStringSync();

/// Of an iPhone's .strings file.
Map<String, String> _strings(String lang) => {
  for (final m in RegExp(
    r'^"([^"]+)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;',
    multiLine: true,
  ).allMatches(_read('ios/Runner/$lang.lproj/InfoPlist.strings')))
    m.group(1)!: m.group(2)!,
};

const _ownManifest = 'src/main/AndroidManifest.xml';

/// The plugins in the app, as `pub get` found them.
Iterable<({String name, String path})> _plugins(String platform) => [
  for (final p
      in (((jsonDecode(_read('.flutter-plugins-dependencies'))
                      as Map<String, dynamic>)['plugins']
                  as Map<String, dynamic>)[platform]
              as List)
          .cast<Map<String, dynamic>>())
    (name: p['name'] as String, path: p['path'] as String),
];

void main() {
  test('a new install does not find the key of the one before it', () async {
    // An iPhone empties the preferences with the app, and not the Keychain.
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'tayar.phone_token': 'theirs'});
    final prefs = await SharedPreferences.getInstance();
    final first = await thisInstall(prefs);
    expect(first.key, isNull);
    expect(await Vault.read(), isNull, reason: 'nor at the next start');
    expect(first.id, matches(RegExp(r'^[0-9a-f]{32}$')));

    await Vault.keep('ours');
    final next = await thisInstall(prefs);
    expect((next.id, next.key), (first.id, 'ours'));
  });

  test('the screen stays lit until nobody needs it any more', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const phone = MethodChannel('tayar/phone');
    final lit = <Object?>[];
    final answers =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(phone, (call) async {
            lit.add(call.arguments);
            return null;
          });
    addTearDown(() => answers.setMockMethodCallHandler(phone, null));
    await Phone.awake(on: true);
    // The map starts anew, and the end of its last ride comes in after that.
    await Phone.awake(on: true);
    await Phone.awake(on: false);
    expect(lit.last, isTrue);
    await Phone.awake(on: false);
    expect(lit.last, isFalse);
  });

  group('Android', () {
    const main = 'android/app/src/main';
    final manifest = _read('$main/AndroidManifest.xml');

    test('its name in both languages', () {
      expect(manifest, contains('android:label="@string/app_name"'));
      expect(_read('$main/res/values/strings.xml'), contains('>Tayar<'));
      expect(_read('$main/res/values-ar/strings.xml'), contains('>طيار<'));
    });

    test('the place is read while the map is open, and by nothing else', () {
      // What Gradle merges: ours, and what each plugin brings along. The
      // libraries under them are looked at in the APK (tayar-release.yml).
      final brought = {
        for (final p in _plugins('android'))
          p.name: File('${p.path}/android/$_ownManifest'),
      }..removeWhere((_, file) => !file.existsSync());
      expect(brought.keys, contains('geolocator_android'));
      for (final MapEntry(:key, :value) in brought.entries) {
        final theirs = value.readAsStringSync();
        expect(theirs, isNot(contains('BACKGROUND_LOCATION')), reason: key);
        expect(theirs, isNot(contains('FOREGROUND_SERVICE')), reason: key);
        // One service that could run on with the place: it is told not to.
        expect(
          theirs.contains('foregroundServiceType'),
          key == 'geolocator_android',
          reason: key,
        );
      }
      expect(manifest, contains('ACCESS_FINE_LOCATION'));
      expect(manifest, isNot(contains('BACKGROUND_LOCATION')));
      expect(manifest, isNot(contains('FOREGROUND_SERVICE')));
      expect(
        manifest,
        matches(
          RegExp(
            r'<service\s+'
            r'android:name="com\.baseflow\.geolocator\.GeolocatorLocationService"\s+'
            'tools:remove="android:foregroundServiceType"/>',
          ),
        ),
        reason: 'it stays, for without it there is no position at all',
      );
    });

    test('customers go to no backup and to no other phone', () {
      expect(manifest, contains('android:allowBackup="false"'));
      final rules = _read('$main/res/xml/data_extraction_rules.xml');
      for (final way in ['cloud-backup', 'device-transfer']) {
        final part = rules.split('<$way>').last.split('</$way>').first;
        for (final kept in ['file', 'database', 'sharedpref']) {
          expect(part, contains('<exclude domain="$kept"/>'), reason: way);
        }
      }
    });

    test('the server’s channel is made here, with a sound that ships', () {
      final app = _read('$main/kotlin/com/madar/tayar/MainActivity.kt');
      // MadarRust push/rider.rs, ANDROID_CHANNEL.
      expect(app, contains('"rider_orders"'));
      expect(manifest, contains('android:value="rider_orders"'));
      expect(app, contains('/raw/order'));
      expect(File('$main/res/raw/order.ogg').existsSync(), isTrue);
      expect(_read('$main/res/raw/keep.xml'), contains('@raw/order'));
    });

    test('an icon in layers, one of them for a themed home screen', () {
      final icon = _read('$main/res/mipmap-anydpi-v26/ic_launcher.xml');
      expect(icon, contains('<foreground'));
      expect(icon, contains('<monochrome'));
    });
  });

  test('the test APK of a pull request says that it talks to production', () {
    final jobs = _read('../../.github/workflows/tayar-release.yml');
    final built = jobs.split('- name: Build the test APK').last;
    final test = built.split('- name: Build the emulator APK').first;
    expect(test, isNot(contains('MADAR_API=')));
    expect(test, contains('name: tayar-test-apk-PRODUCTION\n'));
    expect(test, contains(r'path: ${{ runner.temp }}/Tayar-test-PRODUCTION-'));
  });

  group('iPhone', () {
    final plist = _read('ios/Runner/Info.plist');
    final project = _read('ios/Runner.xcodeproj/project.pbxproj');

    test('the same id as on Android, and only iPhones', () {
      final ids = RegExp(
        'PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);',
      ).allMatches(project).map((m) => m.group(1)).toSet();
      expect(ids, {'com.madar.tayar', 'com.madar.tayar.RunnerTests'});
      expect(
        _read('android/app/build.gradle.kts'),
        contains('applicationId = "com.madar.tayar"'),
      );
      expect(project, isNot(contains('TARGETED_DEVICE_FAMILY = "1,2"')));
    });

    test('it asks in both languages, for the camera and the map alone', () {
      final (en, ar) = (_strings('en'), _strings('ar'));
      expect(en['CFBundleDisplayName'], 'Tayar');
      expect(ar['CFBundleDisplayName'], 'طيار');
      expect(en.keys.toSet(), ar.keys.toSet());
      final asks = RegExp(
        '<key>(NS[A-Za-z]+UsageDescription)</key>',
      ).allMatches(plist).map((m) => m.group(1)).toSet();
      expect(asks, {
        'NSCameraUsageDescription',
        'NSLocationWhenInUseUsageDescription',
      });
      expect(en.keys, containsAll(asks));
      final modes = plist
          .split('<key>UIBackgroundModes</key>')
          .last
          .split('</array>')
          .first;
      expect(modes, isNot(contains('<string>location</string>')));
    });

    test('geolocator comes without the API for "always"', () {
      const off = 'BYPASS_PERMISSION_LOCATION_ALWAYS=1';
      // The plugin still knows that switch.
      final apple = _plugins(
        'ios',
      ).singleWhere((p) => p.name == 'geolocator_apple');
      final asks = Directory('${apple.path}/darwin')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.m'))
          .map((f) => f.readAsStringSync())
          .where((code) => code.contains('requestAlwaysAuthorization'))
          .single;
      expect(asks, contains('#if !BYPASS_PERMISSION_LOCATION_ALWAYS'));
      // As a pod, and as the Swift package it is now: built by Flutter, and by
      // Xcode for the store.
      expect(_read('ios/Podfile'), contains(off));
      final release = _read('../../.github/workflows/tayar-release.yml');
      expect(
        release,
        contains(
          'FLUTTER_XCODE_GCC_PREPROCESSOR_DEFINITIONS: "\$(inherited) $off"',
        ),
      );
      expect(
        release,
        contains(
          'GCC_PREPROCESSOR_DEFINITIONS='
          r'"$FLUTTER_XCODE_GCC_PREPROCESSOR_DEFINITIONS"',
        ),
      );
    });

    test('what the stores ask: encryption and the privacy file', () {
      expect(
        plist,
        matches(RegExp(r'<key>ITSAppUsesNonExemptEncryption</key>\s*<false/>')),
      );
      final privacy = _read('ios/Runner/PrivacyInfo.xcprivacy');
      expect(
        privacy,
        matches(RegExp(r'<key>NSPrivacyTracking</key>\s*<false/>')),
      );
      expect(project, contains('PrivacyInfo.xcprivacy in Resources */,'));
      expect(
        _read('ios/Runner/AppDelegate.swift'),
        contains('isExcludedFromBackup = true'),
      );
    });
  });
}
