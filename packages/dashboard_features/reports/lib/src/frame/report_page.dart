/// The one frame every report stands in (the web's `frame/report-page.tsx`):
/// its title, the branch and dates in words, Export, one row of tabs, then
/// the open tab.
///
/// A tab names its own file with [ReportExport], wherever it builds: the
/// button stands in the page's header, in the same place on every report.
library;

import 'dart:async';

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../tabs.dart';

/// What decides the tabs, for this person in this shop.
final reportAccessProvider = Provider<ReportAccess>((ref) {
  final authz = ref.watch(authzProvider);
  return (
    can: authz.can,
    modules: ref.watch(orgModulesProvider).modules,
    features: ref.watch(planFeaturesProvider),
  );
});

/// A report's state in its address: the open tab and each tab's own filters,
/// so a link opens them and they come back with the page
/// (`DashRoute.rememberQuery`).
class ReportQuery {
  const ReportQuery(this.uri);

  final Uri uri;

  String? operator [](String key) {
    final v = uri.queryParameters[key];
    return v == null || v.isEmpty ? null : v;
  }

  /// The value when it is one of [known], else null.
  String? oneOf(String key, Iterable<String> known) {
    final v = this[key];
    return known.contains(v) ? v : null;
  }

  /// The address with [patch] over it; null or '' takes a key away.
  void set(BuildContext context, Map<String, String?> patch) {
    final q = {...uri.queryParameters};
    for (final MapEntry(:key, :value) in patch.entries) {
      if (value == null || value.isEmpty) {
        q.remove(key);
      } else {
        q[key] = value;
      }
    }
    GoRouter.of(context).go(
      Uri(path: uri.path, queryParameters: q.isEmpty ? null : q).toString(),
    );
  }
}

/// The period in words: "01 Dec 2026 to 22 Dec 2026", or the one day.
String periodWords(Translator t, DashFormat f, String from, String to) {
  final (a, b) = (f.fmtDate(from), f.fmtDate(to));
  return a == b
      ? a
      : t(
          'reports.frame.period',
          args: {'from': a, 'to': b},
          defaultValue: '{{from}} to {{to}}',
        );
}

/// What a report covers, in words, under its title and in its files: the
/// branch and the dates of the top bar, leaving out what the open tab doesn't
/// read.
String scopeWords(WidgetRef ref, {bool branch = true, bool dates = true}) {
  final t = ref.watch(tProvider);
  final f = ref.watch(formatProvider);
  final scope = ref.watch(currentScopeProvider);
  final id = scope.branchId;
  final place = !branch || id == null
      ? t('scope.allBranches')
      : ref
            .watch(branchesProvider)
            .value
            ?.where((b) => b.id == id)
            .firstOrNull
            ?.name;
  return [
    ?place,
    if (dates)
      periodWords(t, f, scope.from, scope.to)
    else
      t('reports.frame.now', defaultValue: 'as of now'),
  ].join(' · ');
}

/// The open tab's file, as the header's button knows it.
class _FileSlot extends ChangeNotifier {
  ReportExport? file;
  Object? _owner;

  void put(Object owner, ReportExport value) {
    _owner = owner;
    file = value;
    _tell();
  }

  void take(Object owner) {
    if (!identical(owner, _owner)) return;
    _owner = null;
    file = null;
    _tell();
  }

  bool _scheduled = false;
  bool _gone = false;

  // A tab says its file while it builds and takes it back while the tree
  // comes down: the header hears of it after the frame.
  void _tell() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        if (!_gone) notifyListeners();
      })
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

class _Slot extends InheritedWidget {
  const _Slot({required this.slot, required super.child});

  final _FileSlot slot;

  @override
  bool updateShouldNotify(_Slot old) => slot != old.slot;
}

/// Reports › [report], on [uri]. [body] builds the open tab.
class ReportPage extends ConsumerStatefulWidget {
  const ReportPage({
    required this.report,
    required this.uri,
    required this.body,
    this.actionsFor,
    this.onTabIntent,
    super.key,
  });

  final Report report;
  final Uri uri;
  final Widget Function(BuildContext context, String tab, ReportQuery query)
  body;

  /// Beside Export (Refresh on the staff tabs).
  final Widget? Function(String tab)? actionsFor;

  /// A tab is about to be opened: warm what it reads.
  final void Function(WidgetRef ref, String tab)? onTabIntent;

  @override
  ConsumerState<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends ConsumerState<ReportPage> {
  final _slot = _FileSlot();

  @override
  void dispose() {
    _slot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final report = widget.report;
    final title = t(report.titleKey, defaultValue: report.title);
    final query = ReportQuery(widget.uri);
    final access = ref.watch(reportAccessProvider);
    final (:ready, :error) = ref.watch(
      authzProvider.select((a) => (ready: a.ready, error: a.error)),
    );
    final known = ref.watch(orgModulesProvider.select((m) => m.known));
    if (!ready && error != null) return const AuthzLoadError();

    final visible = report.visible(access);
    final asked = query['tab'];
    final settled = ready && known;
    final closed = settled && !visible.any((v) => v.id == asked)
        ? report.closure(asked, access.modules, access.features)
        : null;
    final open = closed == null && settled
        ? openReportTab(asked, visible)
        : null;
    if (settled && open == null && closed == null) {
      return Restricted(title: title, who: t('reports.noAccess'));
    }
    final (branch, dates) = (open?.branch ?? true, open?.dates ?? true);
    final words = scopeWords(ref, branch: branch, dates: dates);
    final beside = open == null ? null : widget.actionsFor?.call(open.id);

    return DashPageScope(
      branch: branch,
      dates: dates,
      child: _Slot(
        slot: _slot,
        child: DashListPage(
          title: title,
          description: words,
          exportButton: _ExportSlot(slot: _slot, words: words),
          primary: beside,
          tabs: DashTabs<Object?>(
            value: open?.id ?? '',
            // A search box belongs to the open tab's table.
            onChange: (v) => query.set(context, {'tab': '$v', 'q': null}),
            onIntent: (v) => widget.onTabIntent?.call(ref, '$v'),
            items: [
              for (final v in visible)
                DashTab(
                  value: v.id,
                  label: t(v.labelKey, defaultValue: v.fallback),
                ),
            ],
          ),
          child: closed != null
              ? ReportClosed(closed)
              : open == null
              ? const DashSkeleton(height: 256)
              : KeyedSubtree(
                  key: ValueKey('report-${report.name}-${open.id}'),
                  child: widget.body(context, open.id, query),
                ),
        ),
      ),
    );
  }
}

/// The shop's plan or modules lack what was asked for: said instead of
/// another tab.
class ReportClosed extends ConsumerWidget {
  const ReportClosed(this.closed, {super.key});

  final ReportClosure closed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feature = closed.feature;
    if (feature != null) return PlanLocked(feature: feature);
    final t = ref.watch(tProvider);
    return Padding(
      padding: const EdgeInsets.all(Space.xl),
      child: DashEmptyState(
        icon: 'blocks',
        title: t('dawam.moduleOffTitle'),
        description: t(switch (closed.module) {
          OrgModule.dawam => 'dawam.moduleDawamOff',
          OrgModule.payables => 'org.modulePayablesOff',
          _ => 'dawam.modulePosOff',
        }),
      ),
    );
  }
}

/// The open tab's file. [sheets] is asked when the person exports (it may
/// fetch more than the screen shows); [sheetNames] lets a PDF or CSV pick
/// one. Every file says the branch and dates it covers.
class ReportExport extends StatefulWidget {
  const ReportExport({
    required this.title,
    required this.sheets,
    this.sheetNames = const [],
    this.rowCount,
    this.enabled = true,
    super.key,
  });

  final String title;
  final FutureOr<List<AnyExcelSheet>> Function(DashExportPick pick) sheets;
  final List<String> sheetNames;
  final int? rowCount;
  final bool enabled;

  @override
  State<ReportExport> createState() => _ReportExportState();
}

class _ReportExportState extends State<ReportExport> {
  _FileSlot? _slot;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _slot = context.dependOnInheritedWidgetOfExactType<_Slot>()?.slot;
    _slot?.put(this, widget);
  }

  @override
  void didUpdateWidget(ReportExport old) {
    super.didUpdateWidget(old);
    _slot?.put(this, widget);
  }

  @override
  void dispose() {
    _slot?.take(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _ExportSlot extends ConsumerStatefulWidget {
  const _ExportSlot({required this.slot, required this.words});

  final _FileSlot slot;

  /// What the open tab covers: under the title, and in its file.
  final String words;

  @override
  ConsumerState<_ExportSlot> createState() => _ExportSlotState();
}

class _ExportSlotState extends ConsumerState<_ExportSlot> {
  bool _busy = false;

  Future<void> _run(ReportExport file, DashExportPick pick) async {
    final t = ref.read(tProvider);
    final exporter = ref.read(exporterProvider);
    setState(() => _busy = true);
    DashToastHandle? toast;
    try {
      final sheets = await file.sheets(pick);
      if (!mounted) return;
      toast = DashToast.loading(context, t('excel.generating'));
      final out = await exporter.exportFile(
        ExcelConfig(
          filename:
              'Madar-${file.title.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '-')}',
          meta: widget.words,
          logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
          sheets: sheets,
        ),
        pick,
      );
      switch (out) {
        case ExportDone(savedTo: null):
          // The save was cancelled: nothing was written.
          toast.dismiss();
        case ExportDone():
          toast.update(DashToastKind.success, out.message(t));
        case ExportFailed():
        case ExportNothing():
          toast.update(DashToastKind.error, out.message(t));
      }
    } on ExportCancelled {
      // The person stopped it.
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.slot,
    builder: (context, _) {
      final file = widget.slot.file;
      if (file == null) return const SizedBox.shrink();
      return DashExportButton(
        key: const ValueKey('report-export'),
        loading: _busy,
        enabled: file.enabled,
        rowCount: file.rowCount,
        sheets: [for (final n in file.sheetNames) DashExportSheet(n)],
        onExport: (pick) => unawaited(_run(file, pick)),
      );
    },
  );
}
