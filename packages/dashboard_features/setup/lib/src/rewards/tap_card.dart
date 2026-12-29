/// "Tap to identify" on Settings › Loyalty: a branch's NFC stands (the web's
/// `features/rewards/tap/tap-card.tsx`, on Rewards › Programme there).
///
/// A customer taps a plain NFC tag at the counter and the till shows their
/// card; the teller accepts or ignores it. The tap only identifies, it never
/// adds points. This card is where the owner or a manager switches it on for
/// a branch and gets what goes on the tag: each stand's address, and the same
/// address as a printable code for phones without NFC.
///
/// - Shown to who holds `loyalty.tap.manage`, and to nobody else: without it
///   the card is not built and asks the server nothing. Never gated on the
///   plan's name: a refusal is the server's, said in its words.
/// - A stand belongs to a branch, so "All branches" shows one line asking for
///   a branch. The branch is the header's, as for the sign-up code above it.
/// - Switching off keeps the stands (the server does), so the tags already
///   written work again when it is switched back on; they are out of sight
///   while it is off.
/// - A stand's code is made when asked for, never with the page.
/// - One write at a time: each answer is the whole settings, and it replaces
///   the read ([TapSettingsNotifier.write]); nothing is refetched.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../payment_methods/pm_data.dart' show pmDevicesProvider;
import '../qr/live_qr_dialog.dart';
import '../qr/qr_output.dart';
import 'fields.dart';
import 'tap_data.dart';

class TapCard extends ConsumerWidget {
  const TapCard({required this.orgId, required this.branchId, super.key});

  final String orgId;

  /// The header's branch, or null in "All branches".
  final String? branchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final can = ref.watch(
      authzProvider.select((a) => a.can(Cap.loyaltyTapManage)),
    );
    if (!can) return const SizedBox.shrink();
    final t = ref.watch(tProvider);
    final branch = branchId;
    return KeyedSubtree(
      key: const ValueKey('loyalty-tap'),
      child: branch == null
          ? _TapSection(
              children: [
                const _Intro(),
                DashPickBranch(
                  compact: true,
                  title: t('rewards.tap.pickBranch'),
                ),
              ],
            )
          // Keyed on the branch: another branch's stands never stay up.
          : _BranchTaps(
              key: ValueKey('loyalty-tap-$branch'),
              orgId: orgId,
              branchId: branch,
            ),
    );
  }
}

/// What it is, in one sentence (where there is no switch to carry it).
class _Intro extends ConsumerWidget {
  const _Intro();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(
            t('rewards.tap.title'),
            style: DashType.bodyStrong.copyWith(color: c.textPrimary),
          ),
        ),
        Text(
          t('rewards.tap.hint'),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }
}

class _BranchTaps extends ConsumerStatefulWidget {
  const _BranchTaps({required this.orgId, required this.branchId, super.key});

  final String orgId;
  final String branchId;

  @override
  ConsumerState<_BranchTaps> createState() => _BranchTapsState();
}

class _BranchTapsState extends ConsumerState<_BranchTaps> {
  /// A write is on its way: every other write waits for its answer.
  bool _busy = false;

  /// The new stand's name, and whether Add was pressed with a bad one.
  String _newName = '';
  bool _newInvalid = false;

  /// Bumped when a stand was added: the field starts over, empty.
  int _addedSeq = 0;

  /// Runs one write; its answer becomes the settings on screen. A refusal is
  /// said in the server's words. True when it went through.
  Future<bool> _write(Future<TapSettings> Function(LoyaltyApi api) op) async {
    if (_busy) return false;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).loyalty;
    // Taken before the await: the answer is kept whatever became of the card.
    final settings = ref.read(tapSettingsProvider(widget.branchId).notifier);
    setState(() => _busy = true);
    try {
      settings.write(await op(api));
      return true;
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final sent = _newName;
    final name = cleanStandName(sent);
    if (name == null) {
      setState(() => _newInvalid = true);
      return;
    }
    final ok = await _write(
      (api) => api.createLoyaltyTapStand(
        body: TapStandInput(branchId: widget.branchId, name: name),
      ),
    );
    // What was typed on meanwhile is the next stand's name.
    if (!ok || !mounted || _newName != sent) return;
    setState(() {
      _newName = '';
      _newInvalid = false;
      _addedSeq++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final branchId = widget.branchId;
    final q = ref.watch(tapSettingsProvider(branchId));
    final data = q.value;

    if (data == null) {
      return _TapSection(
        children: [
          const _Intro(),
          if (q.awaitingFirst)
            const DashSkeleton(height: DashMetrics.control, radius: Radii.xs)
          else
            Wrap(
              spacing: Space.md,
              runSpacing: Space.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    q.hasError ? errorMessage(q.error, t) : '',
                    style: DashType.body.copyWith(color: c.errorText),
                  ),
                ),
                DashButton(
                  label: t('common.retry'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  loading: q.isLoading,
                  onPressed: () =>
                      ref.invalidate(tapSettingsProvider(branchId)),
                ),
              ],
            ),
        ],
      );
    }

    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.phone;
    final newField = DashTextInput(
      key: ValueKey('loyalty-tap-new-$_addedSeq'),
      value: _newName,
      onChanged: (s) => setState(() {
        _newName = s;
        if (_newInvalid) _newInvalid = cleanStandName(s) == null;
      }),
      placeholder: t('rewards.tap.newStandPlaceholder'),
      semanticLabel: t('rewards.tap.newStandName'),
      maxLength: kStandNameMax,
      invalid: _newInvalid,
      onSubmitted: (_) => unawaited(_add()),
    );
    final addButton = DashButton(
      key: const ValueKey('loyalty-tap-add'),
      label: t('rewards.tap.add'),
      icon: 'plus',
      variant: DashButtonVariant.outline,
      onPressed: _busy ? null : _add,
    );

    return _TapSection(
      children: [
        LoyaltyToggle(
          label: t('rewards.tap.title'),
          hint: t('rewards.tap.hint'),
          value: data.enabled,
          onChanged: _busy
              ? null
              : (enabled) => unawaited(
                  _write(
                    (api) => api.putLoyaltyTapSettings(
                      body: TapSettingsInput(
                        branchId: branchId,
                        enabled: enabled,
                      ),
                    ),
                  ),
                ),
        ),
        if (data.enabled) ...[
          for (final stand in data.stands)
            _StandRow(
              key: ValueKey('loyalty-tap-stand-${stand.id}'),
              orgId: widget.orgId,
              stand: stand,
              wide: wide,
              busy: _busy,
              write: _write,
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xs + DashMetrics.hair,
            children: [
              KeyedSubtree(
                key: const ValueKey('loyalty-tap-new'),
                child: wide
                    ? Row(
                        spacing: Space.sm,
                        children: [
                          SizedBox(width: Space.xxl * 8, child: newField),
                          addButton,
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Space.sm,
                        children: [newField, addButton],
                      ),
              ),
              if (_newInvalid)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    t('rewards.tap.nameRequired'),
                    style: DashType.small.copyWith(color: c.errorText),
                  ),
                ),
            ],
          ),
          Text(
            t('rewards.tap.advice'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        ],
      ],
    );
  }
}

/// One stand: its name, the till it rings, its address with Copy link, and
/// Printable code, New address and Remove.
class _StandRow extends ConsumerStatefulWidget {
  const _StandRow({
    required this.orgId,
    required this.stand,
    required this.wide,
    required this.busy,
    required this.write,
    super.key,
  });

  final String orgId;
  final TapStand stand;

  /// The web layout (≥ 760): name beside till, the address beside its copy.
  final bool wide;
  final bool busy;
  final Future<bool> Function(Future<TapSettings> Function(LoyaltyApi api) op)
  write;

  @override
  ConsumerState<_StandRow> createState() => _StandRowState();
}

class _StandRowState extends ConsumerState<_StandRow> {
  /// How long "Copied" shows (the QR cards' own).
  static const Duration _copiedFor = Duration(milliseconds: 1600);

  /// The name as typed; null = the server's (nothing changed).
  String? _name;
  bool _nameInvalid = false;
  bool _codeBusy = false;
  bool _copied = false;
  Timer? _copiedReset;

  TapStand get _stand => widget.stand;

  bool get _renamed => _name != null && _name != _stand.name;

  @override
  void dispose() {
    _copiedReset?.cancel();
    super.dispose();
  }

  Future<void> _saveName() async {
    final sent = _name;
    final name = cleanStandName(sent ?? _stand.name);
    if (name == null) {
      setState(() => _nameInvalid = true);
      return;
    }
    final id = _stand.id;
    final ok = await widget.write(
      (api) => api.updateLoyaltyTapStand(
        id: id,
        body: TapStandPatch(name: name),
      ),
    );
    // The name follows the server's again: a saved rename is not "changed".
    // One typed on meanwhile stays, still to be saved.
    if (ok && mounted && _name == sent) setState(() => _name = null);
  }

  void _pickTill(String value) {
    final id = _stand.id;
    final deviceId = value == kEveryTill ? null : value;
    unawaited(
      widget.write(
        (api) => api.updateLoyaltyTapStand(
          id: id,
          // Always sent, `null` for every till: left out means "no change".
          body: TapStandPatch(
            deviceId: deviceId,
            explicitNulls: const {'device_id'},
          ),
        ),
      ),
    );
  }

  Future<void> _copy() async {
    final t = ref.read(tProvider);
    try {
      await Clipboard.setData(ClipboardData(text: _stand.url));
    } on Object {
      if (mounted) DashToast.error(context, t('qr.copyFailed'));
      return;
    }
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedReset?.cancel();
    _copiedReset = Timer(_copiedFor, () {
      if (mounted) setState(() => _copied = false);
    });
  }

  /// This stand's code at [params]: the address is part of what the code is,
  /// so a new address is a new code.
  TapQrKey _qrKey(QrRenderParams params) =>
      (standId: _stand.id, url: _stand.url, params: params);

  QrRenderParams _paramsNow(ProviderContainer container) =>
      qrRenderParams(container.read(qrOutputProvider(widget.orgId)));

  /// The code is fetched at the shop's current output first (the button
  /// spins meanwhile), then the live preview opens on it. A failure says why
  /// in a toast: there is no code to show it beside.
  Future<void> _showCode() async {
    final t = ref.read(tProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final read = tapStandQrProvider(_qrKey(_paramsNow(container)));
    final title = t('rewards.tap.codeTitle', args: {'name': _stand.name});
    setState(() => _codeBusy = true);
    try {
      await container.read(read.future);
    } on Object catch (e) {
      // Not kept: the next press asks again.
      container.invalidate(read);
      if (mounted) DashToast.error(context, errorMessage(e, t));
      return;
    } finally {
      if (mounted) setState(() => _codeBusy = false);
    }
    if (!mounted) return;
    await showLiveQrPreview(
      context,
      orgId: widget.orgId,
      title: title,
      watch: (ref, params) => ref.watch(tapStandQrProvider(_qrKey(params))),
    );
  }

  Future<void> _renew() async {
    final t = ref.read(tProvider);
    final id = _stand.id;
    final ok = await dashConfirm(
      context,
      title: t('rewards.tap.renewTitle', args: {'name': _stand.name}),
      text: t('rewards.tap.renewBody'),
      verb: t('rewards.tap.renew'),
      danger: true,
    );
    if (!ok) return;
    await widget.write((api) => api.renewLoyaltyTapStand(id: id));
  }

  Future<void> _remove() async {
    final t = ref.read(tProvider);
    final id = _stand.id;
    final ok = await dashConfirm(
      context,
      title: t('rewards.tap.removeTitle', args: {'name': _stand.name}),
      text: t('rewards.tap.removeBody'),
      verb: t('common.remove'),
      danger: true,
    );
    if (!ok) return;
    await widget.write((api) => api.deleteLoyaltyTapStand(id: id));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final stand = _stand;
    final busy = widget.busy;
    final devices = ref.watch(pmDevicesProvider(stand.branchId));
    final tills = tillOptions(devices.value);
    final deviceId = stand.deviceId;
    // A stand still set to a till that has since been retired: say so,
    // rather than show an empty picker.
    final gone =
        deviceId != null &&
        devices.hasValue &&
        !devices.isLoading &&
        !tills.any((d) => d.id == deviceId);
    final label = DashType.small.copyWith(color: c.textSecondary);

    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs + DashMetrics.hair,
      children: [
        Text(t('rewards.tap.standName'), style: label),
        Row(
          spacing: Space.sm,
          children: [
            Expanded(
              child: DashTextInput(
                key: ValueKey('loyalty-tap-name-${stand.id}'),
                value: _name ?? stand.name,
                onChanged: (s) => setState(() {
                  _name = s;
                  if (_nameInvalid) _nameInvalid = cleanStandName(s) == null;
                }),
                semanticLabel: t('rewards.tap.standName'),
                maxLength: kStandNameMax,
                invalid: _nameInvalid,
                onSubmitted: (_) {
                  if (_renamed && !busy) unawaited(_saveName());
                },
              ),
            ),
            if (_renamed)
              DashButton(
                key: ValueKey('loyalty-tap-save-${stand.id}'),
                label: t('common.save'),
                variant: DashButtonVariant.outline,
                onPressed: busy ? null : _saveName,
              ),
          ],
        ),
        if (_nameInvalid)
          Semantics(
            liveRegion: true,
            child: Text(
              t('rewards.tap.nameRequired'),
              style: DashType.small.copyWith(color: c.errorText),
            ),
          ),
      ],
    );

    final till = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs + DashMetrics.hair,
      children: [
        Text(t('rewards.tap.till'), style: label),
        DashSelect<String>(
          key: ValueKey('loyalty-tap-till-${stand.id}'),
          semanticLabel: t('rewards.tap.till'),
          enabled: !busy && !devices.isLoading,
          value: deviceId ?? kEveryTill,
          onChanged: _pickTill,
          options: [
            DashOption(value: kEveryTill, label: t('rewards.tap.everyTill')),
            for (final d in tills) DashOption(value: d.id, label: d.label),
            if (gone)
              DashOption(
                value: deviceId,
                label: t('rewards.tap.tillGone'),
                enabled: false,
              ),
          ],
        ),
        if (gone) Text(t('rewards.tap.tillGoneHint'), style: label),
        if (devices.failedFirst)
          DashErrorState(
            message: errorMessage(devices.error, t),
            retrying: devices.isLoading,
            onRetry: () => ref.invalidate(pmDevicesProvider(stand.branchId)),
          ),
      ],
    );

    final url = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.sm,
        vertical: Space.xs + DashMetrics.hair,
      ),
      decoration: BoxDecoration(
        color: c.muted,
        borderRadius: BorderRadius.circular(Radii.xs),
      ),
      // An address is always left to right, and wraps at any character
      // rather than truncate: what is copied onto the tag must be readable.
      child: Text(
        stand.url,
        textDirection: TextDirection.ltr,
        style: DashType.mono.copyWith(color: c.textPrimary),
      ),
    );
    final copy = DashButton(
      key: ValueKey('loyalty-tap-copy-${stand.id}'),
      label: _copied ? t('qr.copied') : t('qr.copyLink'),
      icon: _copied ? 'check' : 'copy',
      variant: DashButtonVariant.outline,
      size: DashButtonSize.compact,
      onPressed: _copy,
    );

    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.xs),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          if (widget.wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.md,
              children: [
                Expanded(child: name),
                Expanded(child: till),
              ],
            )
          else ...[
            name,
            till,
          ],
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xs + DashMetrics.hair,
            children: [
              Text(t('rewards.tap.address'), style: label),
              if (widget.wide)
                Row(
                  spacing: Space.sm,
                  children: [
                    Expanded(child: url),
                    copy,
                  ],
                )
              else ...[
                url,
                Align(alignment: AlignmentDirectional.centerStart, child: copy),
              ],
            ],
          ),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              DashButton(
                key: ValueKey('loyalty-tap-code-${stand.id}'),
                label: t('rewards.tap.code'),
                icon: 'qr-code',
                variant: DashButtonVariant.outline,
                size: DashButtonSize.compact,
                loading: _codeBusy,
                onPressed: _showCode,
                // A press reads the code: resting on it warms that read.
                onIntent: () => ref.warm(
                  tapStandQrProvider(
                    _qrKey(
                      _paramsNow(
                        ProviderScope.containerOf(context, listen: false),
                      ),
                    ),
                  ),
                ),
              ),
              DashButton(
                key: ValueKey('loyalty-tap-renew-${stand.id}'),
                label: t('rewards.tap.renew'),
                icon: 'refresh-cw',
                variant: DashButtonVariant.outline,
                size: DashButtonSize.compact,
                onPressed: busy ? null : _renew,
              ),
              DashButton(
                key: ValueKey('loyalty-tap-remove-${stand.id}'),
                label: t('common.remove'),
                icon: 'trash-2',
                variant: DashButtonVariant.outline,
                size: DashButtonSize.compact,
                onPressed: busy ? null : _remove,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The card's own frame: its title is the switch itself (what it is, and
/// whether it is on), so it takes no section title above it.
class _TapSection extends StatelessWidget {
  const _TapSection({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DashCard(
    padding: const EdgeInsets.all(Space.lg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: children,
    ),
  );
}
