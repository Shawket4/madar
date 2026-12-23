/// What Rewards › Overview and Members read beyond `loyalty_mock.dart`:
/// stats, tracks, the latest messages and the members query, over the same
/// member rows; and (when no other area answers them) behaviour, campaigns and
/// the weekly balance as small fixed figures.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';

import 'support.dart';

void registerRewardsOverviewMocks(MockServer server, MockDb db) {
  List<MockRow> members(MockRequest req) {
    final needle = '${(req.body as Map?)?['q'] ?? ''}'.trim().toLowerCase();
    return db['customers'].where(
      (c) =>
          c['is_member'] == true &&
          (needle.isEmpty ||
              '${c['name']}'.toLowerCase().contains(needle) ||
              '${c['phone'] ?? ''}'.contains(needle)),
    );
  }

  server
    ..on('GET', '/loyalty/tracks', (req) {
      req.requireCap('loyalty.read');
      return MockResponse.ok({
        'mode': 'visits',
        'stamp_unit': 'order',
        'track_one_size': 6,
        'tracks': [
          {'position': 1, 'name_en': 'Coffee', 'name_ar': 'القهوة'},
          {
            'position': 2,
            'name_en': 'Bakery',
            'name_ar': 'المخبوزات',
            'size': 8,
          },
        ],
      });
    })
    ..on('GET', '/loyalty/stats', (req) {
      final branch = req.q('branch_id');
      req.requireCap('loyalty.members.list', branchId: branch);
      final to = req.qDateTime('to') ?? req.now;
      final total = members(req).length;
      return MockResponse.ok({
        'mode': 'visits',
        'stamp_unit': 'order',
        'from': req.q('from') ?? to.toIso8601String(),
        'to': to.toIso8601String(),
        'branch_id': branch,
        'members_total': total,
        'members_with_card': (total * 0.6).round(),
        'new_members': 14,
        'active_members': 41,
        'earned': 212,
        'redemptions': 23,
        'messages_sent': 96,
        'messages_seen': 40,
        'daily': [
          for (var d = 13; d >= 0; d--)
            {
              'date': MockClock.cairoDate(to.subtract(Duration(days: d))),
              'new_members': (d * 5) % 4,
              'active': 6 + (d * 3) % 5,
              'earned': 12 + (d * 7) % 9,
              'redemptions': d % 3,
            },
        ],
        'per_track': [
          {'position': 1, 'earned': 160, 'redemptions': 18},
          {'position': 2, 'earned': 52, 'redemptions': 5},
        ],
      });
    })
    ..on('GET', '/loyalty/broadcasts', (req) {
      req.requireCap('loyalty.members.list');
      return MockResponse.ok({
        'total': 1,
        'sent_last_24h': 0,
        'limits': {
          'daily_limit': 3,
          'line_max': 120,
          'member_gap_hours': 24,
          'schedule_max_days': 30,
          'schedule_min_minutes': 5,
        },
        'items': [
          {
            'id': 'msg-1',
            'line_en': 'Two stamps on iced drinks this week',
            'line_ar': 'ختمين على المشروبات المثلجة الأسبوع ده',
            'audience': {'rules': <Object?>[]},
            'status': 'sent',
            'created_at': '2026-10-01T09:00:00Z',
            'scheduled_for': '2026-10-01T10:00:00Z',
            'started_at': '2026-10-01T10:00:00Z',
            'finished_at': '2026-10-01T10:04:00Z',
            'recipients': 96,
            'sent': 90,
            'seen': 40,
            'apple': 60,
            'google': 30,
            'whatsapp': 0,
            'pending': 0,
            'failed': 0,
            'unreachable': 6,
            'skipped_opted_out': 0,
            'skipped_recent': 0,
            'whatsapp_fallback': false,
          },
        ],
      });
    })
    ..on('POST', '/loyalty/members/query', (req) {
      req.requireCap('loyalty.members.list');
      final body = (req.body as Map?) ?? const {};
      final desc = body['desc'] != false;
      Comparable<Object?> by(MockRow c) => switch (body['sort']) {
        'name' => '${c['name']}',
        'balance' => (c['visits_balance'] as num?)?.toInt() ?? 0,
        'last_visit' => '${c['last_order_at'] ?? c['created_at']}',
        _ => '${c['created_at']}',
      };
      final rows = members(
        req,
      )..sort((a, b) => desc ? by(b).compareTo(by(a)) : by(a).compareTo(by(b)));
      final limit = (body['limit'] as num?)?.toInt() ?? 50;
      final offset = (body['offset'] as num?)?.toInt() ?? 0;
      return MockResponse.ok({
        'total': rows.length,
        'rows': [
          for (final (i, c) in rows.skip(offset).take(limit).indexed)
            () {
              final balance = (c['visits_balance'] as num?)?.toInt() ?? 0;
              return {
                'id': c['id'],
                'name': c['name'],
                'phone': c['phone'] ?? '',
                'locale': 'ar',
                'balance': balance,
                'lifetime': balance + 6,
                'rewards_ready': balance ~/ 6,
                'enrolled_at': c['created_at'],
                'last_visit_at': c['last_order_at'] ?? c['created_at'],
                'marketing_opt_out': i == 1,
                'apple_devices': i.isEven ? 1 : 0,
                'google_card': i % 3 == 1,
                'birth_month': null,
                'tracks': null,
              };
            }(),
        ],
      });
    });

  onIfAbsent(server, 'GET', '/loyalty/behavior', (req) {
    req.requireCap('loyalty.members.list', branchId: req.q('branch_id'));
    final now = req.now;
    return MockResponse.ok(
      LoyaltyBehavior(
        from: now,
        to: now,
        totalMembers: members(req).length,
        activeMembers: 41,
        activeMemberRate: 0.34,
        repeatMembers: 26,
        oneTimeMembers: 15,
        repeatVisitRate: 0.634,
        newMembersActive: 9,
        returningMembersActive: 32,
        newMemberShare: 0.22,
        membersEverRedeemed: 48,
        redemptionRate: 0.4,
        redemptionRatio: 0.71,
      ),
    );
  });
  onIfAbsent(server, 'GET', '/loyalty/campaign-effectiveness', (req) {
    req.requireCap('loyalty.members.list');
    return MockResponse.ok(
      CampaignEffectiveness(
        from: req.now,
        to: req.now,
        campaigns: const [
          CampaignEffectivenessRow(
            campaign: 'birthday',
            sent: 8,
            returnedWithin30d: 5,
            returnRate: 0.625,
          ),
          CampaignEffectivenessRow(
            campaign: 'winback',
            sent: 20,
            returnedWithin30d: 6,
            returnRate: 0.3,
          ),
        ],
      ),
    );
  });
  onIfAbsent(server, 'GET', '/loyalty/liability-trend', (req) {
    req.requireCap('loyalty.members.list');
    return MockResponse.ok(
      LiabilityTrend(
        from: req.now,
        to: req.now,
        currency: 'visits',
        points: [
          LiabilityTrendPoint(week: DateTime.utc(2026, 9, 12), outstanding: 34),
          LiabilityTrendPoint(week: DateTime.utc(2026, 9, 19), outstanding: 21),
          LiabilityTrendPoint(week: DateTime.utc(2026, 9, 26), outstanding: -8),
          LiabilityTrendPoint(week: DateTime.utc(2026, 10, 3), outstanding: 17),
        ],
      ),
    );
  });
}
