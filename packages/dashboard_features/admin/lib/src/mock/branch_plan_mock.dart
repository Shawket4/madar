/// `GET /branch-plan?branch_id=` (MadarRust `src/branch_plan`), as far as the
/// Kitchen tab reads it: the devices registered at the branch and the items
/// still cooking per section ([cook]). Nothing saves a plan any more.
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';

abstract final class BranchPlanMock {
  static const String route = '/branch-plan';
  static const String cookingTable = 'kitchen_ticket_items';

  /// [count] items cooking in [sectionId] of [branchId].
  static void cook(MockDb db, String branchId, String sectionId, int count) {
    for (var i = 0; i < count; i++) {
      db[cookingTable].insert({
        'id': db.newId(cookingTable),
        'branch_id': branchId,
        'station_id': sectionId,
      }, timestamps: false);
    }
  }
}

void registerBranchPlanMocks(MockServer server, MockDb db) {
  if (!db.hasTable(BranchPlanMock.cookingTable)) {
    db.lazyTable(BranchPlanMock.cookingTable, () => const []);
  }
  server.on('GET', BranchPlanMock.route, (req) {
    req.requireCap('kitchen.stations.read');
    final branchId = req.q('branch_id') ?? '';
    final cooking = <Object?, int>{};
    for (final r in db[BranchPlanMock.cookingTable].rows) {
      if (r['branch_id'] != branchId) continue;
      cooking[r['station_id']] = (cooking[r['station_id']] ?? 0) + 1;
    }
    return MockResponse.ok({
      'branch_id': branchId,
      'version': 0,
      'saved': false,
      'plan': {
        'devices': const <Object?>[],
        'printers': const <Object?>[],
        'sections': const <Object?>[],
      },
      'routing_mode': 'till',
      'kitchen_chit_print_effective': 'auto_after_receipt',
      'org_kitchen_chit_print': 'auto_after_receipt',
      'till_close_report_effective': 'show',
      'org_till_close_report': 'show',
      'devices': [
        for (final d in db[AdminTables.devices].rows)
          if (d['branch_id'] == branchId && d['retired_at'] == null)
            {
              for (final k in const [
                'id',
                'code',
                'label',
                'kind',
                'platform',
                'app_version',
                'last_seen_at',
              ])
                k: d[k],
            },
      ],
      'categories': const <Object?>[],
      'item_overrides': const <Object?>[],
      'open_items': [
        for (final e in cooking.entries)
          {'section_id': e.key, 'count': e.value},
      ],
    });
  });
}
