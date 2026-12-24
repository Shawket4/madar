/// The archive confirmation (web `ArchiveIngredientDialog`): what still
/// uses the ingredient and the stock it holds, read from `GET …/usage`.
/// Archiving changes neither: those recipes keep deducting it and the stock
/// stays until it is counted or wasted down. Archive sends `confirm: true`.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ArchiveIngredientRequest,
        IngredientUsage,
        IngredientUsageRef,
        OrgIngredient;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'ingredient_usage.dart';

/// Opens the confirmation for [item]; true once it is archived.
Future<bool> showArchiveIngredientDialog(
  BuildContext context, {
  required String orgId,
  required OrgIngredient item,
}) async =>
    await DashDialog.show<bool>(
      context,
      builder: (_) => ArchiveIngredientDialog(orgId: orgId, item: item),
    ) ??
    false;

class ArchiveIngredientDialog extends ConsumerStatefulWidget {
  const ArchiveIngredientDialog({
    required this.orgId,
    required this.item,
    super.key,
  });

  final String orgId;
  final OrgIngredient item;

  @override
  ConsumerState<ArchiveIngredientDialog> createState() =>
      _ArchiveIngredientDialogState();
}

class _ArchiveIngredientDialogState
    extends ConsumerState<ArchiveIngredientDialog> {
  bool _busy = false;

  ({String orgId, String id}) get _key =>
      (orgId: widget.orgId, id: widget.item.id);

  Future<void> _archive() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      await api.inventory.archiveCatalogItem(
        orgId: widget.orgId,
        id: widget.item.id,
        body: const ArchiveIngredientRequest(confirm: true),
      );
    } on Object catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        DashToast.error(context, errorMessage(e, t));
      }
      return;
    }
    bus.invalidate(inventoryPathFamilies);
    if (!mounted) return;
    Navigator.of(context).pop(true);
    DashToast.success(
      context,
      t('inventory.archive.archived', args: {'name': widget.item.name}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final usage = ref.watch(ingredientUsageProvider(_key));
    final factory = ref.watch(factoryUsagesProvider(_key));
    final data = usage.value;
    final inFactory = factory.value;
    final Widget body;
    if (usage.awaitingFirst || factory.awaitingFirst) {
      body = const Column(
        key: ValueKey('archive-usage-loading'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          DashSkeleton(width: Space.xxl * 8, height: Space.lg),
          DashSkeleton(width: Space.xxl * 6, height: Space.lg),
        ],
      );
    } else if ((usage.hasError && !usage.retrying) || factory.failedFirst) {
      body = DashErrorState(
        key: const ValueKey('archive-usage-error'),
        framed: false,
        retrying: usage.isLoading || factory.isLoading,
        message: errorMessage(usage.error ?? factory.error, t),
        retryLabel: t('common.retry'),
        onRetry: () {
          ref
            ..invalidate(ingredientUsageProvider(_key))
            ..invalidate(factoryUsagesProvider(_key));
        },
      );
    } else if (data != null && inFactory != null) {
      body = _UsageBody(
        usage: data,
        usages: [...data.usages, ...inFactory],
        unit: widget.item.unit,
      );
    } else {
      body = const SizedBox.shrink();
    }
    return DashDialog(
      key: const ValueKey('archive-ingredient-dialog'),
      title: t('inventory.archive.title', args: {'name': widget.item.name}),
      description: t('inventory.archive.consequence'),
      actions: DashDialogActions(
        label: t('inventory.archive.action'),
        busy: _busy,
        onSave: data == null || inFactory == null ? null : _archive,
      ),
      children: [body],
    );
  }
}

class _UsageBody extends ConsumerWidget {
  const _UsageBody({
    required this.usage,
    required this.usages,
    required this.unit,
  });

  final IngredientUsage usage;
  final List<IngredientUsageRef> usages;
  final String unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final heading = DashType.bodyMedium.copyWith(color: c.textPrimary);
    final muted = DashType.body.copyWith(color: c.textSecondary);
    final stock = usage.stock;
    if (usages.isEmpty && stock.isEmpty) {
      return Text(
        t('inventory.archive.unused'),
        key: const ValueKey('archive-unused'),
        style: muted,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.lg,
      children: [
        if (usages.isNotEmpty)
          Column(
            key: const ValueKey('archive-usages'),
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.sm,
            children: [
              Text(t('inventory.archive.stillUsed'), style: heading),
              Text(t('inventory.archive.keepsDeducting'), style: muted),
              UsageList(usages: usages),
            ],
          ),
        if (stock.isNotEmpty)
          Column(
            key: const ValueKey('archive-stock'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.xs,
            children: [
              Text(t('inventory.archive.onHand'), style: heading),
              for (final s in stock)
                Row(
                  spacing: Space.md,
                  children: [
                    Expanded(
                      child: Text(
                        s.branchName,
                        style: DashType.body.copyWith(color: c.textPrimary),
                      ),
                    ),
                    Text(
                      dashFigure(
                        '${f.fmtNumber(s.onHand)} '
                        '${f.fmtUnit(unit.isEmpty ? usage.unit : unit)}',
                      ),
                      style: DashType.mono.copyWith(color: c.textPrimary),
                    ),
                  ],
                ),
              const SizedBox(height: Space.xs),
              Text(t('inventory.archive.stockStays'), style: muted),
            ],
          ),
      ],
    );
  }
}
