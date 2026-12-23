/// A branch's Kitchen tab (the web's `kitchen-tab.tsx`): where orders go, the
/// sections with what each makes, items that go somewhere else, and the
/// kitchen screens. It replaced Stations, Order routing and the Branch setup
/// drawing. The page gates it.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/export.dart';
import '../shared/org_errors.dart';
import 'kitchen_data.dart';
import 'section_dialog.dart';

/// A device reports at most every 5 minutes; twice that is still online.
const Duration kitchenOnlineWithin = Duration(minutes: 10);

class KitchenTab extends ConsumerWidget {
  const KitchenTab({required this.branchId, this.addScreen, super.key});

  final String branchId;

  /// The way to add a device, beside "Kitchen screens".
  final Widget? addScreen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final lang = ref.watch(localeProvider);
    final orgId = ref.watch(orgIdProvider) ?? '';
    // The export's logo, in hand before the press.
    ref.watch(publicBrandProvider);
    final sectionsQ = ref.watch(kitchenStationsProvider(branchId));
    final routesQ = ref.watch(kitchenRoutesProvider(branchId));
    final modeQ = ref.watch(kitchenRoutingModeProvider(branchId));
    final planQ = ref.watch(kitchenPlanProvider(branchId));
    final categoriesQ = ref.watch(kitchenCategoriesProvider(orgId));
    final itemsQ = ref.watch(kitchenItemsProvider(orgId));

    final needed = <AsyncValue<Object?>>[
      sectionsQ,
      routesQ,
      modeQ,
      categoriesQ,
    ];
    final failed = needed
        .where((q) => q.failedFirst || (q.hasError && !q.hasValue))
        .firstOrNull;
    if (failed != null) {
      return DashErrorState(
        title: t('kitchen.loadFailed'),
        message: orgErrorWords(failed.error, t),
        retrying: failed.isLoading,
        onRetry: () {
          if (sectionsQ.hasError) {
            ref.invalidate(kitchenStationsProvider(branchId));
          }
          if (routesQ.hasError) ref.invalidate(kitchenRoutesProvider(branchId));
          if (modeQ.hasError) {
            ref.invalidate(kitchenRoutingModeProvider(branchId));
          }
          if (categoriesQ.hasError) {
            ref.invalidate(kitchenCategoriesProvider(orgId));
          }
        },
      );
    }
    if (needed.any((q) => !q.hasValue)) {
      return Semantics(
        label: t('common.loading'),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            DashSkeleton(height: 64, radius: Radii.card),
            DashSkeleton(height: 192, radius: Radii.card),
          ],
        ),
      );
    }

    final sections = sectionsQ.requireValue;
    final routes = SectionRoutes(sections, routesQ.requireValue);
    final mode = modeQ.requireValue.mode ?? 'auto';
    final effective = modeQ.requireValue.effective;
    final categories = <KitchenCategoryName>[
      for (final c in categoriesQ.requireValue)
        (id: c.id, name: kitchenName(c.name, c.nameTranslations, lang)),
    ];
    final items = [
      for (final i in itemsQ.value ?? const <MenuItem>[])
        if (i.deletedAt == null) i,
    ];
    final screens = planQ.value?.devices.where((d) => d.kind == 'kds').toList();
    final warnings = kitchenWarnings(effective, sections, screens?.length);
    final elsewhere = [
      for (final i in items)
        if (routes.byItem.containsKey(i.id)) i,
    ];
    String? named(String? id) =>
        sections.where((s) => s.id == id).firstOrNull?.name;
    String item(MenuItem i) => kitchenName(i.name, i.nameTranslations, lang);

    void edit(KitchenStation? s) => showSectionDialog(
      context,
      branchId: branchId,
      section: s,
      sections: sections,
      categories: categories,
      routes: routes,
    );

    return Align(
      alignment: AlignmentDirectional.topStart,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: DashMetrics.pageReading),
        child: Column(
          key: const ValueKey('kitchen-tab'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.xxl,
          children: [
            _part([
              DashListCard(
                children: [
                  DashListRow(
                    icon: 'chef-hat',
                    title: t('kitchen.whereOrdersGo'),
                    meta: mode == 'auto'
                        ? '${kitchenModeLabel(t, 'auto')}: '
                              '${kitchenModeLabel(t, effective)}'
                        : kitchenModeLabel(t, mode),
                    wrapMeta: true,
                    trailing: DashButton(
                      key: const ValueKey('kitchen-mode-change'),
                      label: t('common.change'),
                      variant: DashButtonVariant.outline,
                      size: DashButtonSize.compact,
                      onPressed: () => DashDialog.show<void>(
                        context,
                        builder: (_) =>
                            _ModeDialog(branchId: branchId, mode: mode),
                      ),
                    ),
                  ),
                ],
              ),
              for (final w in warnings)
                _Warning(warning: w, branchId: branchId, sections: sections),
            ]),
            _part([
              _SectionTitle(
                title: t('kitchen.sections'),
                hint: t('kitchen.sectionsHint'),
                trailing: [
                  if (sections.isNotEmpty)
                    _Export(
                      items: items,
                      ready: itemsQ.hasValue,
                      categories: categories,
                      routes: routes,
                      named: named,
                      itemName: item,
                    ),
                  if (ref.watch(
                    authzProvider.select(
                      (a) => a.can(Cap.kitchenStationsCreate),
                    ),
                  ))
                    DashButton(
                      key: const ValueKey('section-new'),
                      label: t('kitchen.newSection'),
                      icon: 'plus',
                      size: DashButtonSize.compact,
                      onPressed: () => edit(null),
                    ),
                ],
              ),
              if (sections.isEmpty)
                DashEmptyState(
                  icon: 'chef-hat',
                  title: t('kitchen.noSections'),
                  description: t('kitchen.noSectionsHint'),
                )
              else
                DashListCard(
                  children: [
                    for (final s in sections)
                      DashListRow(
                        key: ValueKey('section-${s.id}'),
                        title: s.name,
                        meta: _makes(t, s, categories, routes),
                        wrapMeta: true,
                        onTap: () => edit(s),
                        trailing: s.isActive
                            ? null
                            : DashStatusPill(
                                label: t('common.inactive'),
                                small: true,
                              ),
                      ),
                  ],
                ),
            ]),
            if (sections.isNotEmpty)
              _part([
                _SectionTitle(
                  title: t('kitchen.elsewhere'),
                  hint: t('kitchen.elsewhereHint'),
                  trailing: [
                    DashButton(
                      key: const ValueKey('kitchen-send-item'),
                      label: t('kitchen.sendItem'),
                      icon: 'plus',
                      variant: DashButtonVariant.outline,
                      size: DashButtonSize.compact,
                      onPressed: !itemsQ.hasValue
                          ? null
                          : () => DashDialog.show<void>(
                              context,
                              builder: (_) => _ItemDialog(
                                branchId: branchId,
                                sections: sections,
                                items: [
                                  for (final i in items)
                                    if (!routes.byItem.containsKey(i.id))
                                      DashOption(value: i.id, label: item(i)),
                                ],
                              ),
                            ),
                    ),
                  ],
                ),
                if (itemsQ.hasError && !itemsQ.hasValue)
                  DashErrorState(
                    title: t('kitchen.itemsLoadFailed'),
                    message: orgErrorWords(itemsQ.error, t),
                    retrying: itemsQ.isLoading,
                    onRetry: () => ref.invalidate(kitchenItemsProvider(orgId)),
                  )
                else if (!itemsQ.hasValue)
                  const DashSkeleton(height: 56, radius: Radii.card)
                else if (elsewhere.isEmpty)
                  _Quiet(t('kitchen.elsewhereNone'))
                else
                  DashListCard(
                    children: [
                      for (final i in elsewhere)
                        _ElsewhereRow(
                          key: ValueKey('elsewhere-${i.id}'),
                          branchId: branchId,
                          itemId: i.id,
                          name: item(i),
                          usual:
                              named(routes.byCategory[i.categoryId]) ??
                              sections
                                  .where((s) => s.isDefault)
                                  .firstOrNull
                                  ?.name,
                          sections: sections,
                          value: routes.byItem[i.id]!,
                        ),
                    ],
                  ),
              ]),
            _part([
              _SectionTitle(
                title: t('kitchen.screens'),
                hint: t('kitchen.screensHint'),
                trailing: [?addScreen],
              ),
              if (planQ.hasError && !planQ.hasValue)
                DashErrorState(
                  title: t('kitchen.screensLoadFailed'),
                  message: orgErrorWords(planQ.error, t),
                  retrying: planQ.isLoading,
                  onRetry: () => ref.invalidate(kitchenPlanProvider(branchId)),
                )
              else if (screens == null)
                const DashSkeleton(height: 56, radius: Radii.card)
              else if (screens.isEmpty)
                _Quiet(t('kitchen.noScreens'))
              else
                DashListCard(
                  children: [
                    for (final d in screens)
                      _ScreenRow(
                        device: d,
                        name: planQ.value?.plan.devices
                            ?.where((p) => p.deviceId == d.id)
                            .firstOrNull
                            ?.name,
                      ),
                  ],
                ),
            ]),
          ],
        ),
      ),
    );
  }

  static Widget _part(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.md,
    children: children,
  );

  static String _makes(
    Translator t,
    KitchenStation s,
    List<KitchenCategoryName> categories,
    SectionRoutes routes,
  ) {
    final own = [
      for (final c in categories)
        if (routes.byCategory[c.id] == s.id) c.name,
    ];
    final printer = printerText(s);
    return [
      if (own.isNotEmpty)
        own.join(t('common.listSeparator'))
      else if (!s.isDefault)
        t('kitchen.makesNothing'),
      if (s.isDefault) t('kitchen.restComesHere'),
      if (printer.isNotEmpty)
        t('kitchen.printsAt', args: {'address': MadarFormat.ltr(printer)}),
    ].join(' · ');
  }
}

/// A section's title with its small buttons; they take a line of their own
/// where they don't fit beside it.
class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.title,
    required this.hint,
    required this.trailing,
  });
  final String title;
  final String hint;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final buttons = trailing.isEmpty
        ? null
        : Wrap(spacing: Space.sm, runSpacing: Space.sm, children: trailing);
    if (!DashBreakpoints.isPhone(context)) {
      return DashSectionHeader(
        title: title,
        description: hint,
        trailing: buttons,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        DashSectionHeader(title: title, description: hint),
        ?buttons,
      ],
    );
  }
}

/// "None." in the list's place.
class _Quiet extends StatelessWidget {
  const _Quiet(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => DashCard(
    padding: const EdgeInsets.symmetric(
      horizontal: Space.card,
      vertical: Space.lg,
    ),
    child: Text(
      text,
      style: DashType.body.copyWith(color: context.madarColors.textSecondary),
    ),
  );
}

Future<void> _setMode(WidgetRef ref, String branchId, String mode) async {
  final bus = ref.read(realtimeBusProvider);
  await ref
      .read(apiProvider)
      .kitchen
      .setRoutingMode(
        body: SetRoutingModeRequest(
          branchId: branchId,
          mode: mode == 'auto' ? null : mode,
          explicitNulls: mode == 'auto' ? const {'mode'} : const {},
        ),
      );
  invalidateKitchen(bus);
}

/// Sends an item to [sectionId], or back to its category (null). False, with
/// the reason shown, when it was refused.
Future<bool> _setItem(
  BuildContext context,
  WidgetRef ref, {
  required String branchId,
  required String itemId,
  required String? sectionId,
}) async {
  final t = ref.read(tProvider);
  final bus = ref.read(realtimeBusProvider);
  final api = ref.read(apiProvider).kitchen;
  try {
    if (sectionId == null) {
      await api.deleteItemRoute(branchId: branchId, menuItemId: itemId);
    } else {
      await api.putItemRoute(
        body: ItemRouteInput(
          branchId: branchId,
          menuItemId: itemId,
          stationId: sectionId,
        ),
      );
    }
    invalidateKitchen(bus);
    return true;
  } on Object catch (e) {
    if (context.mounted) DashToast.error(context, orgErrorWords(e, t));
    return false;
  }
}

class _Warning extends ConsumerWidget {
  const _Warning({
    required this.warning,
    required this.branchId,
    required this.sections,
  });
  final KitchenWarning warning;
  final String branchId;
  final List<KitchenStation> sections;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final text = switch (warning) {
      KitchenWarning.printerSilent => t(
        'kitchen.warn.printerSilent',
        args: {
          'names': [
            for (final s in sections)
              if (s.isActive && printerText(s).isNotEmpty) s.name,
          ].join(t('common.listSeparator')),
        },
      ),
      KitchenWarning.noScreen => t('kitchen.warn.noScreen'),
      KitchenWarning.noCatchAll => t('kitchen.warn.noCatchAll'),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.md,
        ),
        decoration: BoxDecoration(
          color: DashTone.warning.wash(c),
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: c.warning.withValues(alpha: 0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.sm,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.md,
              children: [
                DashIcon(
                  'alert-triangle',
                  color: DashTone.warning.foreground(c),
                ),
                Expanded(
                  child: Text(
                    text,
                    style: DashType.body.copyWith(color: c.textPrimary),
                  ),
                ),
              ],
            ),
            if (warning == KitchenWarning.printerSilent)
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: IconSize.sm + Space.md,
                ),
                child: DashButton(
                  key: const ValueKey('kitchen-print-too'),
                  label: t('kitchen.warn.printToo'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () async {
                    try {
                      await _setMode(ref, branchId, 'both');
                      if (context.mounted) {
                        DashToast.success(context, t('common.saved'));
                      }
                    } on Object catch (e) {
                      if (context.mounted) {
                        DashToast.error(context, orgErrorWords(e, t));
                      }
                    }
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ScreenRow extends ConsumerWidget {
  const _ScreenRow({required this.device, required this.name});
  final PlanRegisteredDevice device;
  final String? name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final seen = device.lastSeenAt;
    final online =
        ref.watch(clockProvider)().difference(seen) <= kitchenOnlineWithin;
    return DashListRow(
      icon: 'monitor',
      title: [
        name,
        device.label,
        device.code,
      ].firstWhere((s) => s != null && s.trim().isNotEmpty)!.trim(),
      meta: online
          ? null
          : t(
              'plan.pane.lastSeen',
              args: {'when': ref.watch(formatProvider).fmtStamp(seen)},
            ),
      trailing: DashStatusPill(
        label: t(online ? 'kitchen.online' : 'kitchen.offline'),
        tone: online ? DashTone.success : DashTone.neutral,
        small: true,
      ),
    );
  }
}

/// The sections an item can go to: the active ones, and the one it is in.
List<DashOption<String>> _sectionOptions(
  List<KitchenStation> sections, [
  String? now,
]) => [
  for (final s in sections)
    if (s.isActive || s.id == now) DashOption(value: s.id, label: s.name),
];

class _ElsewhereRow extends ConsumerWidget {
  const _ElsewhereRow({
    required this.branchId,
    required this.itemId,
    required this.name,
    required this.usual,
    required this.sections,
    required this.value,
    super.key,
  });

  final String branchId;
  final String itemId;
  final String name;
  final String? usual;
  final List<KitchenStation> sections;
  final String value;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final select = DashSelect<String>(
      options: _sectionOptions(sections, value),
      value: value,
      semanticLabel: t('kitchen.sectionOf', args: {'item': name}),
      width: DashBreakpoints.isPhone(context) ? 128 : 192,
      onChanged: (v) {
        if (v != value) {
          _setItem(
            context,
            ref,
            branchId: branchId,
            itemId: itemId,
            sectionId: v,
          );
        }
      },
    );
    return DashListRow(
      title: name,
      meta: usual == null
          ? null
          : t('kitchen.usually', args: {'section': usual}),
      wrapMeta: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          select,
          DashRowMenu(
            name: name,
            acts: [
              DashAct(
                label: t('kitchen.followCategoryAgain'),
                icon: 'undo-2',
                run: () => _setItem(
                  context,
                  ref,
                  branchId: branchId,
                  itemId: itemId,
                  sectionId: null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ModeDialog extends ConsumerStatefulWidget {
  const _ModeDialog({required this.branchId, required this.mode});
  final String branchId;
  final String mode;

  @override
  ConsumerState<_ModeDialog> createState() => _ModeDialogState();
}

class _ModeDialogState extends ConsumerState<_ModeDialog> {
  late String _mode = widget.mode;
  bool _busy = false;

  Future<void> _save() async {
    if (_busy) return;
    final t = ref.read(tProvider);
    setState(() => _busy = true);
    try {
      await _setMode(ref, widget.branchId, _mode);
      if (!mounted) return;
      DashToast.success(context, t('common.saved'));
      Navigator.of(context).pop();
    } on Object catch (e) {
      if (!mounted) return;
      DashToast.error(context, orgErrorWords(e, t));
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    return DashDialog(
      title: t('kitchen.whereOrdersGo'),
      description: t('kitchen.modeHint'),
      actions: DashDialogActions(
        busy: _busy,
        onSave: _mode == widget.mode ? null : _save,
      ),
      children: [
        DashRadioGroup<String>(
          value: _mode,
          onChanged: (v) => setState(() => _mode = v),
          options: [
            for (final m in kitchenModes)
              DashOption(
                value: m,
                label: kitchenModeLabel(t, m),
                hint: t('kitchen.mode.${m}Hint'),
              ),
          ],
        ),
      ],
    );
  }
}

class _ItemDialog extends ConsumerStatefulWidget {
  const _ItemDialog({
    required this.branchId,
    required this.sections,
    required this.items,
  });
  final String branchId;
  final List<KitchenStation> sections;
  final List<DashOption<String>> items;

  @override
  ConsumerState<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends ConsumerState<_ItemDialog> {
  String? _item;
  String? _section;
  bool _busy = false;

  Future<void> _save() async {
    final (item, section) = (_item, _section);
    if (_busy || item == null || section == null) return;
    setState(() => _busy = true);
    final ok = await _setItem(
      context,
      ref,
      branchId: widget.branchId,
      itemId: item,
      sectionId: section,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    return DashDialog(
      title: t('kitchen.sendItem'),
      description: t('kitchen.sendItemHint'),
      actions: DashDialogActions(
        busy: _busy,
        onSave: _item == null || _section == null ? null : _save,
      ),
      children: [
        DashSelectField<String>(
          key: const ValueKey('send-item'),
          label: t('kitchen.item'),
          options: widget.items,
          value: _item,
          searchable: true,
          onChanged: (v) => setState(() => _item = v),
        ),
        DashSelectField<String>(
          key: const ValueKey('send-section'),
          label: t('kitchen.section'),
          placeholder: t('kitchen.pickSection'),
          options: _sectionOptions(widget.sections),
          value: _section,
          onChanged: (v) => setState(() => _section = v),
        ),
      ],
    );
  }
}

/// Two sheets: what each category goes to, and every item with what it
/// inherits and what overrides it.
class _Export extends ConsumerStatefulWidget {
  const _Export({
    required this.items,
    required this.ready,
    required this.categories,
    required this.routes,
    required this.named,
    required this.itemName,
  });
  final List<MenuItem> items;
  final bool ready;
  final List<KitchenCategoryName> categories;
  final SectionRoutes routes;
  final String? Function(String? id) named;
  final String Function(MenuItem) itemName;

  @override
  ConsumerState<_Export> createState() => _ExportState();
}

class _ExportState extends ConsumerState<_Export> {
  bool _busy = false;

  Future<void> _run(DashExportPick pick) async {
    final t = ref.read(tProvider);
    final w = widget;
    final title = t('kitchen.sections');
    final rest = t('kitchen.takesRest');
    ExcelColumn<R> text<R>(
      String header,
      String Function(R) accessor, [
      double width = 26,
    ]) => ExcelColumn<R>(
      header: header,
      accessor: accessor,
      type: ExcelColumnType.text,
      width: width,
    );
    String? inherited(MenuItem i) => w.named(w.routes.byCategory[i.categoryId]);
    setState(() => _busy = true);
    await exportSheets(
      context,
      ref,
      filename: 'Madar-Kitchen-Sections',
      pick: pick,
      sheets: [
        ExcelSheet<KitchenCategoryName>(
          name: t('kitchen.byCategory'),
          title: title,
          subtitle: t('kitchen.byCategory'),
          rows: w.categories,
          columns: [
            text(t('kitchen.category'), (c) => c.name, 30),
            text(
              t('kitchen.section'),
              (c) => w.named(w.routes.byCategory[c.id]) ?? rest,
            ),
          ],
        ),
        ExcelSheet<MenuItem>(
          name: t('kitchen.byItem'),
          title: title,
          subtitle: t('kitchen.byItem'),
          rows: w.items,
          columns: [
            text(t('kitchen.item'), w.itemName, 32),
            text(t('kitchen.categorySection'), (i) => inherited(i) ?? rest),
            text(
              t('kitchen.ownSection'),
              (i) => w.named(w.routes.byItem[i.id]) ?? '—',
            ),
            text(
              t('kitchen.routedTo'),
              (i) => w.named(w.routes.byItem[i.id]) ?? inherited(i) ?? rest,
            ),
          ],
        ),
      ],
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    return DashExportButton(
      key: const ValueKey('kitchen-export'),
      compact: true,
      loading: _busy,
      enabled: widget.ready,
      rowCount: widget.items.length,
      sheets: [
        DashExportSheet(t('kitchen.byCategory')),
        DashExportSheet(t('kitchen.byItem')),
      ],
      onExport: _run,
    );
  }
}
