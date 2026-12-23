/// The people list (the web's `features/customers/customers-list.tsx`,
/// customers source): server search, "Came from", "Members only", the
/// load-more window, the export, the platform's wallet inspector, and the
/// sheet a row opens (SELL-CUS-004 … SELL-CUS-021).
library;

import 'dart:math' as math;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/phone.dart';
import '../shared/customer_link.dart' show customerPath;
import 'customer_dialog.dart';
import 'customers_data.dart';
import 'people_widgets.dart';
import '../shared/error_text.dart';

class CustomersList extends ConsumerStatefulWidget {
  const CustomersList({super.key});

  @override
  ConsumerState<CustomersList> createState() => _CustomersListState();
}

class _CustomersListState extends ConsumerState<CustomersList>
    with DashRememberedState {
  String _q = '';
  bool _onlyMembers = false;
  String? _source;
  int _page = 0;
  bool _exporting = false;

  /// The last window that arrived: shown while a new one loads
  /// (`placeholderData: keepPreviousData`).
  List<Customer>? _previous;

  // ── memory: the search, filters and the page come back
  // with the page (`DashRememberedState`). ──

  @override
  String get memoryKey => 'sell.customers';

  @override
  Map<String, Object?> get rememberedValues => {
    'q': _q,
    'onlyMembers': _onlyMembers,
    'source': _source,
    'page': _page,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _q = m.getOr('q', '');
    _onlyMembers = m.getOr('onlyMembers', false);
    final source = m.string('source');
    _source = isCustomerSource(source) ? source : null;
    _page = math.max(0, m.getOr('page', 0));
  }

  bool get _filtered => _q.isNotEmpty || _onlyMembers || _source != null;

  CustomersQuery get _key => _keyAt(_onlyMembers, _source, _page);

  /// The read a filter or a page change makes (a new filter starts at page
  /// 1): what their intent warms. [page] is 0-based.
  CustomersQuery _keyAt(bool onlyMembers, String? source, int page) =>
      customersPageKey(
        q: _q,
        member: onlyMembers ? true : null,
        source: source,
        pageIndex: page,
        size: ref.read(pageSizeProvider),
      );

  void _warmList(CustomersQuery key) => ref.warm(customersListProvider(key));

  void _open(String id) => GoRouter.of(context).go(customerPath(id));

  /// A new search or filter starts at page 1.
  void _reset(VoidCallback change) => setState(() {
    change();
    _page = 0;
  });

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final access = ref.watch(peopleAccessProvider);
    final c = context.madarColors;

    final program = access.canReadProgram
        ? ref.watch(loyaltySettingsProvider(null)).value
        : null;
    final mode = program == null ? null : loyaltyModeOf(program);
    final showBalance = mode != null && program?.enabled == true;

    // The endpoint counts nothing: a page is asked for with one row more,
    // which says whether a next page exists.
    final size = ref.watch(pageSizeProvider);
    final list = ref.watch(customersListProvider(_key));
    final data = list.value;
    if (data != null) _previous = data;
    // Failed with nothing for this window: the error (and its Retry) stays
    // up while the retry runs; never the empty state, never old rows.
    final failed = list.failedFirst;
    final shownData = failed ? null : data ?? _previous;
    final cut = DashPaging.cut(shownData, size);
    final rows = [for (final r in cut.rows) PersonRow(customer: r, mode: mode)];
    final loading = shownData == null && !failed;
    final error = failed ? sellErrorText(list.error, t) : null;

    Widget dash() => const MutedDash();
    // In the word the card counts by ("5 items"), as on Members.
    final unit = watchStampUnit(ref);
    String held(int n) =>
        '${fmt.fmtNumber(n)} ${heldLabel(t, mode ?? 'points', unit, n)}';
    final columns = <DashColumn<PersonRow>>[
      DashColumn(
        id: 'name',
        label: t('customers.name'),
        phone: DashPhoneRole.title,
        flex: 2,
        // A name and its Member pill, uncut, before the table scrolls.
        minWidth: 220,
        text: (r) => r.name,
        cell: (context, r) => Row(
          spacing: Space.sm,
          children: [
            Flexible(
              child: MadarClippedText(
                r.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: dashTextDirectionOf(r.name),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
            ),
            if (r.isMember) const MemberPill(),
          ],
        ),
      ),
      DashColumn(
        id: 'phone',
        label: t('customers.phone'),
        minWidth: 164,
        text: (r) => formatPhoneDisplay(r.phone),
        cell: (context, r) {
          final p = r.phone;
          return p == null || p.isEmpty ? dash() : PhoneText(p);
        },
      ),
      if (showBalance)
        DashColumn(
          id: 'balance',
          label: t('loyalty.balance'),
          numeric: true,
          minWidth: 110,
          text: (r) => r.balance == null ? '—' : held(r.balance!),
          cell: (context, r) => r.balance == null
              ? dash()
              : Text(
                  dashFigure(held(r.balance!)),
                  style: DashType.mono.copyWith(color: c.textPrimary),
                ),
        ),
      DashColumn(
        id: 'source',
        label: t('customers.source.label'),
        phone: DashPhoneRole.hidden,
        minWidth: 120,
        text: (r) => isCustomerSource(r.customer.source)
            ? t('customers.source.${r.customer.source}')
            : '—',
        cell: (context, r) => isCustomerSource(r.customer.source)
            ? Text(
                t('customers.source.${r.customer.source}'),
                style: DashType.body.copyWith(color: c.textSecondary),
              )
            : dash(),
      ),
      DashColumn(
        id: 'orders',
        label: t('customers.orders'),
        numeric: true,
        minWidth: 90,
        text: (r) => fmt.fmtNumber(r.customer.ordersCount),
      ),
      DashColumn(
        id: 'spent',
        label: t('customers.totalSpent'),
        numeric: true,
        minWidth: 130,
        text: (r) => fmt.fmtMoney(r.customer.totalSpent),
      ),
      DashColumn(
        id: 'lastVisit',
        label: t('customers.lastVisit'),
        numeric: true,
        minWidth: 120,
        text: (r) => r.customer.lastOrderAt == null
            ? '—'
            : fmt.fmtDate(r.customer.lastOrderAt),
        cell: (context, r) => r.customer.lastOrderAt == null
            ? dash()
            : Text(
                dashFigure(fmt.fmtDate(r.customer.lastOrderAt)),
                maxLines: 1,
                softWrap: false,
              ),
      ),
    ];

    return DashPageScope(
      // The business's customers, whichever branch they came to.
      branch: false,
      dates: false,
      child: DashListPage(
        title: t('customers.title'),
        description: t('customers.subtitle'),
        exportButton: DashExportButton(
          loading: _exporting,
          enabled: rows.isNotEmpty && !_exporting,
          onExport: (_) => _export(mode: mode, showBalance: showBalance),
        ),
        primary: access.canCreate
            ? DashButton(
                key: const ValueKey('customer-add'),
                label: t('customers.add'),
                icon: 'plus',
                onPressed: () => showCustomerDialog(
                  context,
                  onSaved: (d) => _open(d.customer.id),
                ),
              )
            : null,
        search: DashSearch(
          value: _q,
          placeholder: t('customers.searchPlaceholder'),
          onChange: (v) => _reset(() => _q = v.trim()),
        ),
        filters: [
          DashFilterSelect<String>(
            label: t('customers.source.label'),
            allLabel: t('customers.source.all'),
            // `w-full sm:w-44`: the whole line below 640.
            minWidth: MediaQuery.sizeOf(context).width < DashBreakpoints.sm
                ? double.infinity
                : 176,
            options: [
              for (final s in customerSources)
                DashOption(value: s, label: t('customers.source.$s')),
            ],
            value: _source,
            onChanged: (v) => _reset(() => _source = v),
            onOptionIntent: (v) => _warmList(_keyAt(_onlyMembers, v, 0)),
          ),
          _MembersOnlySwitch(
            value: _onlyMembers,
            label: t('customers.membersOnly'),
            onChanged: (v) => _reset(() => _onlyMembers = v),
            onIntent: () => _warmList(_keyAt(!_onlyMembers, _source, 0)),
          ),
          if (_filtered)
            DashButton(
              key: const ValueKey('customers-clear-filters'),
              label: t('common.clearFilters'),
              icon: 'x',
              variant: DashButtonVariant.ghost,
              onPressed: () => _reset(() {
                _q = '';
                _source = null;
                _onlyMembers = false;
              }),
            ),
        ],
        child: DashDataTable<PersonRow>(
          columns: columns,
          rows: rows,
          rowKey: (r) => r.id,
          loading: loading,
          errorMessage: error,
          onRetry: () => ref.invalidate(customersListProvider(_key)),
          retrying: list.isLoading,
          onRowTap: (r) => _open(r.id),
          rowTo: (r) => customerPath(r.id),
          hideViewOptions: true,
          rowSemanticLabel: (r) => r.name,
          pageIndex: _page,
          hasMore: cut.hasMore,
          onPageChanged: (p) => setState(() => _page = p),
          onPageIntent: (p) => _warmList(_keyAt(_onlyMembers, _source, p)),
          empty: DashEmptyState(
            icon: 'users',
            title: _filtered
                ? t('customers.emptySearch')
                : t('customers.empty'),
            description: _filtered
                ? t('customers.emptySearchHint')
                : t('customers.emptyHint'),
          ),
        ),
      ),
    );
  }

  /// The file walks the same endpoint under the same search and filters,
  /// from the top — never the window on screen (SELL-CUS-019/020).
  Future<void> _export({
    required String? mode,
    required bool showBalance,
  }) async {
    final t = ref.read(tProvider);
    final transport = ref.read(transportProvider);
    final exporter = ref.read(exporterProvider);
    final key = _key;
    final unit = ref.read(peopleAccessProvider).canReadProgram
        ? ref.read(loyaltyTracksProvider).value?.stampUnit
        : null;
    setState(() => _exporting = true);
    try {
      final api = apiWithHeaders(transport, exportRequestHeaders);
      // Walked in an order no activity changes (`sort: created`) by a keyset
      // cursor, each id once, then put back in the list's order (latest
      // activity first): a customer who ordered or left mid-walk used to be
      // written twice or push another out of the file (sweep FDASH-U4,
      // review F6).
      final people = await fetchAllByCursor<Customer>(
        run: ref.read(exportRunProvider.notifier),
        idOf: (c) => c.id,
        cursorOf: customerCursor,
        (after, offset, limit) async => ExportPage(
          await api.customers.listCustomers(
            q: key.q.isEmpty ? null : key.q,
            member: key.member,
            source: key.source,
            sort: 'created',
            after: after,
            offset: offset,
            limit: limit,
          ),
        ),
      );
      people.sort((a, b) {
        final byActivity = (b.lastOrderAt ?? b.createdAt).compareTo(
          a.lastOrderAt ?? a.createdAt,
        );
        return byActivity != 0 ? byActivity : a.id.compareTo(b.id);
      });
      final rows = [for (final p in people) PersonRow(customer: p, mode: mode)];
      String yesNo(bool v) => v ? t('common.yes') : t('common.no');
      final columns = <ExcelColumn<PersonRow>>[
        ExcelColumn(
          header: t('customers.name'),
          accessor: (r) => r.name,
          type: ExcelColumnType.text,
          width: 26,
        ),
        ExcelColumn(
          header: t('customers.phone'),
          accessor: (r) => formatPhoneDisplay(r.phone),
          type: ExcelColumnType.text,
          width: 20,
        ),
        ExcelColumn(
          header: t('customers.member'),
          accessor: (r) => yesNo(r.isMember),
          type: ExcelColumnType.text,
          width: 10,
        ),
        if (showBalance && mode != null) ...[
          ExcelColumn(
            header: t('loyalty.balance'),
            accessor: (r) => r.balance,
            type: ExcelColumnType.integer,
            width: 12,
          ),
          ExcelColumn(
            header: t('loyalty.balanceUnit'),
            accessor: (r) => r.balance != null ? heldLabel(t, mode, unit) : '',
            type: ExcelColumnType.text,
            width: 12,
          ),
        ],
        ExcelColumn(
          header: t('customers.source.label'),
          accessor: (r) => isCustomerSource(r.customer.source)
              ? t('customers.source.${r.customer.source}')
              : '',
          type: ExcelColumnType.text,
          width: 16,
        ),
        ExcelColumn(
          header: t('customers.orders'),
          accessor: (r) => r.customer.ordersCount,
          type: ExcelColumnType.integer,
          width: 10,
        ),
        ExcelColumn(
          header: t('customers.totalSpent'),
          accessor: (r) => r.customer.totalSpent,
          type: ExcelColumnType.money,
          width: 16,
        ),
        ExcelColumn(
          header: t('customers.lastVisit'),
          accessor: (r) => r.customer.lastOrderAt,
          type: ExcelColumnType.date,
          width: 16,
        ),
      ];
      final title = t('customers.title');
      // `useExportLogo`: the brand the shell already holds, no extra read
      // (an export-header read would spend the export budget).
      final brand = ref.read(publicBrandProvider).value;
      final logo = exportLogoUrl(brand);
      if (!mounted) return;
      await runExcelExport(
        context,
        exporter,
        t,
        ExcelConfig(
          filename: 'Madar-Customers',
          logoUrl: logo,
          sheets: [
            ExcelSheet<PersonRow>(
              name: title,
              title: title,
              subtitle: key.q.isEmpty ? null : key.q,
              rows: rows,
              columns: columns,
            ),
          ],
        ),
      );
    } on ExportCancelled catch (e) {
      if (mounted) DashToast.info(context, e.message(t));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, sellErrorText(e, t));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }
}

/// `exportFile`'s toasts around the exporter: "Nothing to export" for no
/// rows; otherwise a loading toast that becomes "Exported N rows" or
/// "Export failed".
Future<void> runExcelExport(
  BuildContext context,
  DashExporter exporter,
  Translator t,
  ExcelConfig config, [
  DashExportPick pick = const DashExportPick(),
]) async {
  if (config.sheets.every((s) => s.size == 0)) {
    DashToast.error(context, const ExportNothing().message(t));
    return;
  }
  final toast = DashToast.loading(context, t('excel.generating'));
  final outcome = await exporter.exportFile(config, pick);
  // The loading toast becomes the outcome, which then expires as any other.
  toast.update(
    outcome is ExportDone ? DashToastKind.success : DashToastKind.error,
    outcome.message(t),
  );
}

/// "Members only" (`Switch` + `Label`): the whole row toggles.
class _MembersOnlySwitch extends StatelessWidget {
  const _MembersOnlySwitch({
    required this.value,
    required this.label,
    required this.onChanged,
    required this.onIntent,
  });

  final bool value;
  final String label;
  final ValueChanged<bool> onChanged;
  final VoidCallback onIntent;

  @override
  Widget build(BuildContext context) => DashPressable(
    onTap: () => onChanged(!value),
    onIntent: onIntent,
    isButton: false,
    checked: value,
    semanticLabel: label,
    excludeChildSemantics: true,
    pressScale: false,
    builder: (context, s) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IgnorePointer(
          child: DashSwitch(
            value: value,
            onChanged: onChanged,
            semanticLabel: label,
          ),
        ),
        Text(
          label,
          style: DashType.body.copyWith(color: context.madarColors.textPrimary),
        ),
      ],
    ),
  );
}

/// The keyset cursor of a customer row for `GET /customers?sort=created&after=`.
String customerCursor(Customer c) =>
    '${c.createdAt.toUtc().toIso8601String()},${c.id}';
