/// Links & QR codes › Menu (no prices) (web `links/admin/
/// menu-display-section.tsx`): the menu at its own address without prices, on
/// every plan. One form, one Save; the address and its code under it.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show MenuDisplayInput, MenuDisplaySettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show linkOpenerProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../qr/live_qr_dialog.dart';
import '../qr/qr_providers.dart' show QrCodeRef, QrKind;
import '../shared/field_grid.dart';
import 'links_data.dart' show codeUnitLimit;
import 'links_providers.dart';

/// Matches the server's limit (`orgs::menu_display::MAX_TITLE_CHARS`).
const int maxMenuTitle = 60;

/// The branch picker's "no pick" value: the shop's first branch.
const String menuDisplayDefaultBranch = '__default__';

/// The section's fixed sizes: the loading bar (`h-56`) and the picker
/// (`sm:w-80`).
abstract final class MenuDisplayMetrics {
  static const double loading = 224;
  static const double picker = 320;
}

class MenuDisplaySection extends ConsumerWidget {
  const MenuDisplaySection({required this.orgId, super.key});

  final String orgId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(menuDisplayProvider(orgId));
    if (q.awaitingFirst) {
      return const DashSkeleton(
        key: ValueKey('menu-display-loading'),
        height: MenuDisplayMetrics.loading,
        radius: Radii.card,
      );
    }
    if (q.failedFirst) {
      // Divergence: the web keeps its skeleton on a failed read; here the
      // section says so and offers Retry.
      final t = ref.watch(tProvider);
      return DashErrorState(
        key: const ValueKey('menu-display-error'),
        title: t('common.loadFailed'),
        message: errorMessage(q.error, t),
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(menuDisplayProvider(orgId)),
      );
    }
    return MenuDisplayForm(
      key: ValueKey('menu-display-$orgId'),
      orgId: orgId,
      saved: q.requireValue,
    );
  }
}

class MenuDisplayForm extends ConsumerStatefulWidget {
  const MenuDisplayForm({required this.orgId, required this.saved, super.key});

  final String orgId;
  final MenuDisplaySettings saved;

  @override
  ConsumerState<MenuDisplayForm> createState() => _MenuDisplayFormState();
}

class _MenuDisplayFormState extends ConsumerState<MenuDisplayForm> {
  /// What the server last answered: the read, then each save's reply (the
  /// web's `setQueryData`).
  late MenuDisplaySettings _saved;
  late bool _enabled;
  late String _titleEn;
  late String _titleAr;
  late String _branch;
  bool _busy = false;
  bool _qrBusy = false;

  /// Bumped on a reseed so the inputs show the saved text.
  int _seedKey = 0;

  @override
  void initState() {
    super.initState();
    _seed(widget.saved);
  }

  void _seed(MenuDisplaySettings s) {
    _saved = s;
    _enabled = s.enabled;
    _titleEn = s.titleEn ?? '';
    _titleAr = s.titleAr ?? '';
    _branch = s.branchId ?? menuDisplayDefaultBranch;
    _seedKey++;
  }

  @override
  void didUpdateWidget(MenuDisplayForm old) {
    super.didUpdateWidget(old);
    if (widget.saved.toString() == old.saved.toString()) return;
    // Fresh data never wipes what is being typed: a field changed here stays.
    final s = widget.saved;
    if (_enabled == _saved.enabled) _enabled = s.enabled;
    if (_titleEn == (_saved.titleEn ?? '')) _titleEn = s.titleEn ?? '';
    if (_titleAr == (_saved.titleAr ?? '')) _titleAr = s.titleAr ?? '';
    if (_branch == (_saved.branchId ?? menuDisplayDefaultBranch)) {
      _branch = s.branchId ?? menuDisplayDefaultBranch;
    }
    _saved = s;
  }

  bool get _dirty =>
      _enabled != _saved.enabled ||
      _titleEn != (_saved.titleEn ?? '') ||
      _titleAr != (_saved.titleAr ?? '') ||
      _branch != (_saved.branchId ?? menuDisplayDefaultBranch);

  String? _clean(String v) {
    final s = v.trim();
    return s.isEmpty ? null : s;
  }

  Future<void> _save() async {
    if (_busy) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).orgs;
    final bus = ref.read(realtimeBusProvider);
    final orgId = widget.orgId;
    final sent = (_enabled, _titleEn, _titleAr, _branch);
    setState(() => _busy = true);
    final MenuDisplaySettings next;
    try {
      next = await api.putMenuDisplay(
        id: orgId,
        body: MenuDisplayInput(
          enabled: _enabled,
          titleEn: _clean(_titleEn),
          titleAr: _clean(_titleAr),
          branchId: _branch == menuDisplayDefaultBranch ? null : _branch,
          explicitNulls: const {'title_en', 'title_ar', 'branch_id'},
        ),
      );
    } on Object catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        DashToast.error(context, errorMessage(e, t));
      }
      return;
    }
    bus.invalidate([menuDisplayPath(orgId)]);
    if (!mounted) return;
    setState(() {
      _busy = false;
      // What was changed while the save ran stays, still to be saved.
      if ((_enabled, _titleEn, _titleAr, _branch) == sent) {
        _seed(next);
      } else {
        _saved = next;
      }
    });
    DashToast.success(context, t('menuDisplay.editor.saved'));
  }

  Future<void> _copy(String url) async {
    final t = ref.read(tProvider);
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } on Object {
      return; // The web says nothing when the clipboard refuses.
    }
    if (mounted) DashToast.success(context, t('links.editor.copied'));
  }

  /// The menu's code, live under the page's output switches.
  Future<void> _showQr() async {
    final t = ref.read(tProvider);
    setState(() => _qrBusy = true);
    try {
      await openLiveQr(
        context,
        ref,
        code: _qrCode,
        title: t('menuDisplay.editor.qrTitle'),
      );
    } finally {
      if (mounted) setState(() => _qrBusy = false);
    }
  }

  QrCodeRef get _qrCode => (
    kind: QrKind.orgMenuDisplay,
    orgId: widget.orgId,
    scopeId: widget.orgId,
    place: null,
  );

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = _saved;
    final firstBranch = s.branches.isEmpty ? null : s.branches.first.name;

    Widget title({
      required String id,
      required String label,
      required String value,
      required String placeholder,
      required TextDirection direction,
      required ValueChanged<String> onChanged,
    }) => DashFormField<String>(
      label: label,
      builder: (context, _) => DashTextInput(
        key: ValueKey('menu-display-$id-$_seedKey'),
        value: value,
        onChanged: onChanged,
        placeholder: placeholder,
        semanticLabel: label,
        maxLength: maxMenuTitle,
        inputFormatters: [codeUnitLimit(maxMenuTitle)],
        textDirection: direction,
        onSubmitted: (_) => _save(),
      ),
    );
    final titleEn = title(
      id: 'title-en',
      label: t('menuDisplay.editor.titleEn'),
      value: _titleEn,
      placeholder: t('menuDisplay.title'),
      direction: TextDirection.ltr,
      onChanged: (v) => setState(() => _titleEn = v),
    );
    final titleAr = title(
      id: 'title-ar',
      label: t('menuDisplay.editor.titleAr'),
      value: _titleAr,
      placeholder: 'المنيو',
      direction: TextDirection.rtl,
      onChanged: (v) => setState(() => _titleAr = v),
    );

    final branch = DashFormField<String>(
      label: t('menuDisplay.editor.branch'),
      description: t('menuDisplay.editor.branchHint'),
      builder: (context, _) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: SizedBox(
          width: MenuDisplayMetrics.picker,
          child: DashSelect<String>(
            key: const ValueKey('menu-display-branch'),
            semanticLabel: t('menuDisplay.editor.branch'),
            value: _branch,
            options: [
              DashOption(
                value: menuDisplayDefaultBranch,
                label: firstBranch != null
                    ? t(
                        'menuDisplay.editor.branchDefaultNamed',
                        args: {'name': firstBranch},
                      )
                    : t('menuDisplay.editor.branchDefault'),
              ),
              for (final b in s.branches)
                DashOption(value: b.id, label: b.name),
            ],
            onChanged: (v) => setState(() => _branch = v),
          ),
        ),
      ),
    );

    final url = s.publicUrl;
    final live = s.enabled;
    final address = DashFormSection(
      title: t('menuDisplay.editor.address'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            if (url != null) ...[
              Container(
                key: const ValueKey('menu-display-url'),
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.md,
                  vertical: Space.sm + DashMetrics.hair,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceAlt,
                  borderRadius: BorderRadius.circular(Radii.xs),
                  border: Border.all(color: c.border),
                ),
                child: Text(
                  url,
                  textDirection: TextDirection.ltr,
                  style: MadarType.num.copyWith(
                    fontWeight: FontWeight.w400,
                    color: c.textPrimary,
                  ),
                ),
              ),
              if (!live)
                Text(
                  t('menuDisplay.editor.offNote'),
                  key: const ValueKey('menu-display-off-note'),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  DashButton(
                    key: const ValueKey('menu-display-copy'),
                    label: t('links.editor.copy'),
                    icon: 'copy',
                    variant: DashButtonVariant.outline,
                    onPressed: () => _copy(url),
                  ),
                  DashButton(
                    key: const ValueKey('menu-display-qr'),
                    label: t('links.editor.qr'),
                    icon: 'qr-code',
                    variant: DashButtonVariant.outline,
                    loading: _qrBusy,
                    onPressed: _qrBusy ? null : _showQr,
                    onIntent: () => ref.warm(qrCodeRead(ref, _qrCode)),
                  ),
                  if (live)
                    DashButton(
                      key: const ValueKey('menu-display-open'),
                      label: t('links.editor.open'),
                      icon: 'external-link',
                      variant: DashButtonVariant.outline,
                      onPressed: () =>
                          ref.read(linkOpenerProvider)(Uri.parse(url)),
                    ),
                ],
              ),
            ] else
              Text(
                t('menuDisplay.editor.noAddress'),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
          ],
        ),
      ],
    );

    return Column(
      key: const ValueKey('menu-display-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        DashFormSection(
          title: t('menuDisplay.editor.title'),
          hint: t('menuDisplay.editor.hint'),
          children: [
            DashSwitchField(
              key: const ValueKey('menu-display-enabled'),
              label: t('menuDisplay.editor.enabled'),
              description: t('menuDisplay.editor.enabledHint'),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            FieldGrid(children: [titleEn, titleAr]),
            branch,
          ],
        ),
        address,
        DashSaveBar(
          dirty: _dirty,
          busy: _busy,
          onSave: _save,
          onDiscard: () => setState(() => _seed(_saved)),
        ),
      ],
    );
  }
}
