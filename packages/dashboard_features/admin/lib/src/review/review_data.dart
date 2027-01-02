/// The Review page's read and the rules the web runs in the browser
/// (`features/access/{review-page,flag-detail}.ts`).
library;

import 'package:dashboard_api/dashboard_api.dart' show ReplayFlag;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show DashTone;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `GET /authz/flags[?include_reviewed=true]` (listFlags), keyed like the
/// web's `useListFlags({include_reviewed: showReviewed || undefined})`
/// (ADM-REV-003, 005). The org rides the header, as on the web.
final reviewFlagsProvider = FutureProvider.autoDispose
    .family<List<ReplayFlag>, bool>((ref, includeReviewed) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(reviewFlagsPath));
      return ref
          .watch(apiProvider)
          .authz
          .listFlags(includeReviewed: includeReviewed ? true : null);
    });

/// What the web's review and bulk review invalidate: every key starting
/// `/authz/flags` (ADM-REV-011, 015).
const String reviewFlagsPath = '/authz/flags';

/// `REASON_TONE`; an unknown reason is neutral (ADM-REV-007).
DashTone reasonTone(String reason) => switch (reason) {
  'stale_snapshot' => DashTone.info,
  'unauthorized_offline' => DashTone.danger,
  'pin_wrong_branch' => DashTone.warning,
  // A bill, not a permission (the settlement track).
  'bill_mismatch' => DashTone.warning,
  'settled_twice' => DashTone.danger,
  // Till trust (sweep 2026-12-11).
  'approved_offline' => DashTone.warning,
  'author_not_on_device' => DashTone.danger,
  'discarded' => DashTone.danger,
  // A waste the server could not value, approved for the till's figure.
  'value_unknown' => DashTone.warning,
  // More was given back than was left of the payment.
  'refund_over_payment' => DashTone.warning,
  _ => DashTone.neutral,
};

/// A record thrown away on the till that the server had booked: it is not gone.
bool discardedButBooked(ReplayFlag f) =>
    f.reason == 'discarded' && f.details['already_booked'] == true;

/// An act the till had thrown away before it got here: nothing is wrong with it.
bool _thrownAway(ReplayFlag f) =>
    f.reason == 'kept_for_review' && f.details['code'] == 'THROWN_AWAY';

/// What two tills wrote down as one act, each with another amount or another way
/// of paying: only the first is booked (`first_minor`), the other
/// (`amount_minor`) is not. Null for any other flag.
String? _writtenTwice(ReplayFlag f) {
  if (f.reason != 'refund_over_payment' ||
      f.details['why'] != 'written_twice') {
    return null;
  }
  return switch (f.details['op_type']) {
    'refund_order' || 'refund_split' => 'refund',
    'void_order' || 'void_lines' => 'void',
    'pay_out' => 'pay_out',
    _ => 'record',
  };
}

/// Money that went back and was not more than was left of its payment: told
/// because it went back twice, or because the drawer it came from was deleted.
/// Null when it was more, or when nobody knows what was left.
String? _withinWhatWasLeft(Map<String, Object?> d) {
  final (amount, left) = (d['amount_minor'], d['left_minor']);
  if (amount is! num || left is! num || amount > left) return null;
  if (_whyTwice.contains(d['why'])) return 'refund_twice';
  return d['no_drawer_entry'] == true ? 'refund_no_drawer' : 'refund_to_check';
}

/// The reason's words of an act written down twice. With one amount (or one not
/// said) the two differ in how it was paid, and the server does not say in what.
String _twiceReason(String kind, Map<String, Object?> d) {
  final (first, second) = (d['first_minor'], d['amount_minor']);
  final two = first is num && second is num && first != second;
  return '${kind}_${two ? 'two_amounts' : 'came_twice'}';
}

/// The words of a flag's reason (`flag-detail.ts` `flagReasonKey`): one act
/// written down twice need not be too much.
String flagReasonKey(ReplayFlag f) {
  final reason = switch (f.reason) {
    _ when discardedButBooked(f) => 'discarded_but_booked',
    _ when _thrownAway(f) => 'kept_thrown_away',
    'refund_over_payment' => switch (_writtenTwice(f)) {
      final kind? => _twiceReason(kind, f.details),
      null => _withinWhatWasLeft(f.details) ?? f.reason,
    },
    final reason => reason,
  };
  return 'access.review.reasons.$reason';
}

/// The one line under a flag's reason that names what the owner needs: who
/// approved it, whose name it carried, the two bill figures, what was thrown
/// away (`flag-detail.ts` `flagDetailLines`). Keys and their interpolation
/// args; a missing field gives no line.
List<({String key, Map<String, Object?> args})> flagDetailLines(
  ReplayFlag f,
  String Function(num minor) money,
) {
  final d = f.details;
  String? str(String k) {
    final v = d[k];
    return v is String && v.trim().isNotEmpty ? v : null;
  }

  num? minor(String k) {
    final v = d[k];
    return v is num ? v : null;
  }

  final approver = f.approverName ?? str('approver_name');
  // What the till says it threw away, and what the server had of it.
  final closed = d['closed'];
  final onServer = [
    for (final amount in {
      if (closed is List)
        for (final c in closed)
          if (c is Map && c['amount_minor'] is num) c['amount_minor'] as num,
    })
      (
        key: 'access.review.detail.discardedOnServer',
        args: {'amount': money(amount)},
      ),
  ];
  final noManager = [
    if (d['no_valid_approval'] == true)
      (key: 'access.review.detail.noManager', args: const <String, Object?>{}),
  ];
  return switch (f.reason) {
    'approved_offline' when approver != null => [
      (key: 'access.review.detail.approvedBy', args: {'name': approver}),
    ],
    'author_not_on_device' when str('claimed_author_name') != null => [
      (
        key: 'access.review.detail.claimedAuthor',
        args: {'name': str('claimed_author_name')},
      ),
    ],
    'bill_mismatch'
        when minor('server_total') != null && minor('till_total') != null =>
      [
        (
          key: 'access.review.detail.billTotals',
          args: {
            'server': money(minor('server_total')!),
            'till': money(minor('till_total')!),
          },
        ),
      ],
    'settled_twice'
        when minor('booked_total') != null && minor('other_total') != null =>
      [
        (
          key: 'access.review.detail.settledTwice',
          args: {
            'booked': money(minor('booked_total')!),
            'other': money(minor('other_total')!),
          },
        ),
      ],
    'value_unknown' => [
      if (minor('stated_value_minor') != null)
        (
          key: 'access.review.detail.statedValue',
          args: {'amount': money(minor('stated_value_minor')!)},
        ),
      if (approver != null)
        (key: 'access.review.detail.approvedBy', args: {'name': approver}),
    ],
    // Both are in the books. That what came after is the same money is a guess,
    // and the words say so.
    'kept_for_review' when _thrownAway(f) => [
      if (minor('amount_minor') case final amount?)
        (key: 'access.review.detail.amount', args: {'amount': money(amount)}),
      (key: 'access.review.detail.doItAgain', args: const {}),
    ],
    'discarded' when discardedButBooked(f) => [
      if ((minor('booked_minor') ?? minor('amount_minor')) case final booked?)
        (
          key: 'access.review.detail.alreadyBooked',
          args: {'amount': money(booked)},
        ),
      if (minor('again_minor') case final then?)
        (
          key: 'access.review.detail.thenRecorded',
          args: {'amount': money(then)},
        ),
      ...onServer,
      if (approver != null)
        (key: 'access.review.detail.approvedBy', args: {'name': approver}),
      ...noManager,
    ],
    'discarded' => [
      if (minor('amount_minor') != null)
        (
          key: 'access.review.detail.discardedAmount',
          args: {'amount': money(minor('amount_minor')!)},
        ),
      ...onServer,
      // The owner may have entered it by hand: it can be in twice.
      if (d['already_reviewed'] == true)
        (key: 'access.review.detail.ownerDealtWith', args: const {}),
      if (approver != null)
        (key: 'access.review.detail.approvedBy', args: {'name': approver}),
      ...noManager,
    ],
    'refund_over_payment' when _writtenTwice(f) != null => [
      (
        key: 'access.review.detail.writtenTwice.${_writtenTwice(f)}',
        args: const {},
      ),
      if (str('ticket_ref') != null)
        (key: 'access.review.detail.bill', args: {'bill': str('ticket_ref')}),
      if (minor('first_minor') case final first?
          when first == minor('amount_minor'))
        (key: 'access.review.detail.sameAmount', args: {'amount': money(first)})
      else ...[
        if (minor('first_minor') case final first?)
          (key: 'access.review.detail.booked', args: {'amount': money(first)}),
        if (minor('amount_minor') case final other?)
          (
            key: 'access.review.detail.notBooked',
            args: {'amount': money(other)},
          ),
      ],
      // Nothing of a voided sale can be voided or refunded again: its money
      // goes in as a pay-out.
      if (_writtenTwice(f) != 'record')
        (
          key: 'access.review.detail.secondByHand.${_writtenTwice(f)}',
          args: const {},
        ),
    ],
    'refund_over_payment' => [
      // A newer server's word is left out, not shown as a key.
      if (_whyTwice.contains(str('why')))
        (key: 'access.review.detail.whyTwice.${str('why')}', args: const {}),
      if (str('ticket_ref') != null)
        (key: 'access.review.detail.bill', args: {'bill': str('ticket_ref')}),
      if (minor('amount_minor') != null)
        (
          key: 'access.review.detail.givenBack',
          args: {'amount': money(minor('amount_minor')!)},
        ),
      if (minor('left_minor') != null)
        (
          key: 'access.review.detail.leftOfPayment',
          args: {'amount': money(minor('left_minor')!)},
        )
      else if (d['known'] == false)
        (key: 'access.review.detail.unknownPayment', args: const {}),
      if (d['no_drawer_entry'] == true)
        (key: 'access.review.detail.noDrawer', args: const {}),
    ],
    _ => const [],
  };
}

/// How a sale's money came to go back twice (`flag-detail.ts` `WHY_TWICE`).
const Set<String> _whyTwice = {
  'voided_twice',
  'voided_after_refund',
  'refunded_after_void',
  'refunded_twice',
};

final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// The sale a flag's details name, to open it (`flagSale`); null for none.
String? flagSale(Map<String, Object?> details) {
  final id = details['order_id'];
  return id is String && _uuid.hasMatch(id) ? id : null;
}

/// Every detail a replay path writes that we have words for, with its tone:
/// the staff drink's, a dose rung offline outside what its size is allowed
/// today (the sale is kept as dialled), a sale a till voided after its drawer
/// was counted (the drawer stays as counted), and a sale queued by someone
/// whose account was deleted or switched off before the till sent it
/// (accepted and recorded under that person).
const Map<String, Map<String, DashTone>> _details = {
  'orders.staff_drink.record': {
    'comp_mismatch': DashTone.warning,
    'overspent': DashTone.warning,
    'device_overcounted': DashTone.info,
    'duplicate_id': DashTone.warning,
    'pool_off': DashTone.danger,
    'no_eligible_items': DashTone.danger,
    'item_not_eligible': DashTone.danger,
    'note_required': DashTone.warning,
  },
  'orders.dose': {'outside_range': DashTone.warning},
  'orders.create': {'amount_over_cap': DashTone.warning},
  'orders.void': {'after_count': DashTone.warning},
  'pos.sign_in': {
    'author_deleted': DashTone.warning,
    'author_inactive': DashTone.warning,
    'author_moved': DashTone.warning,
  },
};

/// A flag's `capability` cell read (`readFlagCapability`): the capability
/// without its `:detail`, and the words + tone of a detail we own (null for
/// a plain cell or a detail we have no words for) (ADM-REV-008, 009).
({String capability, ({String key, DashTone tone})? known}) readFlagCapability(
  String cell,
) {
  final at = cell.indexOf(':');
  if (at < 0) return (capability: cell, known: null);
  final capability = cell.substring(0, at);
  final detail = cell.substring(at + 1);
  final tone = _details[capability]?[detail];
  return (
    capability: capability,
    known: tone == null
        ? null
        : (
            key:
                'access.review.details.${capability.replaceAll('.', '_')}.$detail',
            tone: tone,
          ),
  );
}
