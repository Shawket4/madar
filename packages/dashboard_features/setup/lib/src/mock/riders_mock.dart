/// The mock backend for Riders (`/settings/riders`), as MadarRust
/// `src/riders/manage.rs`: every route asks `delivery.riders.manage`; a
/// number already on the list is 409 `RIDER_EXISTS`, a rider without a
/// branch 400 `RIDER_NEEDS_A_BRANCH`, a pay over the ceiling 400
/// `RIDER_PAY_OUT_OF_RANGE`.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show PayKind, RiderCreate, RiderRulesInput, RiderUpdate;
import 'package:dashboard_api/mock.dart';

abstract final class RidersRoutes {
  static const String riders = '/riders';
  static const String rider = '/riders/{id}';
  static const String rules = '/riders/rules';
  static const String report = '/riders/report';
}

abstract final class RidersSeed {
  static const String table = 'riders';
  static const String rulesTable = 'rider_rules';

  static String id(String key) => mockUuid('rider:$key');

  /// `(key, name, phone, branches, active, online, rules)`.
  static final List<
    (String, String, String, List<String>, bool, bool, MockRow)
  >
  riders = [
    (
      'karim',
      'Karim Saad',
      '201001112233',
      [SeedIds.heliopolis, SeedIds.newCairo],
      true,
      true,
      {},
    ),
    (
      'omar',
      'عمر فتحي',
      '201119998877',
      [SeedIds.maadi],
      true,
      false,
      {
        'pay': {'kind': 'percent', 'value': 10000},
      },
    ),
    (
      'hany',
      'Hany Adel',
      '201224445566',
      [SeedIds.heliopolis],
      false,
      false,
      {'show_history': false},
    ),
  ];
}

void registerRidersMocks(MockServer server, MockDb db) {
  db
    ..lazyTable(
      RidersSeed.table,
      () => [
        for (final (key, name, phone, branches, active, online, rules)
            in RidersSeed.riders)
          {
            'id': RidersSeed.id(key),
            'name': name,
            'phone': phone,
            'branch_ids': branches,
            'is_active': active,
            'online': online,
            'rules': rules,
          },
      ],
    )
    ..lazyTable(
      RidersSeed.rulesTable,
      () => [
        {
          'id': 'org',
          'rules': {
            'pay': {'kind': 'percent', 'value': 7000},
            'show_history': true,
          },
        },
        {
          'id': SeedIds.maadi,
          'rules': {
            'pay': {'kind': 'fixed', 'value': 2500},
          },
        },
      ],
    );
  MockTable riders() => db[RidersSeed.table];
  MockTable rules() => db[RidersSeed.rulesTable];
  void may(MockRequest req) => req.requireCap('delivery.riders.manage');
  Never coded(MockRequest req, int status, String code, String error) =>
      req.fail(MockResponse.error(status, error, code: code));
  void needsBranch(MockRequest req, List<String> ids) {
    if (ids.isEmpty) {
      coded(req, 400, 'RIDER_NEEDS_A_BRANCH', 'Pick at least one branch.');
    }
  }

  MockRow view() => {
    'org': rules().find('org')?['rules'] ?? <String, Object?>{},
    'branches': [
      for (final r in rules().where((r) => r['id'] != 'org'))
        {'branch_id': r['id'], 'rules': r['rules']},
    ],
  };

  server
    ..on('GET', RidersRoutes.riders, (req) {
      may(req);
      return MockResponse.ok(riders().where((_) => true));
    })
    ..on('POST', RidersRoutes.riders, (req) {
      may(req);
      final b = req.bodyAs(RiderCreate.fromJson);
      needsBranch(req, b.branchIds);
      if (riders().firstWhere((r) => r['phone'] == b.phone) != null) {
        coded(req, 409, 'RIDER_EXISTS', 'Already on your list.');
      }
      return MockResponse.created(
        riders().insert({
          'name': b.name,
          'phone': b.phone,
          'branch_ids': b.branchIds,
          'is_active': true,
          'online': false,
          'rules': <String, Object?>{},
        }),
      );
    })
    ..on('PUT', RidersRoutes.rider, (req) {
      may(req);
      final b = req.bodyAs(RiderUpdate.fromJson);
      needsBranch(req, b.branchIds);
      if (riders().find(req.param('id')) == null) {
        req.notFound('Rider not found');
      }
      return MockResponse.ok(
        riders().update(req.param('id'), {
          'name': b.name,
          'branch_ids': b.branchIds,
          'is_active': b.isActive,
        }),
      );
    })
    ..on('GET', RidersRoutes.rules, (req) {
      may(req);
      return MockResponse.ok(view());
    })
    ..on('PUT', RidersRoutes.rules, (req) {
      may(req);
      final b = req.bodyAs(RiderRulesInput.fromJson);
      final pay = b.rules.pay;
      if (pay != null &&
          (pay.value < 0 ||
              pay.value > (pay.kind == PayKind.percent ? 10000 : 1000000))) {
        coded(req, 400, 'RIDER_PAY_OUT_OF_RANGE', 'Out of range.');
      }
      final row = {'rules': b.rules.toJson()};
      if (b.riderId case final rider?) {
        riders().update(rider, row);
      } else {
        final id = b.branchId ?? 'org';
        if (rules().find(id) == null) {
          rules().put({'id': id, ...row});
        } else {
          rules().update(id, row);
        }
      }
      return MockResponse.ok(view());
    })
    ..on('GET', RidersRoutes.report, (req) {
      may(req);
      final branch = req.q('branch_id');
      return MockResponse.ok([
        for (final (key, delivered, earned, cash) in [
          ('karim', 42, 88200, 64500),
          ('omar', 18, 54000, 0),
        ])
          if (riders().find(RidersSeed.id(key)) case final MockRow r
              when branch == null ||
                  (r['branch_ids']! as List).contains(branch))
            {
              'rider_id': r['id'],
              'name': r['name'],
              'delivered': delivered,
              'returned': key == 'karim' ? 2 : 0,
              'declined': 1,
              'fees': earned,
              'earned': earned,
              'cash_held': cash,
            },
      ]);
    });
}
