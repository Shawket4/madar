/// One kitchen section (the web's `section-dialog.tsx`): its name, the
/// categories it makes, and (quietly) the network printer tills still read
/// from it.
library;

import 'package:dashboard_api/dashboard_api.dart' show KitchenStation;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/org_errors.dart';
import 'kitchen_data.dart';

typedef KitchenCategoryName = ({String id, String name});

/// [section] null = a new one.
Future<void> showSectionDialog(
  BuildContext context, {
  required String branchId,
  required KitchenStation? section,
  required List<KitchenStation> sections,
  required List<KitchenCategoryName> categories,
  required SectionRoutes routes,
}) => DashDialog.show<void>(
  context,
  builder: (_) => SectionDialog(
    branchId: branchId,
    section: section,
    sections: sections,
    categories: categories,
    routes: routes,
  ),
);

class SectionDialog extends ConsumerStatefulWidget {
  const SectionDialog({
    required this.branchId,
    required this.section,
    required this.sections,
    required this.categories,
    required this.routes,
    super.key,
  });

  final String branchId;
  final KitchenStation? section;
  final List<KitchenStation> sections;
  final List<KitchenCategoryName> categories;
  final SectionRoutes routes;

  @override
  ConsumerState<SectionDialog> createState() => _SectionDialogState();
}

class _SectionDialogState extends ConsumerState<SectionDialog> {
  final _form = GlobalKey<FormState>();

  /// Once it exists, a try again edits it.
  late KitchenStation? _current = widget.section;
  late final Set<String> _before = {
    if (widget.section case final s?)
      for (final c in widget.categories)
        if (widget.routes.byCategory[c.id] == s.id) c.id,
  };
  late String _name = widget.section?.name ?? '';
  late Set<String> _categories = {..._before};
  late bool _isDefault = widget.section?.isDefault ?? widget.sections.isEmpty;
  late bool _isActive = widget.section?.isActive ?? true;
  late String _printer = switch (widget.section) {
    null => '',
    final s => printerText(s),
  };
  bool _busy = false;
  bool _deleting = false;

  List<KitchenStation> get _others => [
    for (final s in widget.sections)
      if (s.id != _current?.id) s,
  ];

  Future<void> _save() async {
    if (_busy || _deleting || !_form.currentState!.validate()) return;
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      await saveSection(
        ref.read(apiProvider).kitchen,
        branchId: widget.branchId,
        section: _current,
        before: _before,
        input: (
          name: _name,
          isDefault: _isDefault,
          isActive: _isActive,
          categoryIds: _categories,
          printer: parsePrinter(_printer).printer,
        ),
        onSaved: (s) => _current = s,
      );
      if (!mounted) return;
      DashToast.success(context, t('common.saved'));
      Navigator.of(context).pop();
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
    } finally {
      invalidateKitchen(bus);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final section = _current;
    if (section == null || _busy || _deleting) return;
    final t = ref.read(tProvider);
    final others = _others;
    if (section.isDefault && others.isNotEmpty) {
      DashToast.error(context, t('kitchen.deleteDefault'));
      return;
    }
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _deleting = true);
    try {
      // Asked afresh: an item still cooking would lose its section.
      final plan = await api.branchPlan.getPlan(branchId: widget.branchId);
      final cooking = plan.openItems
          .where((c) => c.sectionId == section.id)
          .fold(0, (n, c) => n + c.count);
      if (!mounted) return;
      if (cooking > 0) {
        DashToast.error(context, t('kitchen.stillCooking', count: cooking));
        return;
      }
      final items = widget.routes.byItem.values
          .where((id) => id == section.id)
          .length;
      final ok = await dashConfirm(
        context,
        title: t('common.confirmDelete', args: {'name': section.name}),
        text: others.isEmpty
            ? t('kitchen.deleteLastSection')
            : t(
                'kitchen.deleteSectionBody',
                args: {'categories': _before.length, 'items': items},
              ),
        verb: t('common.delete'),
        danger: true,
      );
      if (!ok) return;
      await api.kitchen.deleteStation(id: section.id);
      invalidateKitchen(bus);
      if (!mounted) return;
      DashToast.success(context, t('kitchen.sectionDeleted'));
      Navigator.of(context).pop();
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  String? _nameProblem(String v) {
    final t = ref.read(tProvider);
    final name = v.trim().toLowerCase();
    if (name.isEmpty) return t('common.requiredField');
    return _others.any((s) => s.name.trim().toLowerCase() == name)
        ? t('kitchen.sectionNameTaken')
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final canDelete = ref.watch(
      authzProvider.select((a) => a.can(Cap.kitchenStationsDelete)),
    );
    final others = _others;
    // Something must take the rest: it is moved from another section, never
    // just turned off.
    final fixed =
        _isDefault && ((_current?.isDefault ?? false) || others.isEmpty);
    // And it stays on while another section is on.
    final activeFixed =
        _isActive && _isDefault && others.any((s) => s.isActive);
    return Form(
      key: _form,
      child: DashDialog(
        title: widget.section?.name ?? t('kitchen.newSection'),
        description: t('kitchen.sectionHint'),
        actions: DashDialogActions(
          busy: _busy,
          onSave: _save,
          start: widget.section != null && canDelete
              ? DashButton(
                  key: const ValueKey('section-delete'),
                  label: t('common.delete'),
                  variant: DashButtonVariant.outlineDanger,
                  loading: _deleting,
                  onPressed: _busy ? null : _remove,
                )
              : null,
        ),
        children: [
          DashTextField(
            key: const ValueKey('section-name'),
            label: t('common.name'),
            placeholder: t('kitchen.sectionPlaceholder'),
            value: _name,
            validator: _nameProblem,
            onChanged: (v) => setState(() => _name = v),
          ),
          _Categories(
            categories: widget.categories,
            chosen: _categories,
            elsewhere: (id) {
              final at = widget.routes.byCategory[id];
              if (at == null || at == _current?.id) return null;
              return widget.sections
                  .where((s) => s.id == at)
                  .map((s) => s.name)
                  .firstOrNull;
            },
            onChanged: (v) => setState(() => _categories = v),
          ),
          DashSwitchField(
            key: const ValueKey('section-default'),
            label: t('kitchen.takesRest'),
            description: t(
              fixed && others.isNotEmpty
                  ? 'kitchen.takesRestFixed'
                  : 'kitchen.takesRestHint',
            ),
            value: _isDefault,
            enabled: !fixed,
            onChanged: (v) => setState(() => _isDefault = v),
          ),
          if (widget.section != null)
            DashSwitchField(
              key: const ValueKey('section-active'),
              label: t('common.active'),
              description: t(
                activeFixed
                    ? 'kitchen.sectionActiveFixed'
                    : 'kitchen.sectionActiveHint',
              ),
              value: _isActive,
              enabled: !activeFixed,
              onChanged: (v) => setState(() => _isActive = v),
            ),
          DashTextField(
            key: const ValueKey('section-printer'),
            label: t('kitchen.printer'),
            description: t('kitchen.printerHint'),
            placeholder: '192.168.1.50',
            value: _printer,
            mono: true,
            textDirection: TextDirection.ltr,
            validator: (v) =>
                parsePrinter(v).ok ? null : t('kitchen.printerInvalid'),
            onChanged: (v) => setState(() => _printer = v),
          ),
        ],
      ),
    );
  }
}

/// "Categories it makes": a tick each, and where each goes now.
class _Categories extends ConsumerWidget {
  const _Categories({
    required this.categories,
    required this.chosen,
    required this.elsewhere,
    required this.onChanged,
  });

  final List<KitchenCategoryName> categories;
  final Set<String> chosen;

  /// The other section a category goes to now.
  final String? Function(String id) elsewhere;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final quiet = DashType.small.copyWith(color: c.textSecondary);
    void toggle(String id) => onChanged(
      chosen.contains(id) ? ({...chosen}..remove(id)) : {...chosen, id},
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: t('kitchen.itsCategories'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Text(
            t('kitchen.itsCategories'),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
          Container(
            constraints: const BoxConstraints(maxHeight: 240),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.control),
              border: Border.all(color: c.hairline),
            ),
            child: categories.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(Space.md),
                    child: Text(t('kitchen.noCategories'), style: quiet),
                  )
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, cat) in categories.indexed) ...[
                          if (i > 0)
                            Divider(height: 1, thickness: 1, color: c.hairline),
                          _row(t, c, cat, quiet, toggle),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    Translator t,
    MadarColors c,
    KitchenCategoryName cat,
    TextStyle quiet,
    ValueChanged<String> toggle,
  ) {
    final on = chosen.contains(cat.id);
    final other = elsewhere(cat.id);
    final note = other == null
        ? null
        : t(
            on ? 'kitchen.movesFrom' : 'kitchen.nowIn',
            args: {'section': other},
          );
    return DashPressable(
      key: ValueKey('section-category-${cat.id}'),
      onTap: () => toggle(cat.id),
      isButton: false,
      checked: on,
      pressScale: false,
      semanticLabel: note == null ? cat.name : '${cat.name}. $note',
      excludeChildSemantics: true,
      builder: (context, s) => Container(
        constraints: const BoxConstraints(minHeight: DashMetrics.target),
        color: s.highlighted || s.focused ? c.hover : null,
        padding: const EdgeInsetsDirectional.only(end: Space.md),
        child: Row(
          children: [
            IgnorePointer(
              child: DashCheckbox(
                value: on,
                semanticLabel: cat.name,
                onChanged: (_) {},
              ),
            ),
            Expanded(
              child: DashDataText(
                cat.name,
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
            ),
            if (note != null)
              Flexible(
                child: Text(note, style: quiet, textAlign: TextAlign.end),
              ),
          ],
        ),
      ),
    );
  }
}
