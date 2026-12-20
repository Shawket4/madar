/// The page a person whose only role is Production sees (C8): this dashboard
/// has nothing for them, so it says so and sends them to Production by Madar
/// (the separate web app for the factory team), with Sign out beside it.
library;

import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_core/src/session/session.dart';
import 'package:dashboard_core/src/shell/shell_prefs.dart'
    show firstPartyLinkProvider, linkOpenerProvider, productionOrigin;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ProductionOnlyPage extends ConsumerWidget {
  const ProductionOnlyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return Material(
      color: context.madarColors.bg,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Space.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: DashMetrics.proseWide),
            child: DashEmptyState(
              icon: 'factory',
              title: t(
                'productionOnly.title',
                defaultValue: 'Use Production by Madar',
              ),
              description: t(
                'productionOnly.body',
                defaultValue:
                    'This account works in the factory. Its pages are in '
                    'Production by Madar.',
              ),
              action: Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                alignment: WrapAlignment.center,
                children: [
                  DashButton(
                    label: t(
                      'productionOnly.open',
                      defaultValue: 'Open Production by Madar',
                    ),
                    icon: 'external-link',
                    onPressed: () => ref.read(linkOpenerProvider)(
                      ref.read(firstPartyLinkProvider)(productionOrigin),
                    ),
                  ),
                  DashButton(
                    label: t(
                      'productionOnly.signOut',
                      defaultValue: 'Sign out',
                    ),
                    icon: 'log-out',
                    variant: DashButtonVariant.outline,
                    onPressed: () =>
                        ref.read(sessionProvider.notifier).signOut(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
