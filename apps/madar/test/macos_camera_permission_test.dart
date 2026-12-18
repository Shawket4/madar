// macOS ends a sandboxed app the moment it touches the camera without BOTH a
// usage sentence and the camera entitlement. The till's Mac build had neither,
// so opening the card scanner closed the app (owner report, 2026-12-02).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String read(String name) => File('macos/Runner/$name').readAsStringSync();

  test('the Mac build says why it wants the camera', () {
    final plist = read('Info.plist');
    expect(plist, contains('<key>NSCameraUsageDescription</key>'));
    final after = plist.split('<key>NSCameraUsageDescription</key>').last;
    final sentence =
        RegExp('<string>([^<]+)</string>').firstMatch(after)?.group(1) ?? '';
    expect(sentence.trim().length, greaterThan(20));
  });

  test('both Mac builds may use the camera inside the sandbox', () {
    for (final f in ['Release.entitlements', 'DebugProfile.entitlements']) {
      final e = read(f);
      expect(
        e,
        matches(
          RegExp(r'<key>com\.apple\.security\.device\.camera</key>\s*<true/>'),
        ),
        reason: f,
      );
    }
  });
}
