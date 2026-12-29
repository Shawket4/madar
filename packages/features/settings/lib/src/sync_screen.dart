/// The Sync screen — what the outbox pill opens. A header over the full
/// [SyncSection] (every waiting row, every stuck row, the stranded count),
/// the queue beside the connection on a tablet. Pushed as its own route; the header's
/// back pops it.
library;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_settings/src/sync_section.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The outbox inspector. All state flows from `syncProvider` through the
/// section; this screen only frames it.
class SyncScreen extends ConsumerWidget {
  /// Creates the sync screen.
  const SyncScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    // Pushed as its own route — re-derive direction from the locale
    // provider so the screen is RTL-correct wherever it's presented.
    ref.watch(ticketTickProvider);
    final problem = bridge.hubStatus().problem;
    final rtl = ref.watch(localeProvider.select((s) => s.rtl));
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: MadarPageScaffold(
        title: bridge.tr(key: 'sync.title'),
        width: MadarContentWidth.full,
        body: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.only(bottom: Space.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              // Why this device does not work with the shop's main device.
              // Empty where there is none, and where all is well.
              if (problem.isNotEmpty)
                NoticeBanner(
                  key: const ValueKey('sync.hub_problem'),
                  text: problem,
                  icon: 'exclamationmark.circle',
                ),
              const SyncSection(),
            ],
          ),
        ),
      ),
    );
  }
}
