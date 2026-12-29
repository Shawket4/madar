/// `/offers/combos/:comboId` (`new` for a new one): one page, one Save
/// (`POST /combos` or `PUT /combos/{id}`), the picked image uploaded after it
/// (the web's `features/combos/combo-page.tsx`):
/// - General: image, names, price, category, descriptions, on/off;
/// - Slots: what the customer picks, with extras and size rules;
/// - Availability: optional windows (days, hours, dates, a branch);
/// - Where it is sold: the one answer for every combo, and the way to branch
///   prices and on/off in Pricing & availability;
/// - Price check: live economics whose warnings never block a Save.
///
/// Without `menu.combos.edit` the page is read-only: every control
/// disabled, no Save, no menu. The form is seeded once per combo: a
/// background refetch never overwrites what is being typed.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dashboard_api/dashboard_api.dart'
    show ApiException, ApiFilePart, Combo, UploadImageMultipart;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../combos/combos_tab.dart' show comboLocation;
import '../offers/offers_tabs.dart';
import '../offers/sold_on.dart';
import '../shared/form_parts.dart';
import '../shared/menu_options.dart';
import '../shared/offers_cache.dart';
import '../shared/windows_editor.dart';
import 'combo_editor_providers.dart';
import 'combo_form.dart';
import 'economics_panel.dart';
import 'slots_editor.dart';

class ComboPage extends ConsumerStatefulWidget {
  const ComboPage({required this.comboId, super.key});

  /// The combo's id, or `new`.
  final String comboId;

  @override
  ConsumerState<ComboPage> createState() => _ComboPageState();
}

class _ComboPageState extends ConsumerState<ComboPage> {
  bool get _isNew => widget.comboId == 'new';

  late ComboDraft _v = ComboDraft.empty();

  /// What "unsaved" is measured against (the loaded or saved combo).
  late ComboDraft _base = _v;
  String? _seededFor;

  /// The loaded combo the form last looked at (a refresh is a new one).
  Combo? _seen;

  /// The picked image, uploaded after the next Save.
  DashPickedFile? _pending;

  /// Bumped to clear the uploader's own preview (after Save or Discard).
  int _imageGen = 0;

  /// Save was pressed: from now on every change re-checks the form.
  bool _submitted = false;
  bool _saving = false;

  /// The price check's body, 450 ms behind the form.
  Map<String, Object?>? _econBody;
  Timer? _econTimer;

  @override
  void dispose() {
    _econTimer?.cancel();
    super.dispose();
  }

  void _seed(Combo c) {
    _v = _base = ComboDraft.fromWire(c);
    _pending = null;
    _seededFor = c.id;
    _econBody = _v.economicsBody();
  }

  void _set(ComboDraft next) {
    setState(() => _v = next);
    _econTimer?.cancel();
    _econTimer = Timer(_econDelay, () {
      if (mounted) setState(() => _econBody = _v.economicsBody());
    });
  }

  bool get _canEdit =>
      ref.read(authzProvider).canEverywhere(Cap.menuCombosEdit);

  /// Nothing typed and no image picked since the form was seeded.
  bool get _untouched =>
      _pending == null && _v.fingerprint() == _base.fingerprint();

  /// Where a save's toasts go: the shell's navigator, which outlives this
  /// page, so a save finished after leaving still says how it went.
  BuildContext _toastContext() => Navigator.of(context).context;

  /// Where Back goes: the list the combo was opened from (Offers or Items,
  /// filters and all), else the combos.
  String _backPath() => ref.dashBackTarget(
    comboLocation(widget.comboId),
    OfferTab.combos.location,
  );

  Future<DashPickedFile?> _pickImage() async {
    final f = await ref.read(fileGatewayProvider).pickImage();
    if (f == null) return null;
    return DashPickedFile(
      bytes: Uint8List.fromList(f.bytes),
      name: f.name,
      mimeType: f.mimeType ?? _mimeOf(f.name),
    );
  }

  Future<void> _submit() async {
    if (!_canEdit || _saving) return;
    // Save is disabled on an existing combo with nothing changed.
    if (!_isNew && _untouched) return;
    final t = ref.read(tProvider);
    setState(() => _submitted = true);
    if (!validateCombo(_v).isEmpty) {
      // Say it, and take the owner to it: a Save that silently does
      // nothing is the worst outcome.
      DashToast.error(context, t('combos.fixErrors'));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) scrollToFirstInvalid(context);
      });
      return;
    }
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    final router = GoRouter.of(context);
    final toast = _toastContext();
    final v = _v;
    final pending = _pending;
    final isNew = _isNew;
    setState(() => _saving = true);
    try {
      final saved = isNew
          ? await api.menu.createCombo(body: v.toWire())
          : await api.menu.updateCombo(id: widget.comboId, body: v.toWire());
      if (pending != null) {
        try {
          await api.uploads.uploadMenuItemImage(
            menuItemId: saved.id,
            body: UploadImageMultipart(
              image: ApiFilePart(
                field: 'image',
                filename: pending.name,
                bytes: pending.bytes,
                contentType: pending.mimeType,
              ),
            ),
          );
        } on Object catch (e) {
          if (toast.mounted) {
            DashToast.error(
              toast,
              t('combos.imageFailed', args: {'error': errorMessage(e, t)}),
            );
          }
        }
      }
      if (mounted) {
        setState(() {
          _base = ComboDraft.fromWire(saved);
          // What was changed while the save ran stays, still to be saved.
          _v = _v.keptOver(_base, sent: v);
          _econBody = _v.economicsBody();
          _seededFor = saved.id;
          // The refresh this save triggers brings the same combo back.
          if (!isNew) _seen = ref.read(comboProvider(widget.comboId)).value;
          if (identical(_pending, pending)) {
            _pending = null;
            _imageGen++;
          }
          _submitted = false;
        });
      }
      if (toast.mounted) {
        DashToast.success(
          toast,
          isNew ? t('combos.created') : t('common.savedChanges'),
        );
      }
      // The web's query client refetches even if the page is gone.
      bus.invalidate(combosInvalidationPrefixes);
      if (!isNew) return;
      // Drawn saved first, so leaving asks nothing.
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) {
        final to = comboLocation(saved.id);
        ref.dashOpenedFrom(context, to);
        router.go(to);
      }
    } on Object catch (e) {
      if (toast.mounted) DashToast.error(toast, _saveErrorText(e, v, t));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _discard(Combo? loaded) {
    _econTimer?.cancel();
    setState(() {
      if (loaded == null) {
        _v = _base = ComboDraft.empty();
        _pending = null;
        _econBody = null;
      } else {
        _seed(loaded);
      }
      _imageGen++;
      _submitted = false;
    });
  }

  Future<void> _remove() async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('combos.deleteTitle', args: {'name': _v.name}),
      text: t('combos.deleteBody'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    final toast = _toastContext();
    final router = GoRouter.of(context);
    try {
      await api.menu.deleteMenuItem(id: widget.comboId);
      // The web's query client refetches even if the page is gone.
      bus.invalidate(combosInvalidationPrefixes);
      if (toast.mounted) DashToast.success(toast, t('combos.deleted'));
      if (!mounted) return;
      // The record is gone: nothing left to warn about losing.
      setState(() {
        _base = _v;
        _pending = null;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) router.go(_backPath());
    } on Object catch (e) {
      if (toast.mounted) DashToast.error(toast, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.menuCombosEdit)),
    );
    // A combo is deleted as a menu item.
    final canDelete =
        canEdit &&
        ref.watch(
          authzProvider.select((a) => a.canEverywhere(Cap.menuItemsDelete)),
        );
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final menu = ref.watch(menuOptionsProvider);

    Combo? loaded;
    AsyncValue<Combo>? q;
    if (!_isNew) {
      final read = ref.watch(comboProvider(widget.comboId));
      q = read;
      loaded = read.value;
      if (loaded != null && _seededFor != loaded.id) {
        _seed(loaded);
        _seen = loaded;
      } else if (loaded != null && !identical(loaded, _seen)) {
        // A refresh landed: an untouched form follows it (equal data never
        // re-seeds); anything typed is kept.
        _seen = loaded;
        if (_untouched &&
            ComboDraft.fromWire(loaded).fingerprint() != _base.fingerprint()) {
          _seed(loaded);
        }
      }
    }

    final v = _v;
    final e = _submitted ? validateCombo(v) : const ComboErrors();
    final ro = !canEdit;
    final dirty = _pending != null || v.fingerprint() != _base.fingerprint();

    final title = v.name.trim().isNotEmpty
        ? v.name.trim()
        : (_isNew ? t('combos.new') : t('combos.untitled'));
    final pills = Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      children: [
        DashStatusPill(
          label: t(
            isFixedDraft(v.slots) ? 'combos.fixedBundle' : 'combos.mealDeal',
          ),
          tone: DashTone.info,
          small: true,
        ),
        if (!v.isActive)
          DashStatusPill(label: t('common.inactive'), small: true),
        if (ro) DashStatusPill(label: t('combos.readOnly'), small: true),
      ],
    );

    void onSubmit() => unawaited(_submit());

    Widget input({
      required String label,
      required String value,
      required ValueChanged<String> onChanged,
      String? error,
      String? hint,
      bool rtl = false,
      bool money = false,
      bool area = false,
    }) => LabelledField(
      label: label,
      error: error == null ? null : t(error),
      hint: hint,
      child: DashTextInput(
        value: value,
        onChanged: onChanged,
        semanticLabel: label,
        invalid: error != null,
        enabled: canEdit,
        textDirection: rtl
            ? TextDirection.rtl
            : (money ? TextDirection.ltr : null),
        keyboardType: money
            ? const TextInputType.numberWithOptions(decimal: true)
            : null,
        mono: money,
        maxLines: area ? null : 1,
        minLines: area ? 2 : null,
        textInputAction: area ? null : TextInputAction.done,
        onSubmitted: area ? null : (_) => onSubmit(),
      ),
    );

    final fields = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.lg,
      children: [
        FieldGrid(
          children: [
            input(
              label: t('combos.name'),
              value: v.name,
              error: e.name,
              onChanged: (s) => _set(_v.copyWith(name: s)),
            ),
            input(
              label: t('combos.nameAr'),
              value: v.nameAr,
              rtl: true,
              onChanged: (s) => _set(_v.copyWith(nameAr: s)),
            ),
          ],
        ),
        FieldGrid(
          children: [
            input(
              label: t('combos.price'),
              value: v.price,
              error: e.price,
              hint: t('combos.priceHint'),
              money: true,
              onChanged: (s) => _set(_v.copyWith(price: s)),
            ),
            LabelledField(
              label: t('combos.col.category'),
              hint: t('combos.categoryHint'),
              child: DashSelect<String>(
                options: [
                  DashOption(value: '', label: t('combos.noCategory')),
                  for (final cat in menu.categories)
                    DashOption(value: cat.id, label: cat.name),
                ],
                value: v.categoryId,
                onChanged: (id) => _set(_v.copyWith(categoryId: id)),
                semanticLabel: t('combos.col.category'),
                enabled: canEdit,
              ),
            ),
          ],
        ),
        FieldGrid(
          children: [
            input(
              label: t('combos.description'),
              value: v.description,
              area: true,
              onChanged: (s) => _set(_v.copyWith(description: s)),
            ),
            input(
              label: t('combos.descriptionAr'),
              value: v.descriptionAr,
              area: true,
              rtl: true,
              onChanged: (s) => _set(_v.copyWith(descriptionAr: s)),
            ),
          ],
        ),
        BoxedField(
          child: SwitchLine(
            label: t('combos.active'),
            hint: t('combos.activeHint'),
            value: v.isActive,
            enabled: canEdit,
            onChanged: (on) => _set(_v.copyWith(isActive: on)),
          ),
        ),
      ],
    );

    final image = DashImageUploader(
      key: ValueKey('combo-image-$_imageGen'),
      value: loaded?.imageUrl,
      hint: t('menu.imageHint'),
      enabled: canEdit,
      onPick: _pickImage,
      onUpload: (file) async {
        setState(() => _pending = file);
        return null;
      },
      onRemove: _pending == null
          ? null
          : () async => setState(() => _pending = null),
    );

    final general = DashFormSection(
      title: t('combos.sections.general'),
      children: [
        LayoutBuilder(
          builder: (context, box) => box.maxWidth >= _imageBesideWidth
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Space.xl,
                  children: [
                    image,
                    Expanded(child: fields),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.xl,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: image,
                    ),
                    fields,
                  ],
                ),
        ),
      ],
    );

    final slots = DashFormSection(
      title: t('combos.sections.slots'),
      hint: t('combos.sections.slotsDesc'),
      children: [
        SlotsEditor(
          value: v.slots,
          onChanged: (s) => _set(_v.copyWith(slots: s)),
          menu: menu,
          errors: e,
          enabled: canEdit,
          onSubmit: onSubmit,
        ),
      ],
    );

    final availability = DashFormSection(
      title: t('combos.sections.availability'),
      hint: t('combos.sections.availabilityDesc'),
      children: [
        InvalidOr(
          invalid: e.windows.any((w) => w != null && !w.isEmpty),
          child: WindowsEditor(
            value: v.windows,
            onChanged: (w) => _set(_v.copyWith(windows: w)),
            branches: [for (final b in menu.branches) (id: b.id, name: b.name)],
            errors: e.windows,
            enabled: canEdit,
          ),
        ),
      ],
    );

    final where = DashFormSection(
      title: t('combos.sections.branches'),
      children: [
        const SoldOnPanel(),
        _LinkRow(
          label: t('combos.branches.pricing'),
          hint: t('combos.branches.pricingHint'),
          to: '/menu/pricing',
        ),
      ],
    );

    final econBody = _econBody;
    final priceCheck = ComboPriceCheck(
      requestKey: econBody == null
          ? null
          : comboEconomicsKey(econBody, branchId),
      branchLabel: branchId == null
          ? t('combos.econ.orgPrices')
          : (menu.branchName(branchId) ?? '—'),
      itemName: menu.itemName,
      slotName: (id) {
        for (final s in v.slots) {
          if (s.id == id && s.name.isNotEmpty) return s.name;
        }
        return null;
      },
    );

    final sections = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xl,
      children: [
        general,
        slots,
        availability,
        where,
        if (canEdit)
          DashSaveBar(
            dirty: dirty,
            busy: _saving,
            onSave: onSubmit,
            onDiscard: () => _discard(loaded),
            isNew: _isNew,
            label: _isNew ? t('combos.create') : null,
          ),
      ],
    );
    // A new combo goes on to its own page once saved: nothing typed meanwhile
    // could be kept.
    final locked = _isNew && _saving;
    final form = ExcludeFocus(
      excluding: locked,
      child: AbsorbPointer(absorbing: locked, child: sections),
    );
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;

    return DashPageScope(
      // The price check reads the branch's prices.
      branch: true,
      dates: false,
      child: DashRecordPage(
        back: DashBack(
          to: _backPath(),
          label: t('offers.tabs.combos'),
          onBack: () => context.go(_backPath()),
        ),
        title: title,
        status: pills,
        more: [
          if (!_isNew && canDelete)
            DashAct(
              label: t('common.delete'),
              icon: 'trash-2',
              danger: true,
              run: () => unawaited(_remove()),
            ),
        ],
        loading: q != null && loaded == null,
        error: loaded == null && (q?.failedFirst ?? false) ? q!.error : null,
        onRetry: () => ref.invalidate(comboProvider(widget.comboId)),
        retrying: q?.isLoading ?? false,
        child: Flex(
          direction: wide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: wide
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.stretch,
          mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min,
          spacing: Space.xl,
          children: [
            if (wide) Expanded(child: form) else form,
            if (wide)
              SizedBox(width: _asideWidth, child: priceCheck)
            else
              priceCheck,
          ],
        ),
      ),
    );
  }

  /// The price check's column (`20rem`).
  static const double _asideWidth = 320;

  /// The image sits beside the fields from this column width.
  static const double _imageBesideWidth = 640;

  /// The price check asks this long after the form stops changing.
  static const Duration _econDelay = Duration(milliseconds: 450);
}

/// A refused Save in the page's words: `COMBO_SLOT_INVALID {slot_index}`
/// names the slot from the form; anything else is the server's.
String _saveErrorText(Object e, ComboDraft v, Translator t) {
  if (e is ApiException && e.code == 'COMBO_SLOT_INVALID') {
    final details = e.details;
    final vars = details is Map ? details['vars'] : null;
    final idx = vars is Map ? vars['slot_index'] : null;
    if (idx is int) {
      final name = idx >= 0 && idx < v.slots.length ? v.slots[idx].name : '';
      return t(
        'errors.codes.COMBO_SLOT_INVALID',
        args: {
          'slot': name.isNotEmpty
              ? name
              : t('combos.slots.slotN', args: {'n': idx + 1}),
        },
      );
    }
  }
  return errorMessage(e, t);
}

String _mimeOf(String name) => switch (name.split('.').last.toLowerCase()) {
  'png' => 'image/png',
  'jpg' || 'jpeg' => 'image/jpeg',
  'webp' => 'image/webp',
  'gif' => 'image/gif',
  _ => 'application/octet-stream',
};

/// A row that leads to another page: its name, a quiet line, an arrow.
class _LinkRow extends ConsumerWidget {
  const _LinkRow({required this.label, required this.hint, required this.to});

  final String label;
  final String hint;

  /// The page it opens, warmed on intent.
  final String to;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return DashPressable(
      onTap: () => context.go(to),
      to: to,
      semanticLabel: '$label, $hint',
      excludeChildSemantics: true,
      pressScale: false,
      builder: (context, s) {
        final radius = BorderRadius.circular(Radii.card);
        return Container(
          foregroundDecoration: dashFocusRing(context, s, radius),
          decoration: BoxDecoration(
            color: s.highlighted ? c.hover : null,
            borderRadius: radius,
            border: Border.all(color: c.hairline),
          ),
          padding: const EdgeInsetsDirectional.all(Space.md),
          child: Row(
            spacing: Space.md,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                    HintLine(hint),
                  ],
                ),
              ),
              DashIcon(DashIcon.arrowForward(context), color: c.textSecondary),
            ],
          ),
        );
      },
    );
  }
}
