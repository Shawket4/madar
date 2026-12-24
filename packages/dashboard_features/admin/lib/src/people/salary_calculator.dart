import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/org_errors.dart';
import 'staff_rules.dart';

/// The quick salary calculator beside a monthly salary (`SalaryCalculator`):
/// type the monthly salary, a day rate or an hourly rate and the other two
/// follow, from the rules' working days a month and day length; with a hire
/// date it names the first pay. Only the monthly figure is saved; the boxes
/// read Arabic digits and separators. Until the rules are read only the
/// monthly box is open: a guessed month length would save a wrong salary.
class SalaryCalculator extends ConsumerStatefulWidget {
  const SalaryCalculator({
    required this.label,
    required this.monthly,
    required this.onMonthly,
    this.hireDate,
    this.placeholder,
    this.onlyOpenPeriod = false,
    this.errorText,
    this.description,
    this.enabled = true,
    super.key,
  });

  final String label;
  final bool enabled;

  /// The monthly salary as typed, in EGP.
  final String monthly;
  final ValueChanged<String> onMonthly;

  /// Names the first pay when given.
  final String? hireDate;
  final String? placeholder;

  /// Name the first pay only while that period hasn't ended.
  final bool onlyOpenPeriod;
  final String? errorText;
  final String? description;

  @override
  ConsumerState<SalaryCalculator> createState() => _SalaryCalculatorState();
}

class _SalaryCalculatorState extends ConsumerState<SalaryCalculator> {
  /// What was typed into the day or hour box, kept as typed while it is the
  /// source.
  ({bool daily, String text})? _typed;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    // The rules (stale 60 s on the web): the business's, when readable.
    final rules = ref.watch(staffAttendanceSettingsProvider);
    final s = rules.value;
    final days = s != null && s.workingDaysPerMonth != 0
        ? s.workingDaysPerMonth
        : defaultPayBasis.workingDays;
    final PayBasis basis = (
      workingDays: days,
      dayMinutes: s != null && s.limitDayHours != 0
          ? (s.limitDayHours * 60).round()
          : defaultPayBasis.dayMinutes,
    );
    final startDay = s != null && s.periodStartDay != 0 ? s.periodStartDay : 1;

    final m = readPounds(widget.monthly);
    final r = m == null || s == null ? null : ratesFrom(basis, monthly: m);
    final typed = _typed;
    final dailyText = typed != null && typed.daily
        ? typed.text
        : r == null
        ? ''
        : egpText(r.daily);
    final hourlyText = typed != null && !typed.daily
        ? typed.text
        : r == null
        ? ''
        : egpText(r.hourly);

    void fromRate(bool daily, String text) {
      setState(() => _typed = (daily: daily, text: text));
      final p = readPounds(text);
      // What is no rate is no salary either: the form refuses the text, never
      // saves "no salary".
      if (p == null) return widget.onMonthly(text.trim());
      final rr = daily
          ? ratesFrom(basis, daily: p)
          : ratesFrom(basis, hourly: p);
      widget.onMonthly(egpText(rr.monthly));
    }

    final hire = widget.hireDate;
    final first = m != null && s != null && isIsoDate(hire)
        ? firstPay(m, hire!, startDay)
        : null;
    // "While that period is open" on the shop's day, not UTC's: from
    // midnight to 02:00/03:00 Cairo the two differ (FDASH-U6).
    final today = dashYmd(context.dashFormats.today());
    final showFirst =
        first != null &&
        (!widget.onlyOpenPeriod || first.to.compareTo(today) >= 0);

    Widget box(
      String label,
      String value,
      ValueChanged<String> onChanged, {
      String? placeholder,
      String? error,
      bool open = true,
    }) => DashFormField<String>(
      label: label,
      errorText: error ?? dashNumberProblem(context, value),
      builder: (context, invalid) => DashTextInput(
        value: value,
        semanticLabel: label,
        placeholder: placeholder,
        invalid: invalid,
        enabled: widget.enabled && open,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: dashAmountInput,
        textDirection: TextDirection.ltr,
        onChanged: onChanged,
      ),
    );

    final boxes = [
      box(
        widget.label,
        widget.monthly,
        (v) {
          setState(() => _typed = null);
          widget.onMonthly(v);
        },
        placeholder: widget.placeholder,
        error: widget.errorText,
      ),
      box(
        t('dawam.dailyRateEgp'),
        dailyText,
        (v) => fromRate(true, v),
        open: s != null,
      ),
      box(
        t('dawam.hourlyRateEgp'),
        hourlyText,
        (v) => fromRate(false, v),
        open: s != null,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        // `sm:grid-cols-3`: three across from the web's `sm` window up.
        if (MediaQuery.sizeOf(context).width >= DashBreakpoints.sm)
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: Space.md,
            children: [for (final b in boxes) Expanded(child: b)],
          )
        else
          ...boxes,
        if (s != null)
          Text(
            t(
              'dawam.salaryBasis',
              args: {
                'days': jsNumber(basis.workingDays),
                'hours': jsNumber(basis.dayMinutes / 60),
              },
            ),
            style: DashType.small.copyWith(color: c.textSecondary),
          )
        else if (rules.hasError)
          Wrap(
            spacing: Space.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${t('staff.rulesLoadError')}: ${orgErrorWords(rules.error, t)}',
                style: DashType.small.copyWith(color: c.danger),
              ),
              DashButton(
                label: t('common.retry'),
                variant: DashButtonVariant.ghost,
                loading: rules.isLoading,
                onPressed: () =>
                    ref.invalidate(staffAttendanceSettingsProvider),
              ),
            ],
          ),
        if (showFirst)
          Text(
            t(
              'dawam.firstPay',
              args: {
                'from': f.fmtDate(first.from),
                'to': f.fmtDate(first.to),
                'amount': f.fmtMoney(first.piastres),
              },
            ),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
        if (widget.description != null)
          Text(
            widget.description!,
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}
