/// The handlers the app shell needs at start (read from the web's
/// `auth.store.ts`, `lib/auth-guard.ts`, `data/scope/**`, `data/authz`,
/// `hooks/use-org-modules.ts`, `components/layout/**` and the `/_app` route):
/// sign-in, the current user, `/authz/me`, the org with its modules and
/// its readiness, the org list for platform admins, branches, the public
/// brand, timezones, the realtime stream, the Dawam set-up progress reads
/// (employees, work shifts, attendance settings) the sidebar asks for, and
/// the PDF of an export (`POST /exports/pdf`), which every Export menu offers.
///
/// Register these first; an area that needs richer behaviour for one of these
/// routes registers it again (the later registration wins).
library;

import 'dart:convert';

import '../../generated/models.dart';
import '../mock_clock.dart';
import '../mock_db.dart';
import '../mock_server.dart';
import '../personas.dart';
import '../seed.dart';
import 'readiness.dart';

/// The `/timezones` list.
const List<String> mockTimezones = [
  'Africa/Cairo',
  'Asia/Dubai',
  'Asia/Kuwait',
  'Asia/Qatar',
  'Asia/Riyadh',
  'Europe/Istanbul',
  'Europe/London',
  'UTC',
];

/// The realtime channel a branch's stream listens on: publish a frame with
/// `server.publish(realtimeChannel(branchId), jsonEncode({...}))`.
String realtimeChannel(String? branchId) => 'realtime:${branchId ?? 'org'}';

/// `PATCH /orgs/{id}`'s guard (`update_org`, B3): `org.settings.edit`, then
/// a body with nothing but the fields the owner may set (the brand's
/// `social_links` and `logo_url`, and `serve_pick`) needs the caller's own
/// org, and any other field is super-admin only
/// (`UpdateOrgRequest::brand_only`). A null counts as absent, except
/// `max_warehouses`, whose null means "unlimited".
void requireOrgPatch(MockRequest req, String orgId) {
  req.requireCap('org.settings.edit');
  final body = req.json;
  final brandOnly =
      !body.containsKey('max_warehouses') &&
      _superAdminOrgFields.every((f) => body[f] == null);
  if (brandOnly) {
    req.requireSameOrg(orgId);
  } else {
    req.requirePlatform();
  }
}

const List<String> _superAdminOrgFields = [
  'name',
  'slug',
  'currency_code',
  'tax_rate',
  'tax_inclusive',
  'service_charge_rate',
  'service_charge_taxable',
  'require_table_for_orders',
  'receipt_footer',
  'is_active',
  'modules',
  'timezone',
  'custom_branding',
];

/// The branch [row] as the backend reads it (`COALESCE(b.serve_pick,
/// o.serve_pick)`, owner 2026-12-09): its own "Who's serving?" rule
/// (`serve_pick`, null follows the business), the rule that applies
/// (`serve_pick_effective`) and the legacy `pick_teller_at_checkout` (true
/// when a till asks at all). Resolved on every read, so a change to the
/// org's rule shows on its branches at once.
///
/// The zone too (`COALESCE(b.timezone, o.timezone)`, sweep FDASH-U7):
/// `timezone` is the zone that applies and `timezone_own` the branch's own
/// (null: it follows the business), as every branch read answers.
Map<String, Object?> withServePick(MockDb db, Map<String, Object?> row) {
  final own = row['serve_pick'] as String?;
  final org = db['orgs'].find(row['org_id'] as String? ?? '');
  final effective = own ?? org?['serve_pick'] as String? ?? 'off';
  final zone = row['timezone'] as String?;
  // Release D, S13: the branch's own till-report rule (null follows the
  // business) and what its tills use; an org without one shows.
  final tillOwn = row['till_close_report'] as String?;
  return {
    ...row,
    'till_close_report': tillOwn,
    'till_close_report_effective':
        tillOwn ?? org?['till_close_report'] as String? ?? 'show',
    'serve_pick': own,
    'serve_pick_effective': effective,
    'pick_teller_at_checkout': effective != 'off',
    'timezone': zone ?? org?['timezone'] as String? ?? MockClock.timezone,
    'timezone_own': zone,
  };
}

/// Registers the shell's routes on [server] over [db] (a [MockDb.seeded]).
void registerCoreMocks(MockServer server, MockDb db) {
  // The shop's payment methods, whose words several areas say; the area that
  // edits them (setup) answers for them instead when it is there.
  server.on('GET', '/payment-methods', (req) {
    req.requireCap('payment_methods.read');
    final at = req.now.toUtc().toIso8601String();
    return MockResponse.ok([
      for (final name in const [
        'cash',
        'card',
        'digital_wallet',
        'talabat_online',
        'talabat_cash',
      ])
        {
          'id': 'pm-$name',
          'org_id': req.persona.orgId ?? '',
          'name': name,
          'icon': name == 'cash' ? 'banknote' : 'credit-card',
          'color': 'teal',
          'is_cash': name.endsWith('cash'),
          'is_active': true,
          'label_translations': null,
          'visible_in_integrations': true,
          'created_at': at,
          'updated_at': at,
        },
    ]);
  });
  // ── auth ──────────────────────────────────────────────────────────────
  server.on('POST', '/auth/login', (req) {
    final body = req.bodyAs(LoginRequest.fromJson);
    final persona = body.email == null ? null : Persona.byEmail(body.email!);
    if (persona == null || body.password != Persona.password) {
      return MockResponse.unauthorized('Invalid credentials');
    }
    server.persona = persona;
    final user = _user(db, persona);
    return MockResponse.ok(
      LoginResponse(
        token: persona.token,
        user: user,
        currencyCode: 'EGP',
        taxRate: MockSeed.taxRate,
        taxPolicy: _taxPolicy,
        requireTableForOrders: false,
      ),
    );
  });

  server.on(
    'GET',
    '/auth/me',
    (req) => MockResponse.ok(
      MeResponse(
        user: _user(db, req.persona),
        currencyCode: 'EGP',
        taxRate: MockSeed.taxRate,
        taxPolicy: _taxPolicy,
        requireTableForOrders: false,
      ),
    ),
  );

  server.on('GET', '/authz/me', (req) {
    final p = req.persona;
    final caps = p.capabilities.toList()..sort();
    return MockResponse.ok(
      MyAuthz(
        userId: p.userId,
        branchId: req.q('branch_id'),
        capabilities: caps,
        everywhere: p.branchIds == null ? caps : const [],
        askManager: const [],
        limits: const {},
        acts: p.isOwner ? ownerActs : const [],
        owner: p.isOwner,
        platform: p.isPlatform,
        roleKinds: p.roleKinds,
        epoch: 1,
        specVersion: 2,
      ),
    );
  });

  // ── orgs ──────────────────────────────────────────────────────────────
  server.on('GET', '/orgs', (req) {
    req.requireCap('org.settings.read');
    req.requirePlatform();
    return MockResponse.ok(db['orgs'].query(sort: 'name'));
  });

  server.on('GET', '/orgs/{id}', (req) {
    req.requireCap('org.settings.read');
    final id = req.param('id');
    req.requireSameOrg(id);
    return MockResponse.ok(db['orgs'].get(id, what: 'Organization not found'));
  });

  server.on('GET', '/orgs/{id}/modules', (req) {
    final id = req.param('id');
    req.requireSameOrg(id);
    final org = db['orgs'].get(id, what: 'Organization not found');
    return MockResponse.ok(
      OrgModules(
        orgId: id,
        modules: [
          for (final m in (org['modules'] as List? ?? const [])) m as String,
        ],
      ),
    );
  });

  server.on('GET', '/orgs/{id}/readiness', (req) {
    req.requireCap('org.settings.read');
    final id = req.param('id');
    req.requireSameOrg(id);
    return MockResponse.ok(mockReadiness(db, id));
  });

  server.on('GET', '/public/orgs/brand', (req) {
    final id = req.q('org_id');
    final slug = req.q('slug');
    final org = db['orgs'].firstWhere(
      (o) =>
          (id != null && o['id'] == id) || (slug != null && o['slug'] == slug),
    );
    if (org == null) return MockResponse.notFound('Organization not found');
    final o = Org.fromJson(org);
    return MockResponse.ok(
      PublicBrand(
        orgId: o.id,
        name: o.name,
        slug: o.slug,
        customBranding: o.customBranding,
        accentColor: o.brandAccent ?? '#0F766E',
        backgroundColor: o.brandBackground ?? '#FFFFFF',
        foregroundColor: o.brandForeground ?? '#0F172A',
        logoIsMark: o.brandLogoIsMark ?? false,
        logoUrl: o.logoUrl,
        cardImageUrl: o.brandCardImage,
      ),
    );
  });

  // ── branches ──────────────────────────────────────────────────────────
  server.on('GET', '/branches', (req) {
    req.requireCap('branches.read');
    final orgId = req.q('org_id');
    if (orgId == null) {
      req.badRequest('Query deserialize error: missing field `org_id`');
    }
    req.requireSameOrg(orgId);
    // `kind` picks one kind; omitted: selling branches only, plus the
    // warehouses with `include_warehouses=true` and the factories with
    // `include_factories=true` (branches/handlers.rs).
    final kind = req.q('kind');
    final withWarehouses = req.qBool('include_warehouses') ?? false;
    final withFactories = req.qBool('include_factories') ?? false;
    bool kindShown(Object? k) => switch (k) {
      'warehouse' => withWarehouses,
      'factory' => withFactories,
      _ => true,
    };
    return MockResponse.ok([
      for (final b in db['branches'].query(
        filters: {'org_id': orgId, 'kind': ?kind},
        where: (b) =>
            req.persona.seesBranch(b['id']! as String) &&
            (kind != null || kindShown(b['kind'])),
        sort: 'name',
      ))
        withServePick(db, b),
    ]);
  });

  server.on('GET', '/branches/{id}', (req) {
    req.requireCap('branches.read');
    final b = db['branches'].get(req.param('id'), what: 'Branch not found');
    req.requireSameOrg(b['org_id'] as String?);
    req.requireBranch(b['id']! as String);
    return MockResponse.ok(withServePick(db, b));
  });

  // The top bar's pay periods read the start day (one of Dawam's rules).
  server.on('GET', '/staff/attendance/settings', (req) {
    req.requireAnyCap(const ['hr.rules.view', 'hr.rules.edit']);
    return MockResponse.ok(
      db['attendance_settings'].query(filters: {'org_id': req.orgId}).first,
    );
  });

  server.on('GET', '/timezones', (req) => MockResponse.ok(mockTimezones));

  // ── realtime ──────────────────────────────────────────────────────────
  server.onStream('GET', '/realtime/stream', (req) {
    final branchId = req.q('branch_id');
    if (branchId != null) req.requireBranch(branchId);
    return server.channel(realtimeChannel(branchId));
  });

  // ── Dawam set-up progress (sidebar, command palette) ─────────────────
  server.on('GET', '/staff/employees', (req) {
    final branchId = req.q('branch_id');
    req.requireCap('hr.staff.read', branchId: branchId);
    final rows = db['employees'].query(
      filters: {
        'org_id': req.orgId,
        'employment_status': req.q('employment_status'),
        'kind': req.q('kind'),
        'department_id': req.q('department_id'),
      },
      where: (e) {
        final ids = (e['branch_ids'] as List?)?.cast<String>() ?? const [];
        if (branchId != null && !ids.contains(branchId)) return false;
        final scoped = req.persona.branchIds;
        return scoped == null || ids.any(scoped.contains);
      },
      search: req.q('search'),
      searchFields: const ['name', 'phone', 'employee_code', 'job_title'],
      sort: 'name',
    );
    return MockResponse.ok(rows);
  });

  server.on('GET', '/staff/work-shifts', (req) {
    req.requireCap('hr.schedule.read');
    return MockResponse.ok([
      for (final r in db['work_shifts'].query(
        filters: {'org_id': req.orgId},
        sort: 'start_time',
      ))
        _shiftAsRead(r),
    ]);
  });

  server.on('GET', '/staff/attendance/settings', (req) {
    final branchId = req.q('branch_id');
    req.requireAnyCap(const [
      'hr.rules.view',
      'hr.rules.edit',
    ], branchId: branchId);
    final row = db['attendance_settings'].firstWhere(
      (s) => s['org_id'] == req.orgId,
    );
    if (row == null) {
      return MockResponse.notFound('Attendance settings not found');
    }
    return MockResponse.ok(row);
  });

  // ── exports ───────────────────────────────────────────────────────────
  // POST /exports/pdf — render_pdf (src/exports/mod.rs): anyone signed in,
  // the body a PrintDoc, refused past pdf.rs's row cap in its own words.
  // The pages are the backend's to draw: the mock answers a tiny stand-in.
  server.on('POST', '/exports/pdf', (req) {
    final doc = req.bodyAs(PrintDoc.fromJson);
    final rows = mockPrintRows(doc);
    if (rows > mockPdfMaxRows) {
      req.badRequest(
        'That is about $rows rows, and a PDF holds at most $mockPdfMaxRows. '
        'Narrow the dates or the branch, or export Excel.',
      );
    }
    return MockResponse.bytes(
      mockPdfBytes(doc.filename),
      contentType: 'application/pdf',
    );
  });
}

/// The most rows one PDF may carry (pdf.rs `MAX_ROWS`).
const int mockPdfMaxRows = 10000;

/// What pdf.rs `row_count` counts: a band is one row; a table its body, its
/// footer and its header.
int mockPrintRows(PrintDoc doc) => doc.sheets
    .expand((s) => s.blocks)
    .map(
      (b) => switch (b) {
        PrintBlockTable(:final rows, :final footer) =>
          (rows?.length ?? 0) + (footer?.length ?? 0) + 1,
        _ => 1,
      },
    )
    .fold(0, (a, n) => a + n);

/// A minimal one-page PDF naming [title] (the mock's stand-in for the
/// backend's pages).
List<int> mockPdfBytes(String title) => utf8.encode(
  '%PDF-1.7\n'
  '1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n'
  '2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n'
  '3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >> endobj\n'
  '% ${title.replaceAll(RegExp(r'[\r\n]'), ' ')}\n'
  'trailer << /Root 1 0 R >>\n'
  '%%EOF\n',
);

final TaxPolicyPublic _taxPolicy = TaxPolicyPublic(
  taxRate: MockSeed.taxRate,
  taxInclusive: true,
  serviceChargeRate: 0,
  serviceChargeTaxable: true,
);

UserPublic _user(MockDb db, Persona p) {
  final row = db['users'].find(p.userId);
  if (row != null) return UserPublic.fromJson(row);
  return UserPublic(
    id: p.userId,
    name: p.displayName,
    email: p.email,
    role: UserRole.fromJson(p.role),
    orgId: p.orgId,
    branchId: p.homeBranchId,
    isActive: true,
  );
}

/// A `work_shifts` row as the server reads it: the columns' defaults (the
/// staff_schedules and shift_blocks migrations) where a bare insert left one
/// out, and `crosses_midnight`, a generated column.
MockRow _shiftAsRead(MockRow r) => {
  'grace_minutes': 15,
  'break_minutes': 0,
  'paid_break': true,
  'overtime_threshold_minutes': 15,
  'overtime_multiplier': 1.5,
  'checkin_window_minutes': 120,
  'is_active': true,
  'valid_days': const [0, 1, 2, 3, 4, 5, 6],
  ...r,
  'crosses_midnight': '${r['end_time']}'.compareTo('${r['start_time']}') <= 0,
};
