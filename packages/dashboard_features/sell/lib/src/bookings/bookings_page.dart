/// `/bookings` (the web's `features/bookings/bookings-page.tsx`, SELL-BKG
/// rows): the host's day — a list for working the phone and a timeline by
/// table — with create/edit, seat, complete, no-show and cancel in reach.
///
/// No in-page gate (SELL-BKG-074): every control shows to whoever reaches
/// the page and the server refuses what the person may not do.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show BookingView, CancelBookingRequest, SeatBookingRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/booking_status.dart';
import '../shared/branch_required.dart';
import '../shared/customer_link.dart';
import '../shared/invalidate.dart';
import '../shared/phone.dart';
import '../floor/floor_providers.dart' show floorTablesProvider;
import 'booking_dialog.dart';
import 'bookings_parts.dart';
import 'bookings_providers.dart';
import 'bookings_timeline.dart';
import 'bookings_util.dart';
import '../shared/error_text.dart';

class BookingsPage extends ConsumerStatefulWidget {
  const BookingsPage({this.date, this.bookingId, super.key});

  /// The route's builder (routes.dart points here).
  static Widget route(BuildContext context, GoRouterState state) {
    final q = state.uri.queryParameters;
    final date = q['date'];
    return BookingsPage(
      date: isBookingYmd(date) ? date : null,
      bookingId: q['booking'],
    );
  }

  /// The picked branch's settings, tables and the day the page opens on
  /// (`?date=`, else the service day by the clock and the org's zone), the
  /// keys the page watches on mount; nothing with All branches.
  static void prefetch(DashPrefetcher warm, Scope scope) {
    final branchId = scope.branchId;
    if (branchId == null) return;
    final asked = warm.query['date'];
    final date = isBookingYmd(asked)
        ? asked!
        : serviceToday(
            warm.read(clockProvider)(),
            warm.read(formatProvider).timezone,
          );
    warm(bookingSettingsProvider(branchId));
    warm(floorTablesProvider(branchId));
    warm(bookingDayProvider((branchId: branchId, date: date)));
  }

  /// `?date=YYYY-MM-DD` (validated): that day (SELL-BKG-030).
  final String? date;

  /// `?booking=`: that booking's dialog once the day loads (SELL-BKG-031).
  final String? bookingId;

  @override
  ConsumerState<BookingsPage> createState() => _BookingsPageState();
}

class _BookingsPageState extends ConsumerState<BookingsPage>
    with DashRememberedState {
  late String _date = widget.date ?? _today();
  String _view = 'list';
  String _filter = 'active';
  bool _exporting = false;
  late DateTime _now = ref.read(clockProvider)();
  Timer? _tick;
  AppLifecycleListener? _lifecycle;

  /// The `?booking=` link already followed.
  String? _followed;

  // ── memory: the day, the view and the status filter come back with the
  // page (`DashRememberedState`); a `?date=` link still wins. ──

  @override
  String get memoryKey => 'sell.bookings';

  @override
  Map<String, Object?> get rememberedValues => {
    'date': _date,
    'view': _view,
    'filter': _filter,
  };

  @override
  void restoreRemembered(DashMemo m) {
    final date = m.string('date');
    _date = widget.date ?? (isBookingYmd(date) ? date! : _today());
    final view = m.string('view');
    _view = view == 'timeline' ? 'timeline' : 'list';
    final filter = m.string('filter');
    _filter = filter != null && bookingFilters.contains(filter)
        ? filter
        : 'active';
  }

  String _today() => serviceToday(
    ref.read(clockProvider)(),
    ref.read(formatProvider).timezone,
  );

  BookingDayKey? get _dayKey {
    final b = ref.read(sellBranchIdProvider);
    return b == null ? null : (branchId: b, date: _date);
  }

  /// The day list's `refetchInterval` / `refetchOnWindowFocus` (SELL-BKG-004).
  void _refetchDay() {
    final key = _dayKey;
    if (key != null) ref.invalidate(bookingDayProvider(key));
  }

  @override
  void initState() {
    super.initState();
    // Late / Due flip by the clock, not by an event (SELL-BKG-035).
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      setState(() => _now = ref.read(clockProvider)());
      _refetchDay();
    });
    _lifecycle = AppLifecycleListener(onResume: _refetchDay);
  }

  @override
  void didUpdateWidget(BookingsPage old) {
    super.didUpdateWidget(old);
    // Only a change of the link moves the day; the picker is free after.
    final d = widget.date;
    if (d != null && d != old.date) _date = d;
  }

  @override
  void dispose() {
    _tick?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  /// Follows `?booking=` once that day's list has loaded: the filter goes to
  /// All and the booking's edit dialog opens (any status, SELL-BKG-077); the
  /// link's `date` and `booking` leave the URL whether or not it was found.
  void _followLink(AsyncValue<List<BookingView>> listQ) {
    final id = widget.bookingId;
    if (id == null || id == _followed || !listQ.hasValue || listQ.hasError) {
      return;
    }
    if (widget.date != null && widget.date != _date) return;
    _followed = id;
    final linked = listQ.value!.where((b) => b.id == id).firstOrNull;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final uri = GoRouterState.of(context).uri;
      final q = Map<String, String>.of(uri.queryParameters)
        ..remove('date')
        ..remove('booking');
      GoRouter.of(context).go(
        Uri(path: uri.path, queryParameters: q.isEmpty ? null : q).toString(),
      );
      if (linked == null) return;
      setState(() => _filter = 'all');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openDialog(linked);
      });
    });
  }

  Future<void> _openDialog(BookingView? booking) async {
    final branchId = ref.read(sellBranchIdProvider);
    if (branchId == null) return;
    final day = await showBookingDialog(
      context,
      branchId: branchId,
      date: _date,
      booking: booking,
    );
    // Booked for another day: go there, or the booking seems to vanish.
    if (mounted && day != null && day != _date) setState(() => _date = day);
  }

  /// Intent on a control opening the dialog on [booking] (null: a new one).
  void _warmDialog(BookingView? booking) {
    final branchId = ref.read(sellBranchIdProvider);
    if (branchId == null) return;
    warmBookingDialog(ref, branchId: branchId, date: _date, booking: booking);
  }

  /// Seat / complete / no-show / cancel: a toast, then bookings and the
  /// floor refetch; a failure toasts the server's words.
  Future<void> _act(String done, Future<Object?> Function() call) async {
    final t = ref.read(tProvider);
    // Captured now: the refresh runs even if the page closes mid-request.
    final bus = ref.read(realtimeBusProvider);
    try {
      await call();
      bus.invalidate(SellInvalidate.bookings);
      if (!mounted) return;
      DashToast.success(context, done);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, sellErrorText(e, t));
    }
  }

  Future<void> _seat(BookingView b) {
    final t = ref.read(tProvider);
    return _act(
      t('bookings.seated'),
      () => ref
          .read(apiProvider)
          .bookings
          .seatBooking(id: b.id, body: const SeatBookingRequest()),
    );
  }

  Future<void> _complete(BookingView b) {
    final t = ref.read(tProvider);
    return _act(
      t('bookings.completed'),
      () => ref.read(apiProvider).bookings.completeBooking(id: b.id),
    );
  }

  Future<void> _noShow(BookingView b) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('bookings.noShowTitle', args: {'name': b.guestName}),
      text: t('bookings.noShowBody'),
      verb: t('bookings.noShow'),
      danger: true,
    );
    if (!ok || !mounted) return;
    await _act(
      t('bookings.noShowDone'),
      () => ref.read(apiProvider).bookings.noShowBooking(id: b.id),
    );
  }

  Future<void> _cancel(BookingView b) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('bookings.cancelTitle', args: {'name': b.guestName}),
      text: t('bookings.cancelBody'),
      verb: t('bookings.cancelBooking'),
      danger: true,
    );
    if (!ok || !mounted) return;
    await _act(
      t('bookings.cancelled'),
      () => ref
          .read(apiProvider)
          .bookings
          .cancelBooking(
            id: b.id,
            body: const CancelBookingRequest(
              notifyGuest: true,
              explicitNulls: {'reason'},
            ),
          ),
    );
  }

  /// Re-reads the day (declaring the export), applies the page's filter and
  /// writes `Madar-Bookings-<date>-<today>.xlsx` (SELL-BKG-033/034).
  Future<void> _export(String branchId) async {
    final t = ref.read(tProvider);
    final brand = ref.read(publicBrandProvider).value;
    final exporter = ref.read(exporterProvider);
    final filter = _filter;
    final date = _date;
    setState(() => _exporting = true);
    try {
      final day = await apiWithHeaders(
        ref.read(transportProvider),
        exportRequestHeaders,
      ).bookings.listBookings(branchId: branchId, date: date);
      if (!mounted) return;
      final toast = DashToast.loading(context, t('excel.generating'));
      final outcome = await exporter.exportFile(
        ExcelConfig(
          filename: 'Madar-Bookings-$date',
          logoUrl: exportLogoUrl(brand),
          meta: date,
          sheets: [
            ExcelSheet<BookingView>(
              name: t('bookings.title'),
              title: t('bookings.title'),
              subtitle: bookingFilterLabel(t, filter),
              rows: filterBookings(day, filter),
              columns: bookingExportColumns(t),
            ),
          ],
        ),
      );
      toast.update(
        outcome is ExportDone ? DashToastKind.success : DashToastKind.error,
        outcome.message(t),
      );
    } on Object catch (e) {
      if (mounted) DashToast.error(context, sellErrorText(e, t));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final branchId = ref.watch(sellBranchIdProvider);
    if (branchId == null) {
      return _frame(t, child: DashPickBranch(title: t('bookings.pickBranch')));
    }
    ref.watch(publicBrandProvider);
    final fmt = ref.watch(formatProvider);
    final settingsQ = ref.watch(bookingSettingsProvider(branchId));
    final tablesQ = ref.watch(floorTablesProvider(branchId));
    final dayKey = (branchId: branchId, date: _date);
    final listQ = ref.watch(bookingDayProvider(dayKey));
    _followLink(listQ);
    final all = listQ.value ?? const <BookingView>[];
    final totals = DayTotals.of(all);
    final needsTable = [
      for (final b in all)
        if (b.needsTable) b,
    ];
    final today = serviceToday(ref.read(clockProvider)(), fmt.timezone);
    final loading = listQ.awaitingFirst;
    final settings = settingsQ.value;

    // A day that didn't load has no figures, not zeros.
    final figures = listQ.failedFirst
        ? null
        : DashFigures(
            key: const ValueKey('bookings-figures'),
            items: [
              DashLedgerItem(
                key: 'total',
                label: t('bookings.statBookings'),
                value: totals.total,
                format: DashStatFormat.number,
                icon: 'calendar-days',
                loading: loading,
              ),
              DashLedgerItem(
                key: 'covers',
                label: t('bookings.statCovers'),
                value: totals.covers,
                format: DashStatFormat.number,
                icon: 'users',
                loading: loading,
              ),
              DashLedgerItem(
                key: 'seated',
                label: t('bookings.statSeated'),
                value: totals.seated,
                format: DashStatFormat.number,
                icon: 'armchair',
                loading: loading,
              ),
              DashLedgerItem(
                key: 'noShow',
                label: t('bookings.statNoShow'),
                value: totals.noShow,
                format: DashStatFormat.number,
                icon: 'user-x',
                tone: totals.noShow > 0 ? DashTone.danger : DashTone.neutral,
                loading: loading,
              ),
            ],
          );

    final authz = ref.watch(authzProvider);
    final canEditRules =
        authz.can(Cap.bookingsEdit) && authz.can(Cap.deliverySettingsEdit);
    // The server refuses a new booking without this right (a cashier's role
    // has not got it).
    final canCreate = authz.can(Cap.bookingsCreate);
    return _frame(
      t,
      description: t('bookings.description'),
      exportButton: DashExportButton(
        key: const ValueKey('bookings-export'),
        onExport: (_) => _export(branchId),
        loading: _exporting,
        enabled: all.isNotEmpty,
      ),
      primary: canCreate
          ? DashButton(
              key: const ValueKey('bookings-new'),
              label: t('bookings.new'),
              icon: 'plus',
              onPressed: () => _openDialog(null),
              onIntent: () => _warmDialog(null),
            )
          : null,
      // The booking rules live in Settings, guarded like the branch's
      // delivery settings (sweep CUST-B8): `bookings.edit` AND
      // `delivery.settings.edit`.
      more: [
        if (canEditRules)
          DashAct(
            label: t('bookings.rules'),
            icon: 'settings-2',
            link: '/settings/bookings',
          ),
      ],
      figures: figures,
      filters: [
        _DayStepper(
          date: _date,
          today: today,
          onDate: (d) => setState(() => _date = d),
          onDateIntent: (d) =>
              ref.warm(bookingDayProvider((branchId: branchId, date: d))),
        ),
        if (_view == 'list')
          DashSelect<String>(
            key: const ValueKey('bookings-filter'),
            semanticLabel: t('common.status'),
            minWidth: 128,
            expand: false,
            value: _filter,
            options: [
              for (final f in bookingFilters)
                DashOption(value: f, label: bookingFilterLabel(t, f)),
            ],
            onChanged: (f) => setState(() => _filter = f),
          ),
        DashSegmentedControl<String>(
          key: const ValueKey('bookings-view'),
          value: _view,
          onChanged: (v) => setState(() => _view = v),
          options: [
            DashOption(value: 'list', label: t('bookings.viewList')),
            DashOption(value: 'timeline', label: t('bookings.viewTimeline')),
          ],
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          if (settings != null && !settings.enabled)
            BookingNotice(
              key: const ValueKey('bookings-online-off'),
              icon: 'calendar-clock',
              title: t('bookings.onlineOffTitle'),
              body: Text(
                t('bookings.onlineOffBody'),
                style: DashType.body.copyWith(
                  color: context.madarColors.textSecondary,
                ),
              ),
            ),
          if (needsTable.isNotEmpty)
            BookingNotice(
              key: const ValueKey('bookings-needs-table'),
              icon: 'alert-triangle',
              tone: DashTone.warning,
              title: t(
                'bookings.needsTableTitle',
                args: {'count': needsTable.length},
              ),
              body: Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  for (final b in needsTable)
                    DashButton(
                      key: ValueKey('needs-table-${b.id}'),
                      label:
                          '${ltr(fmt.fmtTime(b.startsAt))} · ${b.guestName} · '
                          '${b.partySize}',
                      variant: DashButtonVariant.outline,
                      size: DashButtonSize.compact,
                      onPressed: () => _openDialog(b),
                      onIntent: () => _warmDialog(b),
                    ),
                ],
              ),
            ),
          if (_view == 'list')
            _BookingsList(
              all: all,
              filter: _filter,
              now: _now,
              listQ: listQ,
              onRetry: () => ref.invalidate(bookingDayProvider(dayKey)),
              onNew: canCreate ? () => _openDialog(null) : null,
              onEdit: _openDialog,
              onEditIntent: _warmDialog,
              onSeat: _seat,
              onComplete: _complete,
              onNoShow: _noShow,
              onCancel: _cancel,
            )
          else
            BookingsTimeline(
              date: _date,
              bookings: [
                for (final b in all)
                  if (isActiveBooking(b.status)) b,
              ],
              tablesQ: tablesQ,
              listQ: listQ,
              window: dayWindow(settings, _date),
              now: _now,
              onOpen: _openDialog,
              onOpenIntent: _warmDialog,
              onRetryTables: () =>
                  ref.invalidate(floorTablesProvider(branchId)),
              onRetryList: () => ref.invalidate(bookingDayProvider(dayKey)),
            ),
        ],
      ),
    );
  }
}

/// The page's frame: a day of one branch; the day has its own stepper here.
Widget _frame(
  Translator t, {
  required Widget child,
  String? description,
  Widget? exportButton,
  Widget? primary,
  List<DashAct> more = const [],
  Widget? figures,
  List<Widget> filters = const [],
}) => DashPageScope(
  branch: true,
  dates: false,
  child: DashListPage(
    title: t('bookings.title'),
    description: description,
    exportButton: exportButton,
    primary: primary,
    more: more,
    figures: figures,
    filters: filters,
    child: child,
  ),
);

/// Previous day · the date · next day · Today (SELL-BKG-005).
class _DayStepper extends ConsumerWidget {
  const _DayStepper({
    required this.date,
    required this.today,
    required this.onDate,
    required this.onDateIntent,
  });

  final String date;
  final String today;
  final ValueChanged<String> onDate;

  /// About to move to that day: warm its list.
  final ValueChanged<String> onDateIntent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        DashIconButton(
          key: const ValueKey('bookings-prev-day'),
          icon: DashIcon.backward(context),
          semanticLabel: t('common.previous'),
          variant: DashButtonVariant.outline,
          onPressed: () => onDate(addBookingDays(date, -1)),
          onIntent: () => onDateIntent(addBookingDays(date, -1)),
        ),
        SizedBox(
          width: BookingMetrics.datePicker,
          child: DashDateField(
            key: const ValueKey('bookings-date'),
            value: dashParseYmd(date),
            today: dashParseYmd(today),
            semanticLabel: t('bookings.date'),
            onChanged: (d) => onDate(dashYmd(d)),
          ),
        ),
        DashIconButton(
          key: const ValueKey('bookings-next-day'),
          icon: DashIcon.forward(context),
          semanticLabel: t('common.next'),
          variant: DashButtonVariant.outline,
          onPressed: () => onDate(addBookingDays(date, 1)),
          onIntent: () => onDateIntent(addBookingDays(date, 1)),
        ),
        if (date != today)
          DashButton(
            key: const ValueKey('bookings-today'),
            label: t('bookings.today'),
            variant: DashButtonVariant.ghost,
            size: DashButtonSize.compact,
            onPressed: () => onDate(today),
            onIntent: () => onDateIntent(today),
          ),
      ],
    );
  }
}

/// The status filter and the day's table (SELL-BKG-010 … 025).
class _BookingsList extends ConsumerWidget {
  const _BookingsList({
    required this.all,
    required this.filter,
    required this.now,
    required this.listQ,
    required this.onRetry,
    required this.onNew,
    required this.onEdit,
    required this.onEditIntent,
    required this.onSeat,
    required this.onComplete,
    required this.onNoShow,
    required this.onCancel,
  });

  final List<BookingView> all;
  final String filter;
  final DateTime now;
  final AsyncValue<List<BookingView>> listQ;
  final VoidCallback onRetry;
  final VoidCallback? onNew;
  final ValueChanged<BookingView> onEdit;

  /// About to open the dialog on that booking (null: a new one).
  final ValueChanged<BookingView?> onEditIntent;
  final ValueChanged<BookingView> onSeat;
  final ValueChanged<BookingView> onComplete;
  final ValueChanged<BookingView> onNoShow;
  final ValueChanged<BookingView> onCancel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final rows = filterBookings(all, filter);
    // The web's `error={listQ.error}`: set once the retries are spent.
    final error = listQ.hasError && !listQ.retrying ? listQ.error : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashDataTable<BookingView>(
          key: const ValueKey('bookings-table'),
          rows: rows,
          rowKey: (b) => b.id,
          loading: listQ.awaitingFirst,
          errorMessage: error == null ? null : sellErrorText(error, t),
          onRetry: onRetry,
          retrying: listQ.isLoading,
          onRowTap: (b) {
            if (isActiveBooking(b.status)) onEdit(b);
          },
          onRowIntent: (b) {
            if (isActiveBooking(b.status)) onEditIntent(b);
          },
          rowSemanticLabel: (b) => b.guestName,
          hideViewOptions: true,
          empty: all.isEmpty
              ? DashEmptyState(
                  icon: 'calendar-clock',
                  title: t('bookings.emptyDay'),
                  description: onNew == null ? null : t('bookings.emptyHint'),
                  action: onNew == null
                      ? null
                      : DashButton(
                          label: t('bookings.new'),
                          icon: 'plus',
                          onPressed: onNew,
                          onIntent: () => onEditIntent(null),
                        ),
                )
              : DashEmptyState(
                  icon: 'calendar-clock',
                  title: t('bookings.emptyFilter'),
                ),
          rowActions: (context, b) => _RowMenu(
            booking: b,
            onEdit: onEdit,
            onEditIntent: onEditIntent,
            onSeat: onSeat,
            onComplete: onComplete,
            onNoShow: onNoShow,
            onCancel: onCancel,
          ),
          columns: [
            DashColumn<BookingView>(
              id: 'time',
              label: t('bookings.time'),
              numeric: true,
              align: DashAlign.start,
              flex: 1,
              minWidth: 120,
              text: (b) => fmt.fmtTime(b.startsAt),
              cell: (context, b) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    fmt.fmtTime(b.startsAt),
                    style: DashType.monoMedium.copyWith(color: c.textPrimary),
                  ),
                  Text(
                    t('bookings.until', args: {'time': fmt.fmtTime(b.endsAt)}),
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
                ],
              ),
            ),
            DashColumn<BookingView>(
              id: 'guest',
              label: t('bookings.guest'),
              phone: DashPhoneRole.title,
              flex: 3,
              minWidth: 240,
              text: (b) => b.guestName,
              cell: (context, b) => BookingGuestCell(booking: b, now: now),
            ),
            DashColumn<BookingView>(
              id: 'party',
              label: t('bookings.party'),
              numeric: true,
              flex: 1,
              minWidth: 80,
              text: (b) => '${b.partySize}',
            ),
            DashColumn<BookingView>(
              id: 'tables',
              label: t('bookings.tables'),
              flex: 2,
              minWidth: 120,
              text: (b) => bookingTablesText(t, b),
              cell: (context, b) => b.needsTable
                  ? DashStatusPill(
                      label: t('bookings.needsTable'),
                      tone: DashTone.warning,
                      small: true,
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MadarClippedText(
                          bookingTablesText(t, b),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: DashType.body.copyWith(color: c.textPrimary),
                        ),
                        if (bookingStory(b).contains(BookingStory.chosen))
                          MadarClippedText(
                            t('bookings.choseTable'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DashType.small.copyWith(
                              color: c.textSecondary,
                            ),
                          ),
                        if ((b.tablesUnconfirmed ?? false) &&
                            b.status == 'confirmed')
                          MadarClippedText(
                            t('bookings.checkPair'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DashType.meta.copyWith(
                              color: DashTone.warning.foreground(c),
                            ),
                          ),
                      ],
                    ),
            ),
            DashColumn<BookingView>(
              id: 'status',
              label: t('common.status'),
              flex: 1,
              minWidth: 120,
              text: (b) => bookingStatusLabel(t, b.status),
              cell: (context, b) => BookingStatusPill(status: b.status),
            ),
          ],
        ),
      ],
    );
  }
}

/// The row's "…" menu (SELL-BKG-016).
class _RowMenu extends ConsumerWidget {
  const _RowMenu({
    required this.booking,
    required this.onEdit,
    required this.onEditIntent,
    required this.onSeat,
    required this.onComplete,
    required this.onNoShow,
    required this.onCancel,
  });

  final BookingView booking;
  final ValueChanged<BookingView> onEdit;
  final ValueChanged<BookingView?> onEditIntent;
  final ValueChanged<BookingView> onSeat;
  final ValueChanged<BookingView> onComplete;
  final ValueChanged<BookingView> onNoShow;
  final ValueChanged<BookingView> onCancel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final b = booking;
    final active = isActiveBooking(b.status);
    return DashRowMenu(
      key: ValueKey('booking-actions-${b.id}'),
      name: b.guestName,
      acts: [
        if (active)
          DashAct(
            label: t('common.edit'),
            icon: 'pencil',
            run: () => onEdit(b),
            onIntent: () => onEditIntent(b),
          ),
        if (b.status == 'confirmed')
          DashAct(
            label: t('bookings.seat'),
            icon: 'armchair',
            run: () => onSeat(b),
          ),
        if (b.status == 'seated')
          DashAct(
            label: t('bookings.complete'),
            icon: 'check',
            run: () => onComplete(b),
          ),
        if (b.status == 'confirmed')
          DashAct(
            label: t('bookings.noShow'),
            icon: 'user-x',
            run: () => onNoShow(b),
          ),
        if (active)
          DashAct(
            label: t('bookings.cancelBooking'),
            icon: 'x-circle',
            danger: true,
            run: () => onCancel(b),
          ),
      ],
    );
  }
}

/// The Guest cell (SELL-BKG-012): the name as a customer link, Online, Late
/// or Due, and the phone with the notes under it.
class BookingGuestCell extends ConsumerWidget {
  const BookingGuestCell({required this.booking, required this.now, super.key});

  final BookingView booking;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final b = booking;
    final muted = DashType.small.copyWith(color: c.textSecondary);
    final notes = b.notes;
    final fmt = ref.watch(formatProvider);
    final story = bookingStory(b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: Space.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            CustomerLink(
              name: b.guestName,
              customerId: b.customerId,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            if (b.source == 'public')
              DashBadge(t('bookings.online'), outline: true),
            if (story.contains(BookingStory.here))
              DashStatusPill(
                label: t('bookings.here'),
                tone: DashTone.success,
                small: true,
              ),
            if (story.contains(BookingStory.onTheWay))
              DashStatusPill(
                label: switch (b.expectedAt) {
                  final due? => t(
                    'bookings.onTheWayAbout',
                    args: {'time': fmt.fmtTime(due)},
                  ),
                  null => t('bookings.onTheWay'),
                },
                tone: DashTone.success,
                small: true,
              ),
            if (story.contains(BookingStory.cameAfterAll))
              DashStatusPill(label: t('bookings.cameAfterAll'), small: true),
            if (isLateBooking(b, now))
              DashStatusPill(
                label: t('bookings.late'),
                tone: DashTone.warning,
                small: true,
              )
            else if (b.arrivedAt == null && isHeldBooking(b, now))
              DashStatusPill(
                label: t('bookings.dueNow'),
                tone: DashTone.warning,
                icon: 'calendar-clock',
                small: true,
              ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            DashIcon('phone', size: IconSize.xs - 2, color: c.textSecondary),
            Text(
              formatPhoneDisplay(b.guestPhone),
              textDirection: TextDirection.ltr,
              style: DashType.mono.copyWith(
                fontSize: DashType.small.fontSize,
                color: c.textSecondary,
              ),
            ),
            if (notes != null && notes.isNotEmpty)
              Flexible(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: Space.xs),
                  child: Tooltip(
                    message: notes,
                    child: MadarClippedText(
                      '· $notes',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
