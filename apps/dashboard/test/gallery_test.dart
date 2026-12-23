// The owner's gallery: the assembled app on sample data, as pictures. Runs
// only with `FDASH_GALLERY=1` and `FDASH_SHOTS=dir` set: 1440x900 in English,
// 412x860 in Arabic, and dark.
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show ScopePrefKeys;
import 'package:dashboard_core/testing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'route_prefetch_test.dart' show samples;
import 'shell/support.dart';

final _desktop = {
  'd-home': '/',
  'd-orders': '/orders',
  'd-tills': '/tills',
  'd-items': '/menu/items',
  'd-item': samples['/menu/items/:itemId']!,
  'd-choices': '/menu/groups',
  'd-stock': '/inventory/today',
  'd-schedule': '/staff/schedule',
  'd-sales': '/reports/sales',
  'd-people': '/people',
  'd-branch': samples['/branches/:branchId']!,
  'd-settings': '/settings/payment-methods',
};
const _phone = {
  'p-home': '/',
  'p-items': '/menu/items',
  'p-stock': '/inventory/today',
  'p-sales': '/reports/sales',
};
const _dark = {'k-home': '/', 'k-items': '/menu/items'};

/// Pages that work at one branch.
const _oneBranch = {'d-stock', 'd-schedule', 'p-stock', 'd-tills'};

void main() {
  final off = Platform.environment['FDASH_GALLERY'] == null;
  for (final (pages, size, lang, dark) in [
    (_desktop, const Size(1440, 900), 'en', false),
    (_phone, const Size(412, 860), 'ar', false),
    (_dark, const Size(1440, 900), 'en', true),
  ]) {
    for (final MapEntry(key: name, value: path) in pages.entries) {
      testWidgets('gallery $name', skip: off, (tester) async {
        final phone = size.width < 600;
        debugDefaultTargetPlatformOverride = phone
            ? TargetPlatform.android
            : TargetPlatform.linux;
        try {
          final h = await pumpShell(
            tester,
            path: path,
            size: phone ? DashSize.phone : DashSize.desktop,
            locale: lang,
            dark: dark,
            prefs: {
              if (_oneBranch.contains(name))
                ScopePrefKeys.branch: jsonEncode({
                  'org': SeedIds.sabahOrg,
                  'branch': SeedIds.zamalek,
                }),
            },
          );
          tester.view.physicalSize = size * DashSize.pixelRatio;
          await h.settle(rounds: 20);
          await h.shot('gallery/$name');
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }
}
