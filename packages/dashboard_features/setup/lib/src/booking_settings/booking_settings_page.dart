/// `/settings/bookings` (web `features/bookings/booking-rules-pane.tsx`): the
/// booking rules of the top bar's branch, as one form with one Save: the
/// online switch, the weekly hours and days off, times and tables, and the
/// limits online. There is no business-wide default: a branch with no rules
/// takes no online bookings, the safe state for a room nobody has set up.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart' show BookingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/field_grid.dart';
import '../shared/ruled_list.dart';
import 'booking_settings_data.dart';

/// The skeleton (`h-96`), a weekday's name (`w-32`) and the day-off picker.
const double _skeleton = Space.xxl * 12;
const double _dayName = Space.xxl * 4;
const double _datePicker = Space.xxl * 5 + Space.xl;

/// A day off's remove glyph (the web's `size-3`).
const double _removeIcon = 12;

class BookingSettingsPage extends ConsumerWidget {
  const BookingSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final branchId = ref.watch(scopeProvider.select((s) => s.branchId));
    if (!authz.ready && authz.error != null) return const AuthzLoadError();
    if (authz.ready && !mayEditBookingRules(authz)) {
      return Restricted(
        title: t('nav.bookings'),
        who: t('bookings.rulesNoAccess'),
      );
    }
    return DashPageScope(
      branch: true,
      dates: false,
      child: DashListPage(
        title: t('nav.bookings'),
        description: t('bookings.settingsHint'),
        child: branchId == null
            ? DashPickBranch(
                key: const ValueKey('bkg-pick-branch'),
                title: t('bookings.pickBranchRules'),
                hint: t('settings.bookingsPerBranch'),
              )
            : authz.ready
            ? _rules(ref, t, branchId)
            : const _Loading(),
      ),
    );
  }

  Widget _rules(WidgetRef ref, Translator t, String branchId) {
    final q = ref.watch(bookingRulesProvider(branchId));
    if (q.failedFirst) {
      return DashErrorState(
        key: const ValueKey('bkg-failed'),
        message: errorMessage(q.error, t),
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(bookingRulesProvider(branchId)),
      );
    }
    final saved = q.value;
    return saved == null
        ? const _Loading()
        : BookingRulesForm(key: ValueKey(branchId), saved: saved);
  }
}

class _Loading extends ConsumerWidget {
  const _Loading();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Semantics(
    key: const ValueKey('bkg-loading'),
    label: ref.watch(tProvider)('common.loading'),
    child: const DashSkeleton(height: _skeleton, radius: Radii.card),
  );
}

class BookingRulesForm extends ConsumerStatefulWidget {
  const BookingRulesForm({required this.saved, super.key});

  final BookingSettings saved;

  @override
  ConsumerState<BookingRulesForm> createState() => _BookingRulesFormState();
}

class _BookingRulesFormState extends ConsumerState<BookingRulesForm> {
  static const _same = DeepCollectionEquality();

  /// The rules as edited (the settings' JSON); null = as saved, so a fresh
  /// read (a `booking.*` event) shows until something is typed.
  Map<String, Object?>? _draft;
  DateTime? _dayOff;
  bool _busy = false;
  String? _failed;

  /// Save was pressed: from then on a refused field says why.
  bool _tried = false;

  Map<String, Object?> get _saved =>
      Map.of(bookingSettingsBody(widget.saved.toJson()).toJson());

  Map<String, Object?> get _s => _draft ?? _saved;

  void _set(String key, Object? value) => setState(() {
    final next = {..._s, key: value};
    // While a save runs, back to what was there before it is a change too.
    _draft = !_busy && _same.equals(next, _saved) ? null : next;
  });

  List<Map<String, Object?>> get _hours => [
    for (final h in _s['hours']! as List) Map<String, Object?>.from(h as Map),
  ];

  void _setHours(int dow, ({String open, String close})? times) => _set(
    'hours',
    [
      for (final h in _hours)
        if (h['dow'] != dow) h,
      if (times != null) {'dow': dow, 'open': times.open, 'close': times.close},
    ]..sort((a, b) => (a['dow']! as int).compareTo(b['dow']! as int)),
  );

  Future<void> _save() async {
    final t = ref.read(tProvider);
    final draft = _s;
    if (bookingRulesErrors(draft).isNotEmpty) {
      setState(() {
        _tried = true;
        _failed = t('bookings.fixMarked');
      });
      return;
    }
    final api = ref.read(apiProvider).bookings;
    // Read before the await: the pages that show the rules read them again
    // even if this one closes mid-save.
    final bus = ref.read(realtimeBusProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await api.putBookingSettings(body: bookingSettingsBody(draft));
      bus.invalidate(BookingSettingsPaths.invalidated);
      await container
          .read(bookingRulesProvider(widget.saved.branchId).future)
          .then((_) {}, onError: (_) {});
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = errorMessage(e, t);
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _tried = false;
      // A rule changed while the save ran stays, still to be saved.
      if (_same.equals(_s, draft)) _draft = null;
    });
    DashToast.success(context, t('common.savedChanges'));
  }

  void _discard() => setState(() {
    _draft = null;
    _failed = null;
    _tried = false;
  });

  Widget _toggle(Translator t, String key, String label, String hint) =>
      DashSwitchField(
        key: ValueKey('bkg-$key'),
        label: label,
        description: hint,
        value: _s[key] == true,
        onChanged: (v) => _set(key, v),
      );

  /// [empty]: it may be left blank, and what a blank does.
  Widget _number(
    String key,
    String label, {
    required int min,
    int? max,
    int step = 1,
    String? hint,
    String? empty,
    String? suffix,
  }) => DashNumberField(
    key: ValueKey('bkg-$key'),
    label: label,
    value: (_s[key] as num?)?.toDouble(),
    onChanged: (v) {
      if (v != null || empty != null) _set(key, dashWhole(v));
    },
    min: min.toDouble(),
    max: max?.toDouble(),
    step: step.toDouble(),
    decimals: 0,
    suffix: suffix,
    allowEmpty: empty != null,
    emptyLabel: empty,
    description: hint,
    errorText: _error(key),
  );

  /// Why [key] is refused, once Save was pressed.
  String? _error(String key) {
    final why = _tried ? bookingRulesErrors(_s)[key] : null;
    return why == null ? null : ref.read(tProvider)(why);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final min = t('bookings.unitMin');

    return Column(
      key: const ValueKey('bkg-form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        DashFormSection(
          title: t('bookings.sectionOnline'),
          children: [
            _toggle(
              t,
              'enabled',
              t('bookings.enabled'),
              t('bookings.enabledHint'),
            ),
            _toggle(
              t,
              'require_otp',
              t('bookings.requireOtp'),
              t('bookings.requireOtpHint'),
            ),
          ],
        ),
        DashFormSection(
          title: t('bookings.hours'),
          hint: t('bookings.hoursHint'),
          children: [_week(t, _error('hours')), _daysOff(t)],
        ),
        DashFormSection(
          title: t('bookings.sectionTables'),
          children: [
            FieldGrid(
              children: [
                DashFormField<int>(
                  label: t('bookings.slot'),
                  builder: (context, _) => Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DashSegmentedControl<int>(
                      key: const ValueKey('bkg-slot_minutes'),
                      semanticLabel: t('bookings.slot'),
                      value: _s['slot_minutes']! as int,
                      onChanged: (v) => _set('slot_minutes', v),
                      options: [
                        for (final m in const [15, 30, 60])
                          DashOption(value: m, label: '$m $min'),
                      ],
                    ),
                  ),
                ),
                _number(
                  'default_duration_minutes',
                  t('bookings.defaultDuration'),
                  min: 15,
                  max: 600,
                  step: 15,
                  suffix: min,
                ),
                _number(
                  'hold_minutes',
                  t('bookings.hold'),
                  min: 0,
                  max: 180,
                  step: 5,
                  suffix: min,
                  hint: t('bookings.holdHint'),
                ),
                _number(
                  'auto_no_show_minutes',
                  t('bookings.autoNoShow'),
                  min: 5,
                  max: 240,
                  step: 5,
                  suffix: min,
                  empty: t('bookings.autoNoShowEmpty'),
                ),
              ],
            ),
          ],
        ),
        if (widget.saved.usualStayMinutes != null)
          DashFormSection(
            title: t('bookings.sectionStay'),
            hint: t('bookings.sectionStayHint'),
            children: [
              FieldGrid(
                children: [
                  _number(
                    'usual_stay_minutes',
                    t('bookings.usualStay'),
                    min: 15,
                    max: 600,
                    step: 15,
                    suffix: min,
                    hint: t('bookings.usualStayHint'),
                  ),
                  _number(
                    'clearing_minutes',
                    t('bookings.clearing'),
                    min: 0,
                    max: 120,
                    step: 5,
                    suffix: min,
                  ),
                  _number(
                    'early_warning_minutes',
                    t('bookings.earlyWarning'),
                    min: 0,
                    max: 120,
                    step: 5,
                    suffix: min,
                    hint: t('bookings.earlyWarningHint'),
                  ),
                ],
              ),
            ],
          ),
        DashFormSection(
          title: t('bookings.sectionLimits'),
          children: [
            FieldGrid(
              children: [
                _number('min_party', t('bookings.minParty'), min: 1),
                _number(
                  'max_party',
                  t('bookings.maxParty'),
                  min: 1,
                  hint: t('bookings.maxPartyHint'),
                ),
                _number(
                  'lead_time_minutes',
                  t('bookings.leadTime'),
                  min: 0,
                  step: 15,
                  suffix: min,
                  hint: t('bookings.leadTimeHint'),
                ),
                _number(
                  'horizon_days',
                  t('bookings.horizon'),
                  min: 1,
                  max: 365,
                  suffix: t('bookings.unitDays'),
                ),
                _number(
                  'max_covers_per_slot',
                  t('bookings.coversCap'),
                  min: 1,
                  empty: t('bookings.coversCapEmpty'),
                ),
                _number(
                  'reminder_lead_minutes',
                  t('bookings.reminder'),
                  min: 15,
                  max: 2880,
                  step: 15,
                  suffix: min,
                  empty: t('bookings.reminderEmpty'),
                ),
              ],
            ),
          ],
        ),
        DashSaveBar(
          dirty: _draft != null,
          busy: _busy,
          onSave: _save,
          onDiscard: _discard,
          error: _failed,
        ),
      ],
    );
  }

  Widget _week(Translator t, String? error) {
    final c = context.madarColors;
    final arabic = ref.watch(formatProvider).isArabic;
    final hours = {for (final h in _hours) h['dow']! as int: h};
    return RuledList(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.md,
        vertical: Space.xs,
      ),
      children: [
        for (final dow in bookingDows)
          Wrap(
            key: ValueKey('bkg-hours-$dow'),
            spacing: Space.md,
            runSpacing: Space.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: _dayName,
                child: DashCheckboxField(
                  label: bookingDayName(dow, arabic: arabic),
                  value: hours[dow] != null,
                  onChanged: (on) => _setHours(
                    dow,
                    on ? (open: '12:00', close: '23:00') : null,
                  ),
                ),
              ),
              if (hours[dow] case final h?)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _hoursWidth),
                  child: DashTimeRangeField(
                    startKey: ValueKey('bkg-open-$dow'),
                    endKey: ValueKey('bkg-close-$dow'),
                    start: h['open']! as String,
                    end: h['close']! as String,
                    startLabel: t('inputs.start'),
                    endLabel: t('inputs.end'),
                    groupLabel: bookingDayName(dow, arabic: arabic),
                    hideLabels: true,
                    summary: false,
                    error: h['open'] == '' || h['close'] == '' ? error : null,
                    onChanged: (open, close) =>
                        _setHours(dow, (open: open, close: close)),
                  ),
                )
              else
                Text(
                  t('bookings.closed'),
                  style: DashType.body.copyWith(color: c.textSecondary),
                ),
            ],
          ),
      ],
    );
  }

  /// Days the site offers no times on; staff can still book by hand.
  Widget _daysOff(Translator t) {
    final days = (_s['blackout_dates']! as List).cast<String>();
    final picked = _dayOff == null ? null : dashYmd(_dayOff!);
    return DashFormField<Object?>(
      label: t('bookings.blackouts'),
      description: t('bookings.blackoutsHint'),
      builder: (context, _) => Wrap(
        spacing: Space.sm,
        runSpacing: Space.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final d in days)
            _DayOff(
              key: ValueKey('bkg-blackout-$d'),
              text: ref.watch(formatProvider).fmtDate('${d}T12:00:00Z'),
              removeLabel: t('bookings.removeDay', args: {'date': d}),
              onRemove: () => _set('blackout_dates', [
                for (final x in days)
                  if (x != d) x,
              ]),
            ),
          SizedBox(
            width: _datePicker,
            child: DashDateField(
              key: const ValueKey('bkg-blackout-date'),
              value: _dayOff,
              // Today is the branch zone's (the kit's default).
              disablePast: true,
              placeholder: t('bookings.addBlackout'),
              semanticLabel: t('bookings.addBlackout'),
              onChanged: (d) => setState(() => _dayOff = d),
            ),
          ),
          DashButton(
            key: const ValueKey('bkg-blackout-add'),
            label: t('common.add'),
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            onPressed: picked == null || days.contains(picked)
                ? null
                : () {
                    _set('blackout_dates', [...days, picked]..sort());
                    setState(() => _dayOff = null);
                  },
          ),
        ],
      ),
    );
  }
}

/// Two time boxes beside each other.
const double _hoursWidth = 320;

/// A day off with its ×.
class _DayOff extends StatelessWidget {
  const _DayOff({
    required this.text,
    required this.removeLabel,
    required this.onRemove,
    super.key,
  });

  final String text;
  final String removeLabel;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Container(
      padding: const EdgeInsetsDirectional.only(start: Space.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(color: c.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, style: DashType.small.copyWith(color: c.textPrimary)),
          DashIconButton(
            icon: 'x',
            semanticLabel: removeLabel,
            iconSize: _removeIcon,
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
