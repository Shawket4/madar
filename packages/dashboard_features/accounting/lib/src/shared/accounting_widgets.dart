/// What every accounting page shares: the page frame that resolves the org
/// and its books (no org, loading, not set up yet, or the page's own view),
/// the "books posted through" line, money figures, and the statements' table.
library;

import 'package:dashboard_api/dashboard_api.dart' show AccountingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'accounting_data.dart';
import 'accounting_format.dart';

/// What a page puts in the frame once the books are set up.
typedef AccountingView = ({Widget body, List<Widget> actions, Widget? tabs});

/// The frame of an accounting page: its title, then, by where the org
/// stands, the "pick an organization" page, a loading or failed read of the
/// settings, the "books not set up" state with a button to Settings, or the
/// page's own [view].
class AccountingPage extends ConsumerWidget {
  const AccountingPage({required this.title, required this.view, super.key});

  final String title;
  final AccountingView Function(
    BuildContext context,
    WidgetRef ref,
    String orgId,
    AccountingSettings settings,
  )
  view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(currentScopeProvider.select((s) => s.orgId));
    if (orgId == null) {
      return DashPageScaffold(
        title: title,
        body: DashEmptyState(
          key: const ValueKey('accounting-no-org'),
          icon: 'landmark',
          title: t.a(
            'accounting.common.pickOrg',
            'Select an organization to see its books',
          ),
        ),
      );
    }
    final async = ref.watch(accountingSettingsProvider(orgId));
    final settings = async.value;
    if (settings == null) {
      return DashPageScaffold(
        title: title,
        body: async.hasError && !async.isLoading
            ? DashErrorState(
                message: errorMessage(async.error, t),
                onRetry: () =>
                    ref.invalidate(accountingSettingsProvider(orgId)),
                retrying: async.isLoading,
              )
            : const _PageSkeleton(),
      );
    }
    if (!settings.setUp) {
      return DashPageScaffold(title: title, body: const NotSetUpState());
    }
    final v = view(context, ref, orgId, settings);
    return DashPageScaffold(
      title: title,
      actions: v.actions,
      tabs: v.tabs,
      body: v.body,
    );
  }
}

class _PageSkeleton extends StatelessWidget {
  const _PageSkeleton();

  @override
  Widget build(BuildContext context) => const DashCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.md,
      children: [
        DashSkeleton(width: Space.xxl * 4),
        DashSkeleton(width: Space.xxl * 6),
        DashSkeleton(width: Space.xxl * 5),
      ],
    ),
  );
}

/// The books have no start date yet: say so and link to the settings page
/// (to someone who may set them up).
class NotSetUpState extends ConsumerWidget {
  const NotSetUpState({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final canSetUp = ref.watch(authzProvider).can(Cap.accountingSettingsEdit);
    return DashEmptyState(
      key: const ValueKey('accounting-not-set-up'),
      icon: 'landmark',
      title: t.a('accounting.common.notSetUp', 'The books are not set up yet.'),
      description: t.a(
        'accounting.common.notSetUpBody',
        'Choose the date the books start from in Settings › Accounting. Documents from that date on are posted automatically.',
      ),
      action: canSetUp
          ? DashButton(
              key: const ValueKey('accounting-go-settings'),
              label: t.a(
                'accounting.common.goToSettings',
                'Open accounting settings',
              ),
              to: '/settings/accounting',
              variant: DashButtonVariant.outline,
              onPressed: () => context.go('/settings/accounting'),
            )
          : null,
    );
  }
}

/// "Books posted through 7 Oct 2026", or "Nothing is posted yet".
class PostedThroughLine extends ConsumerWidget {
  const PostedThroughLine(this.through, {super.key});

  final String? through;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final d = through;
    return Text(
      key: const ValueKey('posted-through'),
      d == null
          ? t.a('accounting.common.nothingPosted', 'Nothing is posted yet.')
          : t.a(
              'accounting.common.postedThrough',
              'Books posted through {{date}}',
              args: {'date': f.fmtDate(d)},
            ),
      style: DashType.small.copyWith(color: context.madarColors.textSecondary),
    );
  }
}

/// A figure as a table shows it: tabular, one line, left to right.
class FigureText extends StatelessWidget {
  const FigureText(this.text, {this.color, this.bold = false, super.key});

  final String text;
  final Color? color;
  final bool bold;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    softWrap: false,
    textDirection: TextDirection.ltr,
    style: DashType.body.copyWith(
      color: color ?? context.madarColors.textPrimary,
      fontWeight: bold ? FontWeight.w600 : null,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}

/// Money in piastres; with [dashZero] a zero reads as a dash (a column of
/// mostly empty sides).
class MoneyFigure extends ConsumerWidget {
  const MoneyFigure(
    this.piastres, {
    this.dashZero = false,
    this.bold = false,
    super.key,
  });

  final int? piastres;
  final bool dashZero;
  final bool bold;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(formatProvider);
    final v = piastres;
    final c = context.madarColors;
    if (v == null || (dashZero && v == 0)) {
      return FigureText('—', color: c.textSecondary, bold: bold);
    }
    return FigureText(
      f.fmtMoney(v),
      color: v < 0 ? c.danger : null,
      bold: bold,
    );
  }
}

/// A status as a pill.
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, this.tone, {super.key});

  final String label;
  final DashTone tone;

  @override
  Widget build(BuildContext context) =>
      DashStatusPill(label: label, tone: tone, small: true);
}

// ── The statements' table ──────────────────────────────────────────────────

/// How a [FigRow] draws.
enum FigStyle { normal, heading, subtotal, total }

/// One cell: its words, and whether it is a negative figure (drawn in the
/// danger colour).
@immutable
class FigCell {
  const FigCell(this.text, {this.negative = false, this.muted = false});

  final String text;
  final bool negative;
  final bool muted;
}

/// One row of a [FigureTable]: its first cell is the label, the others
/// figures.
@immutable
class FigRow {
  const FigRow(
    this.cells, {
    this.style = FigStyle.normal,
    this.indent = false,
    this.onTap,
    this.rowKey,
  });

  final List<FigCell> cells;
  final FigStyle style;
  final bool indent;
  final VoidCallback? onTap;
  final Key? rowKey;
}

/// A statement as a table: a label column and figure columns, section
/// headings, subtotal and total rows. It scrolls sideways when narrower than
/// [minWidth].
class FigureTable extends StatelessWidget {
  const FigureTable({
    required this.headers,
    required this.rows,
    this.minWidth = 560,
    super.key,
  });

  /// The header cells: the label's, then one per figure column.
  final List<String> headers;
  final List<FigRow> rows;
  final double minWidth;

  static const double _rowHeight = 44;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    Widget cell(int i, FigCell cell, FigStyle style, {bool indent = false}) {
      final bold = style == FigStyle.subtotal || style == FigStyle.total;
      final color = cell.negative
          ? c.danger
          : (cell.muted ? c.textSecondary : c.textPrimary);
      if (i == 0) {
        return Expanded(
          flex: 3,
          child: Padding(
            padding: EdgeInsetsDirectional.only(
              start: indent ? Space.lg : 0,
              end: Space.sm,
            ),
            child: MadarClippedText(
              cell.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  (style == FigStyle.heading
                          ? DashType.sectionTitle
                          : DashType.body)
                      .copyWith(
                        color: style == FigStyle.heading
                            ? c.textPrimary
                            : color,
                        fontWeight: bold ? FontWeight.w600 : null,
                      ),
            ),
          ),
        );
      }
      return Expanded(
        flex: 2,
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FigureText(cell.text, color: color, bold: bold),
        ),
      );
    }

    Widget line(FigRow r) {
      final bold = r.style == FigStyle.subtotal || r.style == FigStyle.total;
      final body = Container(
        height: _rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: Space.md),
        decoration: BoxDecoration(
          color: r.style == FigStyle.total ? c.surfaceAlt : null,
          border: Border(
            bottom: BorderSide(color: c.borderLight),
            top: bold ? BorderSide(color: c.border) : BorderSide.none,
          ),
        ),
        child: Row(
          children: [
            for (final (i, x) in r.cells.indexed)
              cell(i, x, r.style, indent: r.indent),
          ],
        ),
      );
      return KeyedSubtree(
        key: r.rowKey,
        child: r.onTap == null ? body : InkWell(onTap: r.onTap, child: body),
      );
    }

    final header = Container(
      height: _rowHeight,
      padding: const EdgeInsets.symmetric(horizontal: Space.md),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          for (final (i, h) in headers.indexed)
            Expanded(
              flex: i == 0 ? 3 : 2,
              child: Align(
                alignment: i == 0
                    ? AlignmentDirectional.centerStart
                    : AlignmentDirectional.centerEnd,
                child: MadarClippedText(
                  h,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashType.small.copyWith(
                    color: c.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return DashCard(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth < minWidth ? minWidth : box.maxWidth;
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: w,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [header, for (final r in rows) line(r)],
              ),
            ),
          );
        },
      ),
    );
  }
}
