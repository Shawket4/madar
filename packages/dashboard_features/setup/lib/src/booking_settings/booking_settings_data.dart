/// What Settings › Bookings reads and saves: one branch's booking rules
/// (web `features/bookings/booking-rules-pane.tsx`, `rules-form.ts`). The
/// Bookings page, where the host works, links here.
library;

import 'package:dashboard_api/dashboard_api.dart' show BookingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show DateFormat;

abstract final class BookingSettingsPaths {
  static const String settings = '/bookings/settings';

  /// `invalidateBookings`: every key starting `/bookings` or `/floor`.
  static const List<String> invalidated = ['/bookings', '/floor'];
}

/// `GET /bookings/settings?branch_id=` (`useGetBookingSettings`), read for the
/// top bar's branch. `booking.*` refreshes it (`/bookings`).
final bookingRulesProvider = FutureProvider.autoDispose
    .family<BookingSettings, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(BookingSettingsPaths.settings));
      return ref
          .watch(apiProvider)
          .bookings
          .getBookingSettings(branchId: branchId);
    });

/// Sunday = 0 … Saturday = 6, the backend's `dow`.
const List<int> bookingDows = [0, 1, 2, 3, 4, 5, 6];

/// Saving the rules needs both: the server guards them like the branch's
/// delivery settings (sweep CUST-B8).
bool mayEditBookingRules(Authz a) =>
    a.can(Cap.bookingsEdit) && a.can(Cap.deliverySettingsEdit);

/// The words that refuse [draft], by the field they show under; empty = it may
/// be sent. Days with a time missing show under `hours`.
Map<String, String> bookingRulesErrors(Map<String, Object?> draft) => {
  if ((draft['max_party']! as num) < (draft['min_party']! as num))
    'max_party': 'bookings.errPartyRange',
  if ([
    for (final h in (draft['hours']! as List).cast<Map<String, Object?>>())
      if (h['open'] == '' || h['close'] == '') h,
  ].isNotEmpty)
    'hours': 'bookings.errHours',
  // NaN: its box could not read it.
  for (final MapEntry(:key, :value) in draft.entries)
    if (value is num && !value.isFinite) key: 'inputs.unreadable',
};

/// The fields a blank saves as null.
const Set<String> bookingOptionalFields = {
  'auto_no_show_minutes',
  'reminder_lead_minutes',
  'max_covers_per_slot',
};

/// The weekday's long name in the UI language (`Intl.DateTimeFormat`
/// `en-GB` / `ar-EG`, `weekday: "long"`).
String bookingDayName(int dow, {required bool arabic}) {
  final locale = arabic ? 'ar' : 'en_GB';
  initializeDateFormatting(locale);
  // 2024-01-07 was a Sunday.
  return DateFormat('EEEE', locale).format(DateTime(2024, 1, 7 + dow));
}

/// [draft] (the settings' JSON, as edited) as the PUT body: the whole
/// object, the blank optional fields as explicit nulls.
BookingSettings bookingSettingsBody(Map<String, Object?> draft) {
  final s = BookingSettings.fromJson(draft);
  return BookingSettings(
    branchId: s.branchId,
    enabled: s.enabled,
    hours: s.hours,
    slotMinutes: s.slotMinutes,
    defaultDurationMinutes: s.defaultDurationMinutes,
    minParty: s.minParty,
    maxParty: s.maxParty,
    leadTimeMinutes: s.leadTimeMinutes,
    horizonDays: s.horizonDays,
    holdMinutes: s.holdMinutes,
    autoNoShowMinutes: s.autoNoShowMinutes,
    reminderLeadMinutes: s.reminderLeadMinutes,
    requireOtp: s.requireOtp,
    maxCoversPerSlot: s.maxCoversPerSlot,
    blackoutDates: s.blackoutDates,
    // Null (a server from before them) is left out: the server keeps its own.
    usualStayMinutes: s.usualStayMinutes,
    clearingMinutes: s.clearingMinutes,
    earlyWarningMinutes: s.earlyWarningMinutes,
    explicitNulls: {
      for (final k in bookingOptionalFields)
        if (draft[k] == null) k,
    },
  );
}
