/// Journal, Not posted (web `unposted-tab.tsx`): the documents the poster
/// could not book, why, and "Post again".
library;

import 'package:dashboard_api/dashboard_api.dart'
    show MappingRow, PostNowRequest, UnpostedDocument;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/accounting_data.dart';
import '../shared/accounting_format.dart';
import '../shared/accounting_widgets.dart';
import '../shared/page_parts.dart';

/// `GET /accounting/orgs/{org_id}/unposted` (listUnpostedDocuments).
final unpostedDocumentsProvider = FutureProvider.autoDispose
    .family<List<UnpostedDocument>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/$orgId/unposted'));
      return ref
          .watch(apiProvider)
          .accounting
          .listUnpostedDocuments(orgId: orgId);
    });

/// The account mapping, for the names of what is not mapped.
final _mappingProvider = FutureProvider.autoDispose
    .family<List<MappingRow>, String>((ref, orgId) async {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/$orgId/mapping'));
      final m = await ref
          .watch(apiProvider)
          .accounting
          .getAccountMapping(orgId: orgId);
      return m.rows;
    });

/// The document being posted again; [postingAll] for all of them.
final postingProvider = cellProvider<String?>(null);
const String postingAll = '*';

/// The role and ref a missing-mapping refusal is about, if it says.
({String role, String ref})? missingTarget(UnpostedDocument d) {
  if (d.reasonCode != 'ACC_MAPPING_MISSING') return null;
  final role = d.reasonVars['role'];
  final ref = d.reasonVars['ref'];
  return role is String ? (role: role, ref: ref is String ? ref : '') : null;
}

/// The reason in words. A missing mapping names which role (and which
/// method, branch...) is unmapped.
String unpostedReason(
  Translator t,
  UnpostedDocument d,
  List<MappingRow> mapping,
) {
  String roleWords(String role) => t.a('accounting.roles.$role', role);
  final target = missingTarget(d);
  if (target != null) {
    final (:role, :ref) = target;
    final label = mapping
        .where((m) => m.role.value == role && (m.ref ?? '') == ref)
        .firstOrNull
        ?.refLabel;
    final words = (label ?? '').isEmpty ? ref : label!;
    final what = switch (role) {
      _ when ref.isEmpty => '',
      'payout' => t.a('tills.payoutType.$ref', words),
      'pay_method' => t.a('accounting.payMethods.$ref', words),
      _ => words,
    };
    return t.a(
      'accounting.unposted.mappingMissing',
      'No account is mapped for {{what}}.',
      args: {
        'what': [roleWords(role), if (what.isNotEmpty) what].join(' · '),
      },
    );
  }
  final role = d.reasonVars['role'];
  return t.a(
    'errors.codes.${d.reasonCode}',
    d.reasonCode,
    args: {...d.reasonVars, if (role is String) 'role': roleWords(role)},
  );
}

/// Where a missing mapping is fixed: Settings, Accounting, on that row.
Map<String, String> mappingQuery(({String role, String ref}) target) => {
  'tab': 'mapping',
  'role': target.role,
  if (target.ref.isNotEmpty) 'ref': target.ref,
};

/// Posts [ids] again (null: every document), and says what came of it.
Future<void> _run(
  BuildContext context,
  WidgetRef ref,
  String orgId,
  List<String>? ids,
) async {
  final t = ref.read(tProvider);
  final f = ref.read(formatProvider);
  final busy = ref.read(postingProvider.notifier)
    ..set(ids?.first ?? postingAll);
  try {
    final r = await ref
        .read(apiProvider)
        .accounting
        .runAccountingPoster(
          orgId: orgId,
          body: PostNowRequest(sourceIds: ids),
        );
    if (!context.mounted) return;
    invalidateAccounting(ref);
    DashToast.success(
      context,
      t.a(
        'accounting.settings.postResult',
        '{{posted}} entries posted, {{unposted}} not posted.',
        args: {
          'posted': f.fmtNumber(r.entriesPosted),
          'unposted': f.fmtNumber(r.unposted),
        },
      ),
    );
  } on Object catch (e) {
    if (context.mounted) DashToast.error(context, errorMessage(e, t));
  } finally {
    if (context.mounted) busy.set(null);
  }
}

/// What the tab puts in the page's frame.
AccountingView unpostedView(BuildContext context, WidgetRef ref, String orgId) {
  final t = ref.watch(tProvider);
  final f = ref.watch(formatProvider);
  final read = ref.watch(unpostedDocumentsProvider(orgId));
  final docs = read.value ?? const <UnpostedDocument>[];
  final mapping = ref.watch(_mappingProvider(orgId)).value ?? const [];
  final busy = ref.watch(postingProvider);
  return AccountingView(
    scoped: false,
    description: t.a(
      'accounting.unposted.desc',
      'The business documents stand. They are booked as soon as the reason is fixed and they are posted again.',
    ),
    primary: docs.isEmpty
        ? null
        : DashButton(
            key: const ValueKey('unposted-post-all'),
            label: t.a('accounting.unposted.postAll', 'Post all again'),
            loading: busy == postingAll,
            onPressed: busy != null
                ? null
                : () => _run(context, ref, orgId, null),
          ),
    child: DashDataTable<UnpostedDocument>(
      key: const ValueKey('unposted-table'),
      rows: docs,
      rowKey: (d) => d.sourceId,
      loading: read.awaitingFirst,
      errorMessage: read.hasError && !read.isLoading
          ? errorMessage(read.error, t)
          : null,
      onRetry: () => ref.invalidate(unpostedDocumentsProvider(orgId)),
      retrying: read.isLoading,
      rowActionsWidth: Space.xxl * 4,
      rowActions: (context, d) => DashButton(
        key: ValueKey('unposted-post-${d.sourceId}'),
        label: t.a('accounting.unposted.postAgain', 'Post again'),
        variant: DashButtonVariant.outline,
        size: DashButtonSize.compact,
        loading: busy == d.sourceId,
        onPressed: busy != null
            ? null
            : () => _run(context, ref, orgId, [d.sourceId]),
      ),
      columns: [
        DashColumn(
          id: 'ref',
          label: t.a('accounting.common.reference', 'Reference'),
          text: (d) => d.sourceRef,
          phone: DashPhoneRole.title,
          minWidth: Space.xxl * 4,
        ),
        DashColumn(
          id: 'source',
          label: t.a('accounting.common.source', 'Source'),
          text: (d) => sourceLabel(t, d.sourceType),
          minWidth: Space.xxl * 6,
        ),
        DashColumn(
          id: 'branch',
          label: t.a('accounting.common.branch', 'Branch'),
          text: (d) => d.branchName ?? '—',
          minWidth: Space.xxl * 3,
        ),
        DashColumn(
          id: 'date',
          label: t.a('accounting.common.date', 'Date'),
          text: (d) => d.businessDate == null ? '—' : f.fmtDate(d.businessDate),
          sortValue: (d) => d.businessDate ?? '',
          minWidth: Space.xxl * 3 + Space.lg,
        ),
        DashColumn(
          id: 'reason',
          label: t.a('accounting.unposted.reason', 'Reason'),
          text: (d) => unpostedReason(t, d, mapping),
          cell: (context, d) => _Reason(
            words: unpostedReason(t, d, mapping),
            target: missingTarget(d),
          ),
          minWidth: Space.xxl * 9,
        ),
        DashColumn(
          id: 'tried',
          label: t.a('accounting.unposted.lastTried', 'Last tried'),
          text: (d) =>
              '${f.fmtDateTime(d.lastCheckedAt)} (${f.fmtNumber(d.attempts)})',
          sortValue: (d) => d.lastCheckedAt.millisecondsSinceEpoch,
          minWidth: Space.xxl * 8,
        ),
      ],
      empty: DashEmptyState(
        key: const ValueKey('unposted-empty'),
        icon: 'check-check',
        title: t.a('accounting.unposted.none', 'Everything is posted.'),
        description: t.a(
          'accounting.unposted.noneDesc',
          'Documents the books could not post would be listed here.',
        ),
      ),
    ),
  );
}

class _Reason extends ConsumerWidget {
  const _Reason({required this.words, required this.target});

  final String words;
  final ({String role, String ref})? target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final to = target;
    return Wrap(
      spacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          words,
          style: DashType.body.copyWith(color: context.madarColors.textPrimary),
        ),
        if (to != null)
          DashButton(
            key: const ValueKey('unposted-open-mapping'),
            label: t.a('accounting.unposted.openMapping', 'Open the mapping'),
            variant: DashButtonVariant.link,
            size: DashButtonSize.compact,
            onPressed: () => context.go(
              context.scopedTo('/settings/accounting', mappingQuery(to)),
            ),
          ),
      ],
    );
  }
}
