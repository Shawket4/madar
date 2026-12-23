/// The Suppliers tab (INV-PUR-017…021, -059): every supplier of the org
/// (inactive ones too), searchable; ⋯ Edit / Delete per row. No row click.
library;

import 'package:dashboard_api/dashboard_api.dart' show Supplier;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/page_parts.dart';
import 'supplier_dialog.dart';

class SuppliersTab extends ConsumerStatefulWidget {
  const SuppliersTab({
    required this.orgId,
    required this.frame,
    required this.pills,
    super.key,
  });

  final String orgId;
  final TabFrame frame;

  /// Suppliers | All prices.
  final List<Widget> pills;

  @override
  ConsumerState<SuppliersTab> createState() => _SuppliersTabState();
}

class _SuppliersTabState extends ConsumerState<SuppliersTab>
    with DashRememberedState {
  String _q = '';

  @override
  String get memoryKey => 'inventory.purchasing.suppliers';

  @override
  Map<String, Object?> get rememberedValues => {'q': _q};

  @override
  void restoreRemembered(DashMemo m) => _q = m.string('q') ?? '';

  Future<void> _export(List<Supplier> rows) {
    final t = ref.read(tProvider);
    return exportRows<Supplier>(
      context,
      ref,
      filename: 'Madar-Suppliers',
      title: t('inventory.purchasing.suppliers'),
      rows: rows,
      columns: [
        xcol(t('inventory.purchasing.supplier'), (s) => s.name, width: 26),
        xcol(
          t('inventory.purchasing.contactName'),
          (s) => s.contactName ?? '—',
          width: 22,
        ),
        xcol(t('inventory.purchasing.email'), (s) => s.email ?? '—', width: 26),
        xcol(t('inventory.purchasing.phone'), (s) => s.phone ?? '—', width: 18),
        xcol(
          t('common.status'),
          (s) => s.isActive ? t('common.active') : t('common.inactive'),
          width: 12,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final orgId = widget.orgId;
    final async = ref.watch(inventorySuppliersProvider(orgId));
    final all = async.value ?? const <Supplier>[];
    final rows = [
      for (final s in all)
        if (matchesText(_q, [s.name, s.contactName, s.email, s.phone])) s,
    ];
    final canCreate = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingSuppliersCreate)),
    );
    void open(Supplier s) => ref.openRecord(context, supplierPath(s.id));

    // Email and phone read left to right in Arabic too (cut at their end);
    // a name in its own direction.
    Widget orDash(String? v, {bool mono = false, bool ltr = false}) =>
        MadarClippedText(
          v ?? '—',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: v == null
              ? null
              : mono || ltr
              ? TextDirection.ltr
              : dashTextDirectionOf(v),
          style: (mono && v != null ? DashType.mono : DashType.body).copyWith(
            color: c.textPrimary,
          ),
        );

    return widget.frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('suppliers-export'),
          enabled: all.isNotEmpty,
          rowCount: all.length,
          onExport: (_) => _export(all),
        ),
        primary: canCreate
            ? DashButton(
                key: const ValueKey('purchasing-new-supplier'),
                label: t('inventory.purchasing.newSupplier'),
                icon: 'plus',
                onPressed: () async {
                  final made = await showSupplierDialog(context, orgId: orgId);
                  if (made != null && mounted) open(made);
                },
              )
            : null,
        search: DashSearch(
          value: _q,
          debounce: null,
          onChange: (v) => setState(() => _q = v),
          placeholder: t('inventory.purchasing.searchSuppliers'),
        ),
        filters: widget.pills,
        child: DashDataTable<Supplier>(
          key: const ValueKey('supplier-table'),
          columns: [
            DashColumn(
              id: 'name',
              label: t('inventory.purchasing.supplier'),
              text: (s) => s.name,
              cell: (context, s) => MadarClippedText(
                s.name,
                textDirection: dashTextDirectionOf(s.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              phone: DashPhoneRole.title,
              minWidth: Space.xxl * 4,
            ),
            DashColumn(
              id: 'contact_name',
              label: t('inventory.purchasing.contactName'),
              text: (s) => s.contactName ?? '',
              cell: (context, s) => orDash(s.contactName),
              minWidth: Space.xxl * 4,
            ),
            DashColumn(
              id: 'email',
              label: t('inventory.purchasing.email'),
              text: (s) => s.email ?? '',
              cell: (context, s) => orDash(s.email, ltr: true),
              minWidth: Space.xxl * 4,
            ),
            DashColumn(
              id: 'phone',
              label: t('inventory.purchasing.phone'),
              text: (s) => s.phone ?? '',
              cell: (context, s) => orDash(s.phone, mono: true),
              numeric: true,
              align: DashAlign.start,
              minWidth: Space.xxl * 4,
            ),
            DashColumn(
              id: 'is_active',
              label: t('common.status'),
              text: (s) =>
                  s.isActive ? t('common.active') : t('common.inactive'),
              cell: (context, s) => s.isActive
                  ? DashStatusPill(
                      label: t('common.active'),
                      tone: DashTone.success,
                    )
                  : DashStatusPill(
                      label: t('common.inactive'),
                      icon: 'minus-circle',
                    ),
              // Wide enough for the "Inactive" pill.
              minWidth: Space.xxl * 4,
            ),
          ],
          rows: rows,
          rowKey: (s) => s.id,
          loading: async.awaitingFirst,
          errorMessage: async.errorText(t),
          onRetry: () => ref.invalidate(inventorySuppliersProvider(orgId)),
          retrying: async.isLoading,
          empty: all.isEmpty
              ? DashEmptyState(
                  icon: 'users',
                  title: t('inventory.purchasing.noSuppliers'),
                )
              : null,
          onRowTap: open,
          rowTo: (s) => supplierPath(s.id),
        ),
      ),
    );
  }
}
