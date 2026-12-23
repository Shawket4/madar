import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show BirthdayPreview, LoyaltySettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'rewards_data.dart';

/// The greeting exactly as it will be sent (`BirthdayPreview`): rendered by
/// the server from the EDITED values, 400 ms after they stop changing. A
/// preview that fails hides itself (no toast over a form being filled).
class BirthdayPreviewPanel extends ConsumerStatefulWidget {
  const BirthdayPreviewPanel({required this.settings, super.key});

  /// How long the fields must rest before the server is asked.
  static const Duration debounce = Duration(milliseconds: 400);

  final LoyaltySettings settings;

  @override
  ConsumerState<BirthdayPreviewPanel> createState() =>
      _BirthdayPreviewPanelState();
}

class _BirthdayPreviewPanelState extends ConsumerState<BirthdayPreviewPanel> {
  BirthdayPreview? _preview;
  Timer? _timer;
  String? _key;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(BirthdayPreviewPanel old) {
    super.didUpdateWidget(old);
    _schedule();
  }

  void _schedule() {
    final key = birthdayPreviewKey(widget.settings);
    if (key == _key) return;
    _key = key;
    _timer?.cancel();
    _timer = Timer(BirthdayPreviewPanel.debounce, () async {
      final asked = key;
      try {
        final p = await ref
            .read(apiProvider)
            .loyalty
            .previewLoyaltyBirthdayMessage(body: widget.settings);
        if (mounted && asked == _key) setState(() => _preview = p);
      } on Object {
        if (mounted && asked == _key) setState(() => _preview = null);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _preview;
    if (p == null) return const SizedBox.shrink();
    final c = context.madarColors;
    final style = DashType.body.copyWith(color: c.textPrimary);
    return Container(
      key: const ValueKey('loyalty-birthday-preview'),
      width: double.infinity,
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: c.muted.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(Radii.xs),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Text(
            context.t('loyalty.birthdayPreview'),
            style: DashType.smallMedium.copyWith(color: c.textSecondary),
          ),
          Text(p.en, textDirection: TextDirection.ltr, style: style),
          Text(p.ar, textDirection: TextDirection.rtl, style: style),
        ],
      ),
    );
  }
}
