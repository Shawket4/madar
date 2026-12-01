/// The mock backend for "Tap to identify" (NFC stands) on Settings › Loyalty,
/// after `MadarRust src/loyalty/taps/staff.rs`.
///
/// Owned here: GET/PUT /loyalty/taps/settings, POST /loyalty/taps/stands,
/// PATCH/DELETE /loyalty/taps/stands/{id}, POST …/{id}/new-url and
/// GET …/{id}/qr. The till picker's `GET /devices` is the payment methods
/// unit's (or the admin area's, when it is loaded).
///
/// Like the server: every write answers with the branch's whole settings,
/// switching on for the first time makes the first stand ("Counter", every
/// till), switching off keeps the stands, a stand's till must be a live POS
/// install of its branch, and a branch has at most twenty stands. The gate is
/// `loyalty.tap.manage`, asked before anything is looked up, then the branch.
/// Not mocked: the plan check on switching on (the mock org has Rewards) and
/// the till's accept / ignore (the dashboard never calls them).
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';

import 'loyalty_mock.dart' show mockLoyaltyBase;
import 'payment_methods_mock.dart' show PmSeed;
import 'support.dart';

/// The routes this unit answers (and the one it reads from another).
abstract final class TapRoutes {
  static const String settings = '/loyalty/taps/settings';
  static const String stands = '/loyalty/taps/stands';
  static const String stand = '/loyalty/taps/stands/{id}';
  static const String renew = '/loyalty/taps/stands/{id}/new-url';
  static const String qr = '/loyalty/taps/stands/{id}/qr';
  static const String devices = '/devices';
}

abstract final class TapTables {
  /// `{id, branch_id, name, device_id, code, created_at}`, live stands only.
  static const String stands = 'loyalty_tap_stands';

  /// `{id: <branch id>, enabled}`: the branch's switch.
  static const String switches = 'loyalty_tap_branches';
}

/// `MAX_STANDS_PER_BRANCH`.
const int mockMaxTapStands = 20;

/// The capability every route here asks for.
const String _cap = 'loyalty.tap.manage';

/// The address a stand's tag holds (`taps::tag_url`).
String tapStandUrl(MockRow stand) =>
    '$mockLoyaltyBase/api/public/loyalty/tap/${stand['code']}';

/// [branchId]'s stands, oldest first (`ORDER BY created_at, id`; the table
/// keeps insertion order, which is creation order here).
List<MockRow> tapStandRows(MockDb db, String branchId) =>
    db[TapTables.stands].where((r) => r['branch_id'] == branchId);

/// A tag's code: twelve characters, stable for [seed].
String _code(String seed) => mockUuid(
  'tap-code:$seed',
).replaceAll('-', '').substring(0, 12).toUpperCase();

MockRow _insertStand(
  MockDb db,
  String branchId,
  String name,
  String? deviceId,
) {
  final table = db[TapTables.stands];
  final id = db.newId(TapTables.stands);
  return table.insert({
    'id': id,
    'branch_id': branchId,
    'name': name,
    'device_id': deviceId,
    'code': _code('$id:0'),
    'renewals': 0,
    'created_at': db.nowIso,
  }, timestamps: false);
}

/// Puts [branchId]'s switch at [enabled] with [stands] (names; each rings
/// every till), for a test or a screenshot that starts with taps set up.
void seedTaps(
  MockDb db,
  String branchId, {
  required bool enabled,
  List<String> stands = const [],
}) {
  db[TapTables.switches].put({'id': branchId, 'enabled': enabled});
  for (final name in stands) {
    _insertStand(db, branchId, name, null);
  }
}

void registerLoyaltyTapMocks(MockServer server, MockDb db) {
  final h = _Handlers(db);
  server
    ..on('GET', TapRoutes.settings, h.getSettings)
    ..on('PUT', TapRoutes.settings, h.putSettings)
    ..on('POST', TapRoutes.stands, h.createStand)
    ..on('PATCH', TapRoutes.stand, h.updateStand)
    ..on('DELETE', TapRoutes.stand, h.deleteStand)
    ..on('POST', TapRoutes.renew, h.renewStand)
    ..on('GET', TapRoutes.qr, h.standQr);
}

class _Handlers {
  _Handlers(this.db);

  final MockDb db;

  /// `may_manage`: the capability, then the branch, then the branch's scope.
  MockRow _branch(MockRequest req, String? branchId) {
    req.requireCap(_cap);
    if (branchId == null || branchId.isEmpty) {
      req.badRequest('Query deserialize error: missing field `branch_id`');
    }
    final b = db['branches'].find(branchId) ?? req.notFound('Branch not found');
    req.requireBranch(branchId);
    return b;
  }

  /// `stand_branch`: the capability, then the stand, then its branch.
  MockRow _stand(MockRequest req) {
    req.requireCap(_cap);
    final stand =
        db[TapTables.stands].find(req.param('id')) ??
        req.notFound('Stand not found');
    req.requireBranch(stand['branch_id']! as String);
    return stand;
  }

  bool _enabled(String branchId) =>
      db[TapTables.switches].find(branchId)?['enabled'] == true;

  TapSettings _settings(String branchId) => TapSettings(
    branchId: branchId,
    enabled: _enabled(branchId),
    stands: [
      for (final s in tapStandRows(db, branchId))
        TapStand(
          id: s['id']! as String,
          branchId: branchId,
          name: s['name']! as String,
          deviceId: s['device_id'] as String?,
          url: tapStandUrl(s),
          createdAt: DateTime.parse(s['created_at']! as String),
        ),
    ],
  );

  /// `clean_name`: 1 to 60 characters, trimmed.
  String _name(MockRequest req, Object? raw) {
    final name = raw is String ? raw.trim() : '';
    if (name.isEmpty || name.runes.length > 60) {
      req.badRequest("A stand's name is 1 to 60 characters");
    }
    return name;
  }

  /// `check_till`: a live POS install of that branch, or every till.
  void _checkTill(MockRequest req, String branchId, String? deviceId) {
    if (deviceId == null) return;
    final devices = db.hasTable(PmSeed.devicesTable)
        ? db[PmSeed.devicesTable].rows
        : db[PmSeed.ownDevicesTable].rows;
    final ok = devices.any(
      (d) =>
          d['id'] == deviceId &&
          d['branch_id'] == branchId &&
          d['kind'] == 'pos' &&
          d['retired_at'] == null,
    );
    if (!ok) {
      req.badRequest(
        'That till is not a till of this branch',
        code: 'LOYALTY_TAP_TILL_INVALID',
      );
    }
  }

  MockResponse getSettings(MockRequest req) {
    final id = req.q('branch_id');
    _branch(req, id);
    return MockResponse.ok(_settings(id!));
  }

  MockResponse putSettings(MockRequest req) {
    final body = req.bodyAs(TapSettingsInput.fromJson);
    _branch(req, body.branchId);
    if (body.enabled && tapStandRows(db, body.branchId).isEmpty) {
      _insertStand(db, body.branchId, 'Counter', null);
    }
    db[TapTables.switches].put({'id': body.branchId, 'enabled': body.enabled});
    return MockResponse.ok(_settings(body.branchId));
  }

  MockResponse createStand(MockRequest req) {
    final body = req.bodyAs(TapStandInput.fromJson);
    _branch(req, body.branchId);
    final name = _name(req, body.name);
    if (tapStandRows(db, body.branchId).length >= mockMaxTapStands) {
      req.conflict('A branch has at most $mockMaxTapStands stands');
    }
    _checkTill(req, body.branchId, body.deviceId);
    _insertStand(db, body.branchId, name, body.deviceId);
    return MockResponse.ok(_settings(body.branchId));
  }

  MockResponse updateStand(MockRequest req) {
    final stand = _stand(req);
    final branchId = stand['branch_id']! as String;
    final json = req.json;
    // Present, even as null, changes the till; left out changes nothing.
    final changesTill = json.containsKey('device_id');
    final name = json['name'] == null ? null : _name(req, json['name']);
    final deviceId = json['device_id'] as String?;
    if (changesTill) _checkTill(req, branchId, deviceId);
    if (name != null) stand['name'] = name;
    if (changesTill) stand['device_id'] = deviceId;
    return MockResponse.ok(_settings(branchId));
  }

  MockResponse deleteStand(MockRequest req) {
    final stand = _stand(req);
    db[TapTables.stands].delete(stand['id']! as String);
    return MockResponse.ok(_settings(stand['branch_id']! as String));
  }

  MockResponse renewStand(MockRequest req) {
    final stand = _stand(req);
    final n = (stand['renewals']! as int) + 1;
    stand
      ..['renewals'] = n
      ..['code'] = _code('${stand['id']}:$n');
    return MockResponse.ok(_settings(stand['branch_id']! as String));
  }

  MockResponse standQr(MockRequest req) {
    final stand = _stand(req);
    final branch = db['branches'].find(stand['branch_id']! as String);
    final url = tapStandUrl(stand);
    // The code holds the address itself (`fixed_url_qr`): no short link.
    final qr = mockQrFor(
      req,
      db,
      orgId: branch?['org_id'] as String?,
      kind: 'loyalty_tap',
      longUrl: url,
      key: 'loyalty_tap:${stand['code']}',
    );
    return MockResponse.ok(
      QrResponse(
        kind: qr.kind,
        longUrl: url,
        shortUrl: url,
        shortCode: '',
        qrDataUrl: qr.qrDataUrl,
        centreLogo: qr.centreLogo,
      ),
    );
  }
}
