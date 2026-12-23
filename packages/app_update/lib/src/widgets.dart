import 'dart:async';

import 'package:app_update/src/controller.dart';
import 'package:app_update/src/engine.dart';
import 'package:app_update/src/scope.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

/// The words for the last install attempt's result.
String? _resultKey(String? result) => switch (result) {
  null => null,
  'updated' => 'update.result_updated',
  'reverted' => 'update.result_reverted',
  'blocked' => 'update.result_blocked',
  'busy' || 'app_still_running' => 'update.result_busy',
  _ => 'update.result_failed',
};

/// The status line for [s].
String _statusLine(UpdateStatus s, String Function(String) t) {
  switch (s.state) {
    case 'checking':
      return t('update.checking');
    case 'up_to_date':
      return t('update.up_to_date');
    case 'available':
      return '${t('update.available')} ${s.version ?? ''}'.trim();
    case 'downloading':
      return t('update.downloading');
    case 'ready':
      return '${t('update.ready')} ${s.version ?? ''}'.trim();
    case 'error':
      return switch (s.detail) {
        'unsafe_folder' || 'no_exe' => t('update.cannot_install_here'),
        _ => t('update.error'),
      };
  }
  return s.detail == 'offline' ? t('update.offline') : '';
}

/// The settings section: this build's version, the update's state, "Check
/// for updates", "Restart now" when it is safe, and the beta switch.
class UpdateSettingsSection extends StatelessWidget {
  /// The section for [controller], or the [UpdateScope]'s when omitted.
  const UpdateSettingsSection({this.controller, this.titled = true, super.key});

  final UpdateController? controller;

  /// Whether it carries its own heading (off inside a dialog of that name).
  final bool titled;

  @override
  Widget build(BuildContext context) {
    final controller = this.controller ?? UpdateScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final s = controller.status;
        if (s.isOff) return const SizedBox.shrink();
        final t = controller.t;
        final colors = context.madarColors;
        final line = _statusLine(s, t);
        final result = _resultKey(s.lastResult);
        final safe = controller.safeToRestart;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            if (titled) MadarSectionHeader(text: t('update.title')),
            MadarCard.column(
              children: [
                Text(
                  '${t('update.version')} ${s.currentVersion} · '
                  '${t('update.build')} ${s.currentBuild}',
                  key: const ValueKey('update-version'),
                  style: MadarType.title.copyWith(color: colors.textPrimary),
                ),
                if (line.isNotEmpty)
                  Text(
                    line,
                    key: const ValueKey('update-status'),
                    style: MadarType.bodySm.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                if (s.state == 'downloading')
                  LinearProgressIndicator(
                    value: s.total > 0 ? s.progress : null,
                    color: colors.accent,
                    backgroundColor: colors.surfaceAlt,
                  ),
                if (s.notes.isNotEmpty && s.version != null)
                  _Notes(title: t('update.whats_new'), notes: s.notes),
                if (result != null)
                  Text(
                    t(result),
                    style: MadarType.bodySm.copyWith(
                      color: s.lastResult == 'updated'
                          ? colors.textSecondary
                          : colors.warning,
                    ),
                  ),
                Wrap(
                  spacing: Space.sm,
                  runSpacing: Space.sm,
                  children: [
                    MadarButton(
                      label: t('update.check'),
                      onTap: () => unawaited(controller.checkNow()),
                      variant: MadarButtonVariant.secondary,
                      size: MadarButtonSize.compact,
                      enabled: !s.isBusy,
                      loading: s.state == 'checking',
                    ),
                    if (s.isReady && safe)
                      MadarButton(
                        label: t('update.restart_now'),
                        onTap: () => unawaited(controller.restartNow()),
                        size: MadarButtonSize.compact,
                      ),
                  ],
                ),
                if (s.isReady && !safe)
                  Text(
                    '${t('update.not_now')} ${t('update.installs_at_close')}',
                    style: MadarType.bodySm.copyWith(color: colors.textMuted),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t('update.beta'),
                            style: MadarType.body.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                          Text(
                            t('update.beta_hint'),
                            style: MadarType.bodySm.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      key: const ValueKey('update-beta'),
                      value: s.beta,
                      onChanged: (v) => unawaited(controller.setBeta(beta: v)),
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _Notes extends StatelessWidget {
  const _Notes({required this.title, required this.notes});

  final String title;
  final String notes;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.xs,
      children: [
        Text(title, style: MadarType.label.copyWith(color: colors.textMuted)),
        Text(
          notes,
          style: MadarType.bodySm.copyWith(color: colors.textPrimary),
        ),
      ],
    );
  }
}

/// Wraps the app: the update prompt in a corner, the one-time result of the
/// last attempt, and the blocking screen for a mandatory update once no
/// order is in progress.
class UpdateOverlay extends StatefulWidget {
  /// The overlay over [child].
  const UpdateOverlay({
    required this.controller,
    required this.child,
    super.key,
  });

  final UpdateController controller;
  final Widget child;

  /// [child] under the [UpdateScope]'s overlay, or as it is without one
  /// (for a `MaterialApp.builder`).
  static Widget fromScope(BuildContext context, Widget child) {
    final c = UpdateScope.maybeOf(context);
    return c == null ? child : UpdateOverlay(controller: c, child: child);
  }

  @override
  State<UpdateOverlay> createState() => _UpdateOverlayState();
}

class _UpdateOverlayState extends State<UpdateOverlay> {
  /// While a mandatory build waits for the order in hand to finish, look
  /// again now and then (a local read of the carts, never the network).
  Timer? _watch;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    _onChange();
  }

  @override
  void didUpdateWidget(UpdateOverlay old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_onChange);
      widget.controller.addListener(_onChange);
      _onChange();
    }
  }

  void _onChange() {
    final s = widget.controller.status;
    final waiting = s.isReady && s.mandatory;
    if (waiting && _watch == null) {
      _watch = Timer.periodic(const Duration(seconds: 2), (_) {
        if (mounted) setState(() {});
      });
    } else if (!waiting) {
      _watch?.cancel();
      _watch = null;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _watch?.cancel();
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final block = c.shouldBlock;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(excluding: block, child: widget.child),
        if (!block)
          PositionedDirectional(
            end: Space.lg,
            bottom: Space.lg,
            child: SafeArea(child: UpdatePrompt(controller: c)),
          ),
        if (block) Positioned.fill(child: MandatoryUpdateScreen(controller: c)),
      ],
    );
  }
}

/// The corner card: "ready, Restart now / Later", the wait for a sale or a
/// till to close, a required update still downloading, or the last result.
class UpdatePrompt extends StatelessWidget {
  /// The prompt for [controller].
  const UpdatePrompt({required this.controller, super.key});

  final UpdateController controller;

  static const double _maxWidth = 420;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.status;
    final t = c.t;
    final colors = context.madarColors;
    final result = _resultKey(s.lastResult);
    final List<Widget> body;
    final List<Widget> actions;
    if (result != null) {
      body = [Text(t(result), style: MadarType.body)];
      actions = [
        MadarButton(
          label: t('update.dismiss'),
          onTap: c.ackResult,
          variant: MadarButtonVariant.secondary,
          size: MadarButtonSize.compact,
        ),
      ];
    } else if (s.isReady && !c.later) {
      final safe = c.safeToRestart;
      body = [
        Text(
          '${t('update.ready')} ${s.version ?? ''}',
          style: MadarType.title.copyWith(color: colors.textPrimary),
        ),
        if (s.notes.isNotEmpty)
          MadarClippedText(
            s.notes,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: MadarType.bodySm.copyWith(color: colors.textSecondary),
          ),
        if (!safe)
          Text(
            '${t('update.not_now')} ${t('update.installs_at_close')}',
            style: MadarType.bodySm.copyWith(color: colors.textMuted),
          ),
        if (c.applyError != null)
          Text(
            t('update.result_failed'),
            style: MadarType.bodySm.copyWith(color: colors.danger),
          ),
      ];
      actions = [
        if (safe)
          MadarButton(
            label: t('update.restart_now'),
            onTap: () => unawaited(c.restartNow()),
            size: MadarButtonSize.compact,
          ),
        MadarButton(
          label: safe ? t('update.later') : t('update.dismiss'),
          onTap: c.dismissPrompt,
          variant: MadarButtonVariant.secondary,
          size: MadarButtonSize.compact,
        ),
      ];
    } else if (s.mandatory && s.state == 'downloading') {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxWidth),
        child: NoticeBanner(text: t('update.required_downloading')),
      );
    } else {
      return const SizedBox.shrink();
    }
    return ConstrainedBox(
      key: const ValueKey('update-prompt'),
      constraints: const BoxConstraints(maxWidth: _maxWidth),
      child: Material(
        type: MaterialType.transparency,
        child: MadarCard.column(
          spacing: Space.sm,
          children: [
            ...body,
            Wrap(
              alignment: WrapAlignment.end,
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: actions,
            ),
          ],
        ),
      ),
    );
  }
}

/// The blocking screen of a mandatory update: shown only once it is staged
/// (so pressing install works at once) and no order is in progress.
class MandatoryUpdateScreen extends StatelessWidget {
  /// The screen for [controller].
  const MandatoryUpdateScreen({required this.controller, super.key});

  final UpdateController controller;

  static const double _maxWidth = 480;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.status;
    final t = c.t;
    final colors = context.madarColors;
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      label: t('update.required_title'),
      child: ColoredBox(
        key: const ValueKey('update-mandatory'),
        color: colors.bg,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxWidth),
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(Space.xl),
                  child: Material(
                    type: MaterialType.transparency,
                    child: MadarCard.column(
                      children: [
                        Text(
                          t('update.required_title'),
                          style: MadarType.h2.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                        Text(
                          t('update.required_body'),
                          style: MadarType.body.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        if (s.notes.isNotEmpty)
                          _Notes(title: t('update.whats_new'), notes: s.notes),
                        if (c.applyError != null)
                          Text(
                            t('update.result_failed'),
                            style: MadarType.bodySm.copyWith(
                              color: colors.danger,
                            ),
                          ),
                        MadarButton(
                          label: t('update.install_now'),
                          onTap: () => unawaited(c.restartNow()),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
