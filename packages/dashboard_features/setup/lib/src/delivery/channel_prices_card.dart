/// The "Charge channel prices online" switch (D7, Release C.1; web
/// `features/settings/channel-prices-card.tsx`): one org-wide setting. On,
/// online orders and the public menu charge the price set per channel on the
/// Pricing page; off (the default) they do not. Tills are never affected.
///
/// Saved at once with `PATCH /orgs/{id}` carrying `charge_channel_prices`
/// alone. Whoever holds `org.settings.edit` flips it; anyone else sees it
/// disabled.
library;

import 'package:dashboard_api/dashboard_api.dart' show UpdateOrgRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ChannelPricesCard extends ConsumerStatefulWidget {
  const ChannelPricesCard({
    required this.orgId,
    required this.saved,
    required this.canEdit,
    super.key,
  });

  final String? orgId;

  /// The organisation's switch as last read (an older server: off).
  final bool saved;
  final bool canEdit;

  @override
  ConsumerState<ChannelPricesCard> createState() => _ChannelPricesCardState();
}

class _ChannelPricesCardState extends ConsumerState<ChannelPricesCard> {
  bool _saving = false;

  Future<void> _flip(bool next) async {
    final orgId = widget.orgId;
    if (orgId == null || _saving) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).orgs;
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _saving = true);
    try {
      await api.updateOrg(
        id: orgId,
        body: UpdateOrgRequest(chargeChannelPrices: next),
      );
    } on Object catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        DashToast.error(context, errorMessage(e, t));
      }
      return;
    }
    container.invalidate(currentOrgProvider);
    if (!mounted) return;
    setState(() => _saving = false);
    DashToast.success(context, t('settings.channelPrices.saved'));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final wide = !DashBreakpoints.isPhone(context);
    return DashCard(
      key: const ValueKey('ccp-card'),
      padding: EdgeInsets.all(wide ? Space.card : Space.lg),
      child: DashSwitchField(
        key: const ValueKey('ccp-switch'),
        value: widget.saved,
        enabled: widget.canEdit && !_saving,
        onChanged: _flip,
        label: t('settings.channelPrices.title'),
        description: t('settings.channelPrices.description'),
      ),
    );
  }
}

/// The card for the Delivery settings page: reads the org itself; nothing for
/// someone who may not read org settings (or while the org is loading).
class ChannelPricesSection extends ConsumerWidget {
  const ChannelPricesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authz = ref.watch(authzProvider);
    if (!authz.ready || !authz.can(Cap.orgSettingsRead)) {
      return const SizedBox.shrink();
    }
    final org = ref.watch(currentOrgProvider).value;
    if (org == null) return const SizedBox.shrink();
    return ChannelPricesCard(
      orgId: ref.watch(orgIdProvider),
      saved: org.chargeChannelPrices == true,
      canEdit: authz.can(Cap.orgSettingsEdit),
    );
  }
}
