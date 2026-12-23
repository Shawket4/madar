/// A branch's Devices tab (the web's `devices-tab.tsx`): the tills and screens
/// set up here, and the activation codes. New code is the page's main button.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'activation_codes.dart';
import 'device_dialog.dart';
import 'devices_table.dart';

class DevicesTab extends ConsumerWidget {
  const DevicesTab({required this.branchId, super.key});
  final String branchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.branchesEdit)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xxl,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            DashSectionHeader(
              title: t('devices.here'),
              description: t('devices.subtitle'),
            ),
            DevicesSection(
              branchId: branchId,
              onEdit: canEdit ? (d) => showDeviceDialog(context, d) : null,
            ),
          ],
        ),
        ActivationCodesSection(branchId: branchId),
      ],
    );
  }
}
