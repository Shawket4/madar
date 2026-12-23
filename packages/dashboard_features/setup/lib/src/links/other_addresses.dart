/// "Your other pages" (web `links/admin/shop-addresses.tsx`): every page the
/// shop has under its own address besides the links page, whose own is above
/// it, each with Copy (a check for two seconds) and Open. On the branding tier
/// only: off it there is no address to print, so nothing shows.
library;

import 'dart:async';

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../brand_appearance/brand_data.dart';

class OtherAddresses extends ConsumerStatefulWidget {
  const OtherAddresses({required this.orgId, super.key});

  final String orgId;

  /// How long a copied address shows its check.
  static const Duration copiedFor = Duration(seconds: 2);

  @override
  ConsumerState<OtherAddresses> createState() => _OtherAddressesState();
}

class _OtherAddressesState extends ConsumerState<OtherAddresses> {
  String? _copied;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy(String url) async {
    final t = ref.read(tProvider);
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } on Object {
      if (mounted) DashToast.error(context, t('common.copyFailed'));
      return;
    }
    if (!mounted) return;
    setState(() => _copied = url);
    _reset?.cancel();
    _reset = Timer(OtherAddresses.copiedFor, () {
      if (mounted) setState(() => _copied = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final org = ref.watch(orgBrandProvider(widget.orgId)).value;
    final addresses = [
      for (final a in shopAddresses(org?.slug, publicRootDomain(brandApiBase)))
        if (a.key != 'links') a,
    ];
    if (org?.customBranding != true || addresses.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      key: const ValueKey('links-other-addresses'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Semantics(
          header: true,
          child: Text(
            t('settings.address.others'),
            style: DashType.bodyStrong.copyWith(color: c.textPrimary),
          ),
        ),
        Text(
          t('settings.address.hint'),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
        for (final a in addresses) _row(t, c, a),
      ],
    );
  }

  Widget _row(Translator t, MadarColors c, ShopAddress a) {
    final copied = _copied == a.url;
    return Container(
      key: ValueKey('address-${a.key}'),
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: c.muted.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: c.hairline),
      ),
      child: Row(
        spacing: Space.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t('settings.address.${a.key}'),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
                Tooltip(
                  message: a.url,
                  // A URL is not prose: it reads left to right in Arabic too.
                  child: MadarClippedText(
                    a.url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    style: DashType.mono.copyWith(color: c.textPrimary),
                  ),
                ),
                const SizedBox(height: DashMetrics.hair),
                Text(
                  t('settings.address.${a.key}Hint'),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
              ],
            ),
          ),
          DashIconButton(
            key: ValueKey('address-copy-${a.key}'),
            icon: copied ? 'check' : 'copy',
            semanticLabel: t('common.copy'),
            color: copied ? DashTone.success.foreground(c) : null,
            onPressed: () => _copy(a.url),
          ),
          DashIconButton(
            key: ValueKey('address-open-${a.key}'),
            icon: 'external-link',
            semanticLabel: t('common.open'),
            onPressed: () => ref.read(linkOpenerProvider)(Uri.parse(a.url)),
          ),
        ],
      ),
    );
  }
}
