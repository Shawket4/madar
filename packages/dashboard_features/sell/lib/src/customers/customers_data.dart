/// The customers unit's vocabulary, rules and reads: the web's
/// `features/customers/{access,util}.ts`, `features/loyalty/shared/{access,
/// util,server-errors}.ts`, `features/loyalty/admin/members/{ledger,
/// adjust-schema}.ts` and `data/api/errors.ts` (`getErrorMessage`), plus one
/// Riverpod provider per web query hook.
///
/// Every read here watches the realtime epoch of its own path, so
/// [peopleInvalidator] (the web's `isPersonQuery` predicate: every
/// `/customers…` and `/loyalty/…` key) refetches exactly what the web's React
/// Query refetches.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show DashPaging;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/invalidate.dart';
import '../shared/error_text.dart';

// ── Limits (`customers/util.ts`, `adjust-schema.ts`) ──────────────────────

const int customerNameMax = 120;
const int customerNotesMax = 2000;

/// The server clamps `limit` to 500 (`LIMIT_MAX`).
const int customersLimitMax = 500;

/// The merge picker's server search asks for this many.
const int mergePickLimit = 20;

/// The ledger the member read carries at most (`ledgerTruncated`).
const int ledgerShownMax = 200;

const int adjustLimit = 1000000;
const int adjustReasonMin = 3;
const int adjustReasonMax = 500;

/// Where a customer first came from, in filter order (`SOURCES`).
const List<String> customerSources = [
  'pos',
  'online',
  'loyalty',
  'booking',
  'table_qr',
  'aggregator',
  'dashboard',
];

bool isCustomerSource(String? v) => v != null && customerSources.contains(v);

// ── Who may see and do what (`customers/access.ts`, loyalty `access.ts`) ──

/// The two capability families that meet on a person and never widen each
/// other: `customers.*` opens the customer, `loyalty.*` opens the card.
@immutable
class PeopleAccess {
  const PeopleAccess({
    required this.ready,
    required this.canViewCustomers,
    required this.canCreate,
    required this.canEdit,
    required this.canMerge,
    required this.canErase,
    required this.canViewAddresses,
    required this.canReadProgram,
    required this.canListMembers,
    required this.canViewMember,
    required this.canAdjust,
    required this.canForget,
    required this.canInspectWallet,
    required this.canOpenBookings,
  });

  factory PeopleAccess.of(Authz a) => PeopleAccess(
    ready: a.ready,
    canViewCustomers: a.can(Cap.customersView),
    canCreate: a.can(Cap.customersCreate),
    canEdit: a.can(Cap.customersEdit),
    canMerge: a.can(Cap.customersMerge),
    canErase: a.can(Cap.customersErase),
    canViewAddresses: a.can(Cap.customersAddressesView),
    canReadProgram: a.can(Cap.loyaltyRead),
    canListMembers: a.can(Cap.loyaltyMembersList),
    canViewMember: a.canAny(const [Cap.loyaltyMembersList, Cap.loyaltyRead]),
    canAdjust: a.can(Cap.loyaltyPointsAdjust),
    canForget: a.can(Cap.loyaltyMembersDelete),
    canInspectWallet: a.platform,
    canOpenBookings: a.can(Cap.bookingsRead),
  );

  /// Permissions are known (`authz.ready`).
  final bool ready;
  final bool canViewCustomers;
  final bool canCreate;
  final bool canEdit;

  /// Split from edit: a merge moves balances and retires a card.
  final bool canMerge;
  final bool canErase;

  /// Where they live is its own PII capability.
  final bool canViewAddresses;
  final bool canReadProgram;
  final bool canListMembers;
  final bool canViewMember;
  final bool canAdjust;
  final bool canForget;

  /// Google Wallet diagnostics: platform admins only.
  final bool canInspectWallet;

  /// A booking row opens its booking (`bookings.read`).
  final bool canOpenBookings;

  @override
  bool operator ==(Object other) =>
      other is PeopleAccess &&
      other.ready == ready &&
      other.canViewCustomers == canViewCustomers &&
      other.canCreate == canCreate &&
      other.canEdit == canEdit &&
      other.canMerge == canMerge &&
      other.canErase == canErase &&
      other.canViewAddresses == canViewAddresses &&
      other.canReadProgram == canReadProgram &&
      other.canListMembers == canListMembers &&
      other.canViewMember == canViewMember &&
      other.canAdjust == canAdjust &&
      other.canForget == canForget &&
      other.canInspectWallet == canInspectWallet &&
      other.canOpenBookings == canOpenBookings;

  @override
  int get hashCode => Object.hash(
    ready,
    canViewCustomers,
    canCreate,
    canEdit,
    canMerge,
    canErase,
    canViewAddresses,
    canReadProgram,
    canListMembers,
    canViewMember,
    canAdjust,
    canForget,
    canInspectWallet,
    canOpenBookings,
  );
}

final peopleAccessProvider = Provider<PeopleAccess>(
  (ref) => PeopleAccess.of(ref.watch(authzProvider)),
);

// ── Rows, balances, units ─────────────────────────────────────────────────

/// `modeOf`: the program collects stamps ("visits") or points.
String loyaltyModeOf(LoyaltySettings? s) =>
    s?.mode == 'visits' ? 'visits' : 'points';

/// `currencyLabel(mode, count)`: "points" / "orders" in the reader's
/// language, plural-aware (Arabic has six forms); no count reads as many.
String loyaltyUnit(Translator t, String mode, [num? count]) => t(
  mode == 'visits' ? 'loyalty.unitOrders' : 'loyalty.unitPoints',
  count: count ?? 2,
);

/// "120 points" (`${balance} ${currencyLabel(mode, balance)}`).
String loyaltyAmount(
  Translator t,
  String mode,
  int amount, {
  DashFormat? fmt,
}) =>
    '${fmt == null ? amount : fmt.fmtNumber(amount)} '
    '${loyaltyUnit(t, mode, amount)}';

/// The card's stamp tracks and what track 1 counts (`stamp_unit`).
final loyaltyTracksProvider = FutureProvider.autoDispose<TracksView>((ref) {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/loyalty/tracks'));
  return ref.watch(apiProvider).loyalty.getLoyaltyTracks();
});

/// What a stamp card counts ("item", "order", "stamp"), or null: not known,
/// or not theirs to read.
String? watchStampUnit(WidgetRef ref) =>
    ref.watch(peopleAccessProvider.select((a) => a.canReadProgram))
    ? ref.watch(loyaltyTracksProvider).value?.stampUnit
    : null;

/// `unitLabel`: "items", "stamps", else [loyaltyUnit].
String heldUnit(Translator t, String unit, [num? count]) => switch (unit) {
  'item' => t('loyalty.unitItems', count: count ?? 2),
  'stamp' => t('loyalty.unitStamps', count: count ?? 2),
  'points' => loyaltyUnit(t, 'points', count),
  _ => loyaltyUnit(t, 'visits', count),
};

/// `heldLabel`: one balance, in the word its programme counts by. Until the
/// unit is known: orders.
String heldLabel(Translator t, String mode, String? unit, [num? count]) =>
    mode == 'visits' && unit != null
    ? heldUnit(t, unit, count)
    : loyaltyUnit(t, mode, count);

/// `GET /loyalty/members/{id}/wallet`: their card in the wallets.
final memberWalletProvider = FutureProvider.autoDispose
    .family<MemberWallet, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/loyalty/members/$id/wallet'));
      return ref.watch(apiProvider).loyalty.getLoyaltyMemberWallet(id: id);
    });

/// One row of the people list (`PersonRow` from a customer).
@immutable
class PersonRow {
  const PersonRow({required this.customer, required this.mode});

  final Customer customer;

  /// The program in force, or null when the viewer may not read it.
  final String? mode;

  String get id => customer.id;
  String get name => customer.name;
  String? get phone => customer.phone;
  bool get isMember => customer.isMember ?? false;

  /// In the program's currency; null for a non-member or an unknown mode.
  int? get balance => !isMember || mode == null
      ? null
      : ((mode == 'visits' ? customer.visitsBalance : customer.pointsBalance) ??
            0);
}

// ── Birthdays, addresses ──────────────────────────────────────────────────

const List<String> _monthsLongEn = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];
const List<String> _monthsLongAr = [
  'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', //
  'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
];

String _arabicIndic(String s) => String.fromCharCodes(
  s.codeUnits.map((c) => c >= 0x30 && c <= 0x39 ? 0x0660 + c - 0x30 : c),
);

/// `formatBirthday`: "14 March" / "١٤ مارس" (`Intl` `{day: numeric, month:
/// long}` in the UI language — Arabic's own digits there, as the web's
/// browser formats it); a birthday has no year. Null when not given or not a
/// real day (29 February survives: the web formats it in 2024).
String? formatBirthday(int? month, int? day, String lang) {
  if (month == null || day == null || month < 1 || month > 12 || day < 1) {
    return null;
  }
  final d = DateTime.utc(2024, month, day);
  final ar = lang.startsWith('ar');
  final name = (ar ? _monthsLongAr : _monthsLongEn)[d.month - 1];
  return ar ? '${_arabicIndic('${d.day}')} $name' : '${d.day} $name';
}

/// `formatAddress`: place, "Unit n", "Floor n", street, landmark — trimmed,
/// blanks dropped, joined " · ".
String formatAddressLine(CustomerAddress a, Translator t) => [
  a.placeName,
  if (a.unitNumber case final u? when u.trim().isNotEmpty)
    t('customers.addresses.unit', args: {'n': u}),
  if (a.floor case final f? when f.trim().isNotEmpty)
    t('customers.addresses.floor', args: {'n': f}),
  a.addressLine,
  a.landmark,
].map((p) => p?.trim() ?? '').where((p) => p.isNotEmpty).join(' · ');

/// An address channel's name, or the raw code for one the tables lack.
String addressChannel(Translator t, String channel) =>
    t('customers.addresses.channel.$channel', defaultValue: channel);

// ── The ledger (`ledger.ts`) ──────────────────────────────────────────────

enum LedgerTone { earn, spend, reversal, gift, manual }

LedgerTone ledgerTone(LedgerEntry e) {
  if (e.kind.startsWith('reverse_')) return LedgerTone.reversal;
  if (e.source == 'manual') return LedgerTone.manual;
  if (e.source == 'birthday' || e.source == 'winback' || e.source == 'gift') {
    return LedgerTone.gift;
  }
  if (e.kind == 'redeem') return LedgerTone.spend;
  return LedgerTone.earn;
}

/// The sentence a manager needs for a row's kind and cause.
String ledgerLabel(LedgerEntry e, Translator t) {
  if (e.kind.startsWith('reverse_')) {
    final what = e.kind.substring('reverse_'.length);
    if (e.source == 'refund') {
      return what == 'redeem'
          ? t('loyalty.ledger.refundRedeem')
          : t('loyalty.ledger.refundEarn');
    }
    if (e.source == 'void') {
      return switch (what) {
        'redeem' => t('loyalty.ledger.voidRedeem'),
        'adjust' => t('loyalty.ledger.voidAdjust'),
        _ => t('loyalty.ledger.voidEarn'),
      };
    }
    return t('loyalty.ledger.reversal');
  }
  return switch (e.source) {
    'sale' => t('loyalty.ledger.sale'),
    'redemption' => t('loyalty.ledger.redemption'),
    'birthday' => t('loyalty.ledger.birthday'),
    'winback' => t('loyalty.ledger.winback'),
    'manual' => t('loyalty.ledger.manual'),
    'merge' => t('loyalty.ledger.merge'),
    'counter' =>
      e.kind == 'redeem'
          ? t('loyalty.ledger.counterRedeem')
          : t('loyalty.ledger.counterEarn'),
    'gift' => t('loyalty.ledger.gift'),
    _ => e.kind,
  };
}

/// Ids of rows that later reversals undid whole. Part of a sale refunded takes
/// back part of its points: that row still stands. A void undoes all of it,
/// even where the member no longer held all the points to take back.
Set<String> reversedIds(Iterable<LedgerEntry> entries) {
  final voided = <String>{};
  final back = <String, int>{};
  for (final e in entries) {
    final id = e.reversesId;
    if (id == null || id.isEmpty) continue;
    if (e.source == 'void') voided.add(id);
    back[id] = (back[id] ?? 0) + e.points.abs();
  }
  return {
    for (final e in entries)
      if (voided.contains(e.id) || (back[e.id] ?? -1) >= e.points.abs()) e.id,
  };
}

/// "+12" / "−5" with a true minus / "0".
String signedAmount(int n) => n > 0 ? '+$n' : (n < 0 ? '−${n.abs()}' : '0');

/// "by Mona" for a person, "automatic" for the system.
String ledgerActor(LedgerEntry e, Translator t) {
  final name = e.createdByName;
  if (name != null && name.isNotEmpty) {
    return t('loyalty.ledger.by', args: {'name': name});
  }
  if (e.createdBy != null) return t('loyalty.ledger.by', args: {'name': '—'});
  return t('loyalty.ledger.bySystem');
}

// ── Errors (the words: shared/error_text.dart) ────────────────────────────

/// The server's sentence: the exception's own message first (in real mode
/// the core has already worded it in the active language; the envelope's
/// `error` beside it stays in English), else the envelope's `error` /
/// `message`.
String? serverText(Object? e) {
  if (e is! ApiException) return null;
  if (e.message.isNotEmpty) return e.message;
  final d = e.details;
  if (d is Map) {
    final err = d['error'];
    if (err is String) return err;
    final msg = d['message'];
    if (msg is String) return msg;
  }
  return null;
}

/// A 409 with the backend's [code] (`refusedWith`).
bool refusedWith(Object? e, String code) =>
    e is ApiException && e.status == 409 && e.code == code;

/// "Another customer already has this phone" (`isPhoneTaken`).
bool isPhoneTaken(Object? e) => refusedWith(e, 'CUSTOMER_PHONE_EXISTS');

/// Only the duplicate holds a card, so it must stay (`isMemberMustSurvive`).
bool isMemberMustSurvive(Object? e) =>
    refusedWith(e, 'CUSTOMER_MERGE_MEMBER_SURVIVES');

/// The loyalty endpoints' refusals the screen can point at
/// (`loyaltyServerError`): the adjust "note required" one gets its field.
({bool noteRequired, String message}) loyaltyServerError(
  Object? e,
  Translator t,
) {
  // The backend's own (English) sentence is what names the refusal; the
  // message beside it may already be in Arabic.
  final d = e is ApiException ? e.details : null;
  final text = [
    serverText(e),
    if (d is Map) d['error'],
  ].whereType<String>().join(' ');
  final mentionsNote = RegExp(r'\(note\)|adjusted', caseSensitive: false);
  final saysWhy = RegExp('say why|note', caseSensitive: false);
  if (mentionsNote.hasMatch(text) && saysWhy.hasMatch(text)) {
    return (
      noteRequired: true,
      message: t('loyalty.errors.serverNoteRequired'),
    );
  }
  return (noteRequired: false, message: sellErrorText(e, t));
}

// ── Reads ─────────────────────────────────────────────────────────────────

/// Marks every person read stale (`invalidateQueries({predicate:
/// isPersonQuery})`). Take it BEFORE a mutation's await and call it after,
/// whatever became of the widget: the web's query client refetches even
/// when the dialog or the page closed mid-save.
VoidCallback peopleInvalidator(WidgetRef ref) {
  final bus = ref.read(realtimeBusProvider);
  return () => bus.invalidate(SellInvalidate.people);
}

/// The arguments of [customersListProvider] (`useListCustomers`).
typedef CustomersQuery = ({
  String q,
  bool? member,
  String? source,
  int limit,
  int offset,
});

/// The list's key for one page (0-based) at [size] rows: the endpoint
/// counts nothing, so one row more is asked for (`DashPaging.window`).
CustomersQuery customersPageKey({
  required String q,
  required bool? member,
  required String? source,
  required int pageIndex,
  required int size,
}) {
  final w = DashPaging.window(pageIndex + 1, size);
  return (
    q: q,
    member: member,
    source: source,
    limit: w.limit,
    offset: w.offset,
  );
}

/// `GET /customers?q&member&source&limit&offset`.
final customersListProvider = FutureProvider.autoDispose
    .family<List<Customer>, CustomersQuery>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/customers'));
      return ref
          .watch(apiProvider)
          .customers
          .listCustomers(
            q: k.q.isEmpty ? null : k.q,
            member: k.member,
            source: k.source,
            limit: k.limit,
            offset: k.offset,
          );
    });

/// `GET /customers?q&limit=20` — the merge picker's own read
/// (`useListCustomers({q, limit: 20})`: no offset, no filters).
final mergePickProvider = FutureProvider.autoDispose
    .family<List<Customer>, String>((ref, q) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/customers'));
      return ref
          .watch(apiProvider)
          .customers
          .listCustomers(q: q.isEmpty ? null : q, limit: mergePickLimit);
    });

/// `GET /loyalty/settings[?branch_id]` (`useGetLoyaltySettings`): the
/// program in force (null branch = the organisation's).
final loyaltySettingsProvider = FutureProvider.autoDispose
    .family<LoyaltySettings, String?>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/loyalty/settings'));
      return ref
          .watch(apiProvider)
          .loyalty
          .getLoyaltySettings(branchId: branchId);
    });

/// `GET /customers/{id}` (`useGetCustomer`): a merged id resolves.
final customerDetailProvider = FutureProvider.autoDispose
    .family<CustomerDetail, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/customers/$id'));
      return ref.watch(apiProvider).customers.getCustomer(id: id);
    });

/// The arguments of [loyaltyMemberProvider].
typedef MemberQuery = ({String id, String? branchId});

/// `GET /loyalty/members/{id}[?branch_id]` (`useGetLoyaltyMember`, asked
/// once: `retry: false`).
final loyaltyMemberProvider = FutureProvider.autoDispose
    .family<MemberDetail, MemberQuery>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/loyalty/members/${k.id}'));
      return ref
          .watch(apiProvider)
          .loyalty
          .getLoyaltyMember(id: k.id, branchId: k.branchId);
    }, retry: (_, _) => null);

/// `GET /customers/{id}/addresses` (`useListCustomerAddresses`).
final customerAddressesProvider = FutureProvider.autoDispose
    .family<List<CustomerAddress>, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/customers/$id/addresses'));
      return ref.watch(apiProvider).customers.listCustomerAddresses(id: id);
    });

/// The arguments of [customerBookingsProvider].
typedef CustomerBookingsQuery = ({String id, int limit, int offset});

/// One page (0-based) of a customer's bookings: a row more than [size] says
/// whether a next page exists.
CustomerBookingsQuery customerBookingsKey(String id, int page, int size) {
  final w = DashPaging.window(page + 1, size);
  return (id: id, limit: w.limit, offset: w.offset);
}

/// `GET /customers/{id}/bookings?limit&offset`
/// (`useListCustomerBookings`).
final customerBookingsProvider = FutureProvider.autoDispose
    .family<List<BookingView>, CustomerBookingsQuery>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/customers/${k.id}/bookings'));
      return ref
          .watch(apiProvider)
          .customers
          .listCustomerBookings(id: k.id, limit: k.limit, offset: k.offset);
    });

/// A row or a name that opens a person: what their page reads first (their
/// card follows, once the customer says there is one).
void warmCustomer(WidgetRef ref, String id) {
  final access = ref.read(peopleAccessProvider);
  if (access.canViewCustomers) {
    ref.warm(customerDetailProvider(id));
  } else if (access.canViewMember) {
    ref.warm(loyaltyMemberProvider((id: id, branchId: null)));
  }
}

/// A customer's orders at every branch, past the latest 50 their own record
/// carries. An older server ignores `customer_id`: see the page.
typedef CustomerOrdersQuery = ({String id, int page, int size});

final customerOrdersProvider = FutureProvider.autoDispose
    .family<PaginatedOrders, CustomerOrdersQuery>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/orders'));
      return ref
          .watch(apiProvider)
          .orders
          .listOrders(customerId: k.id, page: k.page, perPage: k.size);
    });
