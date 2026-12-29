import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data_text.dart';
import 'controls.dart';
import 'dates.dart';
import 'foundation/l10n.dart';
import 'foundation/press.dart';
import 'foundation/tokens.dart';
import 'select.dart';
import 'time.dart';

/// Validates a field's current value: an error sentence, or null.
typedef DashValidator<V> = String? Function(V value);

/// The frame of a form field (the web's `FormItem`): a 14/500 label (red
/// when the field is wrong), the control, then either the error under it
/// (14, readable red) or a quiet description.
///
/// Give [validator] to take part in a surrounding [Form]: `Form.validate()`
/// shows its sentence under the field, and after that every change
/// re-checks (the web's react-hook-form `reValidateMode: onChange`).
/// [errorText] — a server's 422 for this field — wins over the validator.
class DashFormField<V> extends StatefulWidget {
  const DashFormField({
    required this.builder,
    this.label,
    this.description,
    this.errorText,
    this.validator,
    this.value,
    this.requiredMark = false,
    this.optionalText,
    this.labelTrailing,
    this.inlineLabel = false,
    super.key,
  });

  /// The control; `invalid` is true while an error is showing.
  final Widget Function(BuildContext context, bool invalid) builder;
  final String? label;
  final String? description;
  final String? errorText;
  final DashValidator<V>? validator;

  /// The value the validator checks.
  final V? value;

  /// A red asterisk after the label.
  final bool requiredMark;

  /// A muted word after the label ("Optional").
  final String? optionalText;
  final Widget? labelTrailing;

  /// Label beside the control (a switch, a checkbox row) instead of above.
  final bool inlineLabel;

  @override
  State<DashFormField<V>> createState() => _DashFormFieldState<V>();
}

class _DashFormFieldState<V> extends State<DashFormField<V>> {
  final _key = GlobalKey<FormFieldState<V>>();

  @override
  Widget build(BuildContext context) {
    if (widget.validator == null) return _frame(context, widget.errorText);
    return FormField<V>(
      key: _key,
      initialValue: widget.value,
      validator: (_) => widget.validator!(widget.value as V),
      builder: (state) {
        if (state.value != widget.value) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final s = _key.currentState;
            if (s == null) return;
            final had = s.hasError;
            s.didChange(widget.value);
            if (had) s.validate();
          });
        }
        return _frame(context, widget.errorText ?? state.errorText);
      },
    );
  }

  Widget _frame(BuildContext context, String? error) {
    final c = context.madarColors;
    final invalid = error != null && error.isNotEmpty;
    final control = widget.builder(context, invalid);
    final label = widget.label == null
        ? null
        : Row(
            mainAxisSize: widget.inlineLabel
                ? MainAxisSize.max
                : MainAxisSize.min,
            spacing: Space.xs,
            children: [
              Flexible(
                child: Text.rich(
                  TextSpan(
                    text: widget.label,
                    children: [
                      if (widget.requiredMark)
                        TextSpan(
                          text: ' *',
                          style: TextStyle(color: c.errorText),
                        ),
                    ],
                  ),
                  style: DashType.bodyMedium.copyWith(
                    color: invalid ? c.errorText : c.textPrimary,
                  ),
                ),
              ),
              if (widget.optionalText != null)
                Text(
                  widget.optionalText!,
                  style: DashType.small.copyWith(color: c.textMuted),
                ),
              ?widget.labelTrailing,
            ],
          );
    final below = invalid
        ? Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: DashType.body.copyWith(color: c.errorText),
            ),
          )
        : widget.description == null
        ? null
        : Text(
            widget.description!,
            style: DashType.body.copyWith(color: c.textSecondary),
          );
    if (widget.inlineLabel) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          Row(
            children: [
              if (label != null) Expanded(child: label),
              control,
            ],
          ),
          ?below,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [?label, control, ?below],
    );
  }
}

/// A text field with its label and error (the web's `Input` in a
/// `FormItem`).
class DashTextField extends StatelessWidget {
  const DashTextField({
    required this.value,
    required this.onChanged,
    this.label,
    this.placeholder,
    this.description,
    this.errorText,
    this.validator,
    this.requiredMark = false,
    this.enabled = true,
    this.obscure = false,
    this.keyboardType,
    this.maxLength,
    this.textDirection,
    this.mono = false,
    this.autofocus = false,
    this.leadingIcon,
    this.inputFormatters,
    this.onSubmitted,
    this.autofillHints,
    super.key,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String? placeholder;
  final String? description;
  final String? errorText;
  final DashValidator<String>? validator;
  final bool requiredMark;
  final bool enabled;
  final bool obscure;
  final TextInputType? keyboardType;
  final int? maxLength;
  final TextDirection? textDirection;
  final bool mono;
  final bool autofocus;
  final String? leadingIcon;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onSubmitted;

  /// See [DashTextInput.autofillHints].
  final Iterable<String>? autofillHints;

  @override
  Widget build(BuildContext context) => DashFormField<String>(
    label: label,
    description: description,
    errorText: errorText,
    validator: validator,
    value: value,
    requiredMark: requiredMark,
    builder: (context, invalid) => DashTextInput(
      value: value,
      onChanged: onChanged,
      placeholder: placeholder,
      semanticLabel: label ?? placeholder,
      invalid: invalid,
      enabled: enabled,
      obscure: obscure,
      keyboardType: keyboardType,
      maxLength: maxLength,
      textDirection: textDirection,
      mono: mono,
      autofocus: autofocus,
      leadingIcon: leadingIcon,
      inputFormatters: inputFormatters,
      onSubmitted: onSubmitted,
      autofillHints: autofillHints,
    ),
  );
}

/// A multi-line text field (the web's `Textarea`).
class DashTextAreaField extends StatelessWidget {
  const DashTextAreaField({
    required this.value,
    required this.onChanged,
    this.label,
    this.placeholder,
    this.description,
    this.errorText,
    this.validator,
    this.minLines = 3,
    this.maxLines = 8,
    this.maxLength,
    this.enabled = true,
    this.textDirection,
    this.mono = false,
    super.key,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String? placeholder;
  final String? description;
  final String? errorText;
  final DashValidator<String>? validator;
  final int minLines;
  final int maxLines;
  final int? maxLength;
  final bool enabled;
  final TextDirection? textDirection;
  final bool mono;

  @override
  Widget build(BuildContext context) => DashFormField<String>(
    label: label,
    description: description,
    errorText: errorText,
    validator: validator,
    value: value,
    builder: (context, invalid) => DashTextInput(
      value: value,
      onChanged: onChanged,
      placeholder: placeholder,
      semanticLabel: label ?? placeholder,
      invalid: invalid,
      enabled: enabled,
      minLines: minLines,
      maxLines: maxLines,
      maxLength: maxLength,
      textDirection: textDirection,
      mono: mono,
    ),
  );
}

/// Read a number the way it gets typed in Egypt (the web's `parseNumber`):
/// Latin or Arabic digits, `٬` thousands, `.`/`٫` decimal, and a `,` by
/// [dashNumberText]'s rule. Null when it is not a number.
/// A number as typed (Latin or Arabic digits) in plain `-123.45` form, or
/// null when it is not one. `٬` is always thousands and `٫` always the
/// decimal point. A `,`, or the Arabic keyboard's `،` (review N1, the same
/// rule on the web):
/// - with a `.`: thousands, which must be well formed (`1,250.00`);
/// - alone and only possibly a decimal point (`0,5`, `0,004`, `12,5`,
///   `1,2345`): the decimal point;
/// - well-formed thousands (`1,250,000`), or a lone comma before exactly
///   three digits after 1-999 (`1,250`): thousands, unless
///   [refuseAmbiguousComma] (a cost per unit, where `1,250` may be 1.25):
///   then that lone `1,250` is not a number;
/// - anything else: not a number.
String? dashNumberText(String raw, {bool refuseAmbiguousComma = false}) {
  var s = DashTime.latinDigits(raw)
      .trim()
      .replaceAll(RegExp(r'\s'), '')
      .replaceAll(RegExp('[٬،]'), ',')
      .replaceAll('٫', '.')
      .replaceFirst(RegExp('^−'), '-');
  final sign = s.startsWith('-') ? '-' : '';
  if (sign.isNotEmpty) s = s.substring(1);
  final grouped = RegExp(r'^[1-9]\d{0,2}(,\d{3})+$');
  if (s.contains(',')) {
    final dot = s.indexOf('.');
    if (dot >= 0) {
      final whole = s.substring(0, dot);
      if (!grouped.hasMatch(whole)) return null;
      s = whole.replaceAll(',', '') + s.substring(dot);
    } else {
      final parts = s.split(',');
      final lone = parts.length == 2;
      final thousands = grouped.hasMatch(s);
      if (thousands && !(lone && refuseAmbiguousComma)) {
        s = s.replaceAll(',', '');
      } else if (lone && !thousands && parts[1].isNotEmpty) {
        s = '${parts[0]}.${parts[1]}';
      } else {
        return null;
      }
    }
  }
  if (!RegExp(r'^(\d+\.?\d*|\.\d+)$').hasMatch(s)) return null;
  return '$sign$s';
}

/// Arabic-Indic (٠-٩) and Persian (۰-۹) digits typed as Latin ones, and
/// `٫` `٬` `،` as `.` `,` `,`, one character for one so the cursor stays put. Put it
/// first in a box's formatters, before a filter that keeps "digits only":
/// `\d` and `[0-9]` are ASCII, and an Arabic keyboard's digits were dropped
/// (the field stayed empty: sweep WEB-U8 / FDASH-U5).
final TextInputFormatter dashLatinDigits = TextInputFormatter.withFunction((
  old,
  next,
) {
  final text = DashTime.latinDigits(
    next.text,
  ).replaceAll('٫', '.').replaceAll(RegExp('[٬،]'), ',');
  return text == next.text ? next : next.copyWith(text: text);
});

double? dashParseNumber(String raw) {
  final s = dashNumberText(raw);
  return s == null ? null : double.tryParse(s);
}

/// What a whole-number box handed on ([DashNumberInput]), rounded. One it could
/// not read (NaN) stays one: rounding it would throw, and the form would keep
/// and save the number from before.
num? dashWhole(double? n) => n != null && n.isFinite ? n.round() : n;

/// The formatters of every box an amount, price or quantity is typed in: it
/// keeps what [dashParseNumber] needs to read it. A box that dropped the comma
/// turned `12,5` into 125 before anything could read it.
final List<TextInputFormatter> dashAmountInput = [
  dashLatinDigits,
  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\-]')),
];

/// What an amount box says of [text] nothing may be saved from
/// ([dashAmountRefused]); null too while it is still being typed (`12,`). [perUnit]: a cost per unit, where `1,250` may be 1.25.
String? dashNumberProblem(
  BuildContext context,
  String text, {
  bool perUnit = false,
}) {
  final s = text.trim();
  if (s.isEmpty || s == '-' || s.endsWith(',') || s.endsWith('،')) {
    return null;
  }
  final read = dashNumberText(s, refuseAmbiguousComma: perUnit);
  if (read == null) return context.dashStrings.notANumber(s);
  return read.startsWith('-') ? context.dashStrings.atLeast('0', '') : null;
}

/// There is text, but no number of 0 or more in it: nothing may be saved from
/// it. A blank box is not refused.
bool dashAmountRefused(String text) =>
    text.trim().isNotEmpty && !((dashParseNumber(text) ?? -1) >= 0);

/// A negative figure isolated: "-5" in Arabic text reads "5-" otherwise.
String _signed(String figure, num n) => n < 0 ? dashFigure(figure) : figure;

double _roundTo(double n, int decimals) {
  final f = math.pow(10, decimals);
  return (n * f).round() / f;
}

int _decimalsOf(num step) {
  final s = step.toString();
  final i = s.indexOf('.');
  return i < 0 ? 0 : (s.substring(i + 1) == '0' ? 0 : s.length - i - 1);
}

/// The kit's number (the web's `NumberField`): typed in Latin or Arabic
/// digits, stepped with −/+ or ↑/↓, or set by a preset chip. Every keystroke
/// hands the number on, so a Save pressed without leaving the field saves
/// what is typed; the text is tidied (and a problem said) when the field is
/// left or Enter is pressed. A number out of range, or one it cannot read,
/// is refused out loud and handed on as typed (NaN when unreadable) — the
/// field never quietly clamps or keeps the last good number.
class DashNumberInput extends StatefulWidget {
  const DashNumberInput({
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max,
    this.step = 1,
    this.decimals,
    this.minDecimals = 0,
    this.suffix,
    this.prefix,
    this.stepper = false,
    this.presets = const [],
    this.presetLabel,
    this.allowEmpty = false,
    this.emptyLabel,
    this.hint,
    this.unitWord,
    this.invalid = false,
    this.enabled = true,
    this.center = false,
    this.semanticLabel,
    this.onSubmitted,
    this.grouped = true,
    super.key,
  });

  final double? value;
  final ValueChanged<double?> onChanged;

  /// Enter: the typed number is settled (as [onChanged] gets it), then this
  /// runs with it — a form's submit.
  final ValueChanged<double?>? onSubmitted;

  /// Off: no thousands separators (a port reads `9100`, not `9,100`).
  final bool grouped;
  final double min;
  final double? max;
  final double step;
  final int? decimals;
  final int minDecimals;
  final String? suffix;
  final String? prefix;
  final bool stepper;
  final List<double> presets;
  final String Function(double)? presetLabel;
  final bool allowEmpty;
  final String? emptyLabel;
  final String? hint;
  final String? unitWord;

  /// Marked wrong by the form: its message speaks, not the field's own.
  final bool invalid;
  final bool enabled;
  final bool center;
  final String? semanticLabel;

  @override
  State<DashNumberInput> createState() => _DashNumberInputState();
}

class _DashNumberInputState extends State<DashNumberInput> {
  String? _draft;
  String? _problem;
  late double? _emitted = widget.value;
  final _focus = FocusNode();

  int get _places => widget.decimals ?? _decimalsOf(widget.step);
  bool get _has => widget.value != null && widget.value!.isFinite;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _settle();
    });
  }

  @override
  void didUpdateWidget(DashNumberInput old) {
    super.didUpdateWidget(old);
    final v = widget.value;
    final same =
        v == _emitted ||
        (v != null && _emitted != null && v.isNaN && _emitted!.isNaN);
    // While typing, a value that is not a number is the caller's echo of
    // what the draft hands on (money maps NaN to null): keep the draft. A
    // different number is a reset from outside.
    final typing =
        _focus.hasFocus &&
        _draft != null &&
        (v == null || !v.isFinite || v == _parse(_draft!).$1);
    if (!same && !typing) {
      _emitted = v;
      _draft = null;
      _problem = null;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _emit(double? n) {
    _emitted = n;
    final same =
        n == widget.value ||
        (n != null && widget.value != null && n.isNaN && widget.value!.isNaN);
    if (!same) widget.onChanged(n);
  }

  void _accept(double? n) {
    setState(() {
      _draft = null;
      _problem = null;
    });
    _emit(n);
  }

  void _refuse(String message, double n) {
    setState(() => _problem = message);
    _emit(n);
  }

  String _range(DashKitStrings t, DashKitFormats f) {
    final u = widget.unitWord == null ? '' : ' ${widget.unitWord}';
    String fig(double n) => _signed(f.figure(n), n);
    return widget.max != null
        ? t.between(fig(widget.min), fig(widget.max!), u)
        : t.atLeast(fig(widget.min), u);
  }

  /// What [raw] hands on, and the problem to say when it is refused: null
  /// when empty and allowed, NaN when empty or unreadable, the number
  /// (rounded) otherwise, out of range or not.
  (double?, String?) _parse(String raw) {
    final t = context.dashStrings;
    final text = raw.trim();
    if (text.isEmpty) {
      return widget.allowEmpty ? (null, null) : (double.nan, t.needsValue);
    }
    final n = dashParseNumber(text);
    if (n == null) return (double.nan, t.notANumber(text));
    final out = n < widget.min || (widget.max != null && n > widget.max!);
    return (_roundTo(n, _places), out ? _range(t, context.dashFormats) : null);
  }

  void _settle() {
    final d = _draft;
    if (d == null) return;
    final (n, problem) = _parse(d);
    if (problem == null) {
      _accept(n);
    } else {
      _refuse(problem, n!);
    }
  }

  void _bump(int dir) {
    final base = _has ? widget.value! : widget.min;
    var next = _roundTo(base + dir * widget.step, _places);
    if (next < widget.min) next = widget.min;
    if (widget.max != null && next > widget.max!) next = widget.max!;
    _accept(next);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final t = context.dashStrings;
    final f = context.dashFormats;
    final figure = _has
        ? f.figure(
            widget.value!,
            minDecimals: math.min(widget.minDecimals, _places),
            maxDecimals: _places,
          )
        : '';
    final shown =
        _draft ?? (widget.grouped ? figure : figure.replaceAll(',', ''));
    Widget stepBtn(String icon, String label, bool can, int dir) =>
        DashPressable(
          onTap: widget.enabled && can ? () => _bump(dir) : null,
          enabled: widget.enabled && can,
          semanticLabel: label,
          excludeChildSemantics: true,
          builder: (context, s) => Container(
            width: Space.xxl - Space.xs,
            height: Space.xxl - Space.xs,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: s.highlighted ? c.hover : null,
              borderRadius: BorderRadius.circular(Space.xs),
            ),
            child: Opacity(
              opacity: widget.enabled && can ? 1 : 0.4,
              child: DashIcon(icon, size: IconSize.xs, color: c.textSecondary),
            ),
          ),
        );
    final input = DashTextInput(
      value: shown,
      focusNode: _focus,
      enabled: widget.enabled,
      invalid: widget.invalid || _problem != null,
      placeholder: widget.emptyLabel,
      semanticLabel: widget.semanticLabel,
      textDirection: TextDirection.ltr,
      // The figure types left to right, but sits at the line's start: the
      // right edge in Arabic (the web's `text-start rtl:text-end`).
      textAlign: widget.center
          ? TextAlign.center
          : (Directionality.of(context) == TextDirection.rtl
                ? TextAlign.right
                : TextAlign.left),
      keyboardType: TextInputType.numberWithOptions(
        decimal: _places > 0,
        signed: widget.min < 0,
      ),
      selectAllOnFocus: true,
      onChanged: (v) {
        setState(() {
          _draft = v;
          _problem = null;
        });
        _emit(_parse(v).$1);
      },
      onSubmitted: (_) {
        _settle();
        widget.onSubmitted?.call(_emitted);
      },
      onKeyEvent: (node, e) {
        if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
          _bump(1);
          return KeyEventResult.handled;
        }
        if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
          _bump(-1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      leading: widget.stepper || widget.prefix != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.stepper)
                  stepBtn(
                    'minus',
                    t.less,
                    !_has || widget.value! > widget.min,
                    -1,
                  ),
                if (widget.prefix != null)
                  Text(
                    widget.prefix!,
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
              ],
            )
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          if (widget.suffix != null)
            Text(
              widget.suffix!,
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
          if (widget.stepper)
            stepBtn(
              'plus',
              t.more,
              !_has || widget.max == null || widget.value! < widget.max!,
              1,
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs + DashMetrics.hair,
      children: [
        input,
        if (widget.presets.isNotEmpty)
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final p in widget.presets)
                DashChoiceChip(
                  label: widget.presetLabel?.call(p) ?? _signed(f.figure(p), p),
                  selected: widget.value == p,
                  enabled: widget.enabled,
                  onTap: () => _accept(p),
                ),
            ],
          ),
        if (_problem != null && !widget.invalid)
          Semantics(
            liveRegion: true,
            child: Text(
              _problem!,
              style: DashType.small.copyWith(color: c.errorText),
            ),
          )
        else if (widget.hint != null)
          Text(
            widget.hint!,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}

/// A number field with label and error.
class DashNumberField extends StatelessWidget {
  const DashNumberField({
    required this.value,
    required this.onChanged,
    this.label,
    this.description,
    this.errorText,
    this.validator,
    this.min = 0,
    this.max,
    this.step = 1,
    this.decimals,
    this.suffix,
    this.stepper = false,
    this.presets = const [],
    this.allowEmpty = false,
    this.emptyLabel,
    this.unitWord,
    this.enabled = true,
    this.onSubmitted,
    this.grouped = true,
    super.key,
  });

  final double? value;
  final ValueChanged<double?> onChanged;
  final String? label;
  final String? description;
  final String? errorText;
  final DashValidator<double?>? validator;

  /// See [DashNumberInput.grouped].
  final bool grouped;
  final double min;
  final double? max;
  final double step;
  final int? decimals;
  final String? suffix;
  final bool stepper;
  final List<double> presets;
  final bool allowEmpty;
  final String? emptyLabel;
  final String? unitWord;
  final bool enabled;

  /// Enter submits ([DashNumberInput.onSubmitted]).
  final ValueChanged<double?>? onSubmitted;

  @override
  Widget build(BuildContext context) => DashFormField<double?>(
    label: label,
    errorText: errorText,
    validator: validator,
    value: value,
    builder: (context, invalid) => DashNumberInput(
      value: value,
      onChanged: onChanged,
      min: min,
      max: max,
      step: step,
      decimals: decimals,
      suffix: suffix,
      stepper: stepper,
      presets: presets,
      allowEmpty: allowEmpty,
      emptyLabel: emptyLabel,
      unitWord: unitWord,
      hint: description,
      invalid: invalid,
      enabled: enabled,
      semanticLabel: label,
      onSubmitted: onSubmitted,
      grouped: grouped,
    ),
  );
}

/// Money in minor units (the web's `MoneyField`): what a person types and
/// reads is pounds, grouped, with the currency after it; the value is
/// piastres. Text that is no amount is handed on as null: echo null back to
/// keep it in the box. On an [allowEmpty] field, where null is also "none",
/// [onUnreadable] tells the two apart.
class DashMoneyField extends StatefulWidget {
  const DashMoneyField({
    required this.value,
    required this.onChanged,
    this.label,
    this.description,
    this.errorText,
    this.validator,
    this.min = 0,
    this.max,
    this.stepMajor = 50,
    this.stepper = false,
    this.allowEmpty = false,
    this.emptyLabel,
    this.enabled = true,
    this.onSubmitted,
    this.onUnreadable,
    super.key,
  });

  /// Minor units (piastres), or null.
  final int? value;
  final ValueChanged<int?> onChanged;

  /// True when the box comes to hold text that is no amount, false when it
  /// reads again (or is emptied): a form refuses Save while it is true.
  final ValueChanged<bool>? onUnreadable;

  /// Enter submits, with the settled amount in minor units
  /// ([DashNumberInput.onSubmitted]).
  final ValueChanged<int?>? onSubmitted;
  final String? label;
  final String? description;
  final String? errorText;
  final DashValidator<int?>? validator;
  final int min;
  final int? max;

  /// −/+ step in major units.
  final double stepMajor;
  final bool stepper;
  final bool allowEmpty;

  /// What an empty box says ([DashNumberInput.emptyLabel]): "None".
  final String? emptyLabel;
  final bool enabled;

  @override
  State<DashMoneyField> createState() => _DashMoneyFieldState();
}

class _DashMoneyFieldState extends State<DashMoneyField> {
  /// The last hand-on was text that is no amount. Piastres cannot carry NaN,
  /// so the caller's null echo is passed to the number box as NaN again: the
  /// typed text stays after the box is left, and emptying it is still heard.
  bool _unread = false;

  void _changed(double? major) {
    final unread = major != null && major.isNaN;
    if (unread != _unread) {
      _unread = unread;
      widget.onUnreadable?.call(unread);
    }
    widget.onChanged(_minor(major));
  }

  int? _minor(double? major) =>
      major == null || major.isNaN ? null : (major * 100).round();

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final cur = context.dashFormats.currencyLabel;
    final value = w.value;
    if (value != null) _unread = false;
    return DashFormField<int?>(
      label: w.label,
      errorText: w.errorText,
      validator: w.validator,
      value: value,
      builder: (context, invalid) => DashNumberInput(
        value: value != null ? value / 100 : (_unread ? double.nan : null),
        onChanged: _changed,
        onSubmitted: w.onSubmitted == null
            ? null
            : (major) => w.onSubmitted!(_minor(major)),
        min: w.min / 100,
        max: w.max == null ? null : w.max! / 100,
        step: w.stepMajor,
        decimals: 2,
        minDecimals: 2,
        suffix: cur,
        unitWord: cur,
        stepper: w.stepper,
        allowEmpty: w.allowEmpty,
        emptyLabel: w.emptyLabel,
        hint: w.description,
        invalid: invalid,
        enabled: w.enabled,
        semanticLabel: w.label,
      ),
    );
  }
}

/// A percent typed as `12.5` and held as a ratio (`0.125`).
class DashPercentField extends StatelessWidget {
  const DashPercentField({
    required this.value,
    required this.onChanged,
    this.label,
    this.description,
    this.errorText,
    this.validator,
    this.max = 100,
    this.decimals = 2,
    this.allowEmpty = false,
    this.enabled = true,
    super.key,
  });

  /// A ratio (0.125 = 12.5%), or null.
  final double? value;
  final ValueChanged<double?> onChanged;
  final String? label;
  final String? description;
  final String? errorText;
  final DashValidator<double?>? validator;

  /// The largest percent (100).
  final double max;
  final int decimals;
  final bool allowEmpty;
  final bool enabled;

  @override
  Widget build(BuildContext context) => DashFormField<double?>(
    label: label,
    errorText: errorText,
    validator: validator,
    value: value,
    builder: (context, invalid) => DashNumberInput(
      value: value == null ? null : _roundTo(value! * 100, decimals),
      onChanged: (p) =>
          onChanged(p == null ? null : (p.isNaN ? double.nan : p / 100)),
      max: max,
      step: 1,
      decimals: decimals,
      suffix: '%',
      unitWord: '%',
      allowEmpty: allowEmpty,
      hint: description,
      invalid: invalid,
      enabled: enabled,
      semanticLabel: label,
    ),
  );
}

/// A select with its label and error.
class DashSelectField<T> extends StatelessWidget {
  const DashSelectField({
    required this.options,
    required this.value,
    required this.onChanged,
    this.label,
    this.placeholder,
    this.description,
    this.errorText,
    this.validator,
    this.searchable = false,
    this.searchPlaceholder,
    this.emptyText,
    this.enabled = true,
    this.requiredMark = false,
    this.onOptionIntent,
    super.key,
  });

  final List<DashOption<T>> options;
  final T? value;
  final ValueChanged<T> onChanged;

  /// An option is about to be picked ([DashSelect.onOptionIntent]).
  final ValueChanged<T>? onOptionIntent;
  final String? label;
  final String? placeholder;
  final String? description;
  final String? errorText;
  final DashValidator<T?>? validator;

  /// The web's `Combobox`: a search box over the list.
  final bool searchable;
  final String? searchPlaceholder;
  final String? emptyText;
  final bool enabled;
  final bool requiredMark;

  @override
  Widget build(BuildContext context) => DashFormField<T?>(
    label: label,
    description: description,
    errorText: errorText,
    validator: validator,
    value: value,
    requiredMark: requiredMark,
    builder: (context, invalid) => DashSelect<T>(
      options: options,
      value: value,
      onChanged: onChanged,
      placeholder: placeholder,
      semanticLabel: label,
      searchable: searchable,
      searchPlaceholder: searchPlaceholder,
      emptyText: emptyText,
      invalid: invalid,
      enabled: enabled,
      onOptionIntent: onOptionIntent,
    ),
  );
}

/// A multi-select with its label and error.
class DashMultiSelectField<T> extends StatelessWidget {
  const DashMultiSelectField({
    required this.options,
    required this.values,
    required this.onChanged,
    this.label,
    this.placeholder,
    this.description,
    this.errorText,
    this.validator,
    this.searchable = true,
    this.enabled = true,
    super.key,
  });

  final List<DashOption<T>> options;
  final Set<T> values;
  final ValueChanged<Set<T>> onChanged;
  final String? label;
  final String? placeholder;
  final String? description;
  final String? errorText;
  final DashValidator<Set<T>>? validator;
  final bool searchable;
  final bool enabled;

  @override
  Widget build(BuildContext context) => DashFormField<Set<T>>(
    label: label,
    description: description,
    errorText: errorText,
    validator: validator,
    value: values,
    builder: (context, invalid) => DashMultiSelect<T>(
      options: options,
      values: values,
      onChanged: onChanged,
      placeholder: placeholder,
      semanticLabel: label,
      searchable: searchable,
      invalid: invalid,
      enabled: enabled,
    ),
  );
}

/// A switch on a labelled row (label and description at the start, the
/// switch at the end) — the web's settings toggles.
class DashSwitchField extends StatelessWidget {
  const DashSwitchField({
    required this.value,
    required this.onChanged,
    required this.label,
    this.description,
    this.errorText,
    this.enabled = true,
    super.key,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;
  final String? description;
  final String? errorText;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashFormField<bool>(
      errorText: errorText,
      value: value,
      builder: (context, invalid) => Row(
        spacing: Space.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: DashMetrics.hair,
              children: [
                Text(
                  label,
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                if (description != null)
                  Text(
                    description!,
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
          ),
          DashSwitch(
            value: value,
            onChanged: onChanged,
            semanticLabel: label,
            enabled: enabled,
          ),
        ],
      ),
    );
  }
}

/// A checkbox with its words beside it; the words toggle it too. Given no
/// fixed width (a [Wrap], a [Row]) it is as wide as its words.
class DashCheckboxField extends StatelessWidget {
  const DashCheckboxField({
    required this.value,
    required this.onChanged,
    required this.label,
    this.description,
    this.errorText,
    this.validator,
    this.enabled = true,
    super.key,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;
  final String? description;
  final String? errorText;
  final DashValidator<bool>? validator;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    // Sized by its words where the width is loose or unbounded (the row's
    // Expanded and the form's stretch need a width); a tight width wins.
    return IntrinsicWidth(
      child: DashFormField<bool>(
        errorText: errorText,
        validator: validator,
        value: value,
        builder: (context, invalid) => DashPressable(
          onTap: enabled ? () => onChanged(!value) : null,
          enabled: enabled,
          isButton: false,
          checked: value,
          semanticLabel: label,
          excludeChildSemantics: true,
          pressScale: false,
          builder: (context, s) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IgnorePointer(
                child: SizedBox(
                  width: DashMetrics.checkbox + Space.md,
                  child: DashCheckbox(
                    value: value,
                    onChanged: (_) {},
                    semanticLabel: label,
                    invalid: invalid,
                    enabled: enabled,
                    alignStart: true,
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(
                    top: Space.md - DashMetrics.hair,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: DashMetrics.hair,
                    children: [
                      Text(
                        label,
                        style: DashType.bodyMedium.copyWith(
                          color: enabled ? c.textPrimary : c.disabledText,
                        ),
                      ),
                      if (description != null)
                        Text(
                          description!,
                          style: DashType.body.copyWith(color: c.textSecondary),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A radio group: one choice of a few, each a row with its words.
class DashRadioGroup<T> extends StatelessWidget {
  const DashRadioGroup({
    required this.options,
    required this.value,
    required this.onChanged,
    this.label,
    this.description,
    this.errorText,
    this.validator,
    this.enabled = true,
    this.horizontal = false,
    super.key,
  });

  final List<DashOption<T>> options;
  final T? value;
  final ValueChanged<T> onChanged;
  final String? label;
  final String? description;
  final String? errorText;
  final DashValidator<T?>? validator;
  final bool enabled;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashFormField<T?>(
      label: label,
      description: description,
      errorText: errorText,
      validator: validator,
      value: value,
      builder: (context, invalid) {
        final rows = [
          for (final o in options)
            DashPressable(
              onTap: enabled && o.enabled ? () => onChanged(o.value) : null,
              enabled: enabled && o.enabled,
              isButton: false,
              selected: o.value == value,
              checked: o.value == value,
              semanticLabel: o.label,
              excludeChildSemantics: true,
              pressScale: false,
              builder: (context, s) => ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: DashMetrics.target,
                ),
                child: Row(
                  mainAxisSize: horizontal
                      ? MainAxisSize.min
                      : MainAxisSize.max,
                  spacing: Space.sm,
                  children: [
                    DashRadioDot(
                      selected: o.value == value,
                      enabled: enabled && o.enabled,
                      focused: s.focused,
                    ),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DashDataText(
                            o.label,
                            style: DashType.body.copyWith(color: c.textPrimary),
                          ),
                          if (o.hint != null)
                            DashDataText(
                              o.hint!,
                              style: DashType.small.copyWith(
                                color: c.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ];
        return Semantics(
          container: true,
          label: label,
          child: horizontal
              ? Wrap(spacing: Space.lg, children: rows)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: rows,
                ),
        );
      },
    );
  }
}

/// A pill-style view switcher (the web's `SegmentedControl`): a sunk track,
/// the chosen segment inked.
class DashSegmentedControl<T> extends StatelessWidget {
  const DashSegmentedControl({
    required this.options,
    required this.value,
    required this.onChanged,
    this.onIntent,
    this.semanticLabel,
    this.enabled = true,
    this.expand = false,
    super.key,
  });

  final List<DashOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;

  /// A segment is about to be pressed ([DashIntent]): warm the read it shows.
  final ValueChanged<T>? onIntent;

  /// Names the group for a screen reader ("Status", "View").
  final String? semanticLabel;
  final bool enabled;

  /// Segments share the full width.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final segs = [
      for (final o in options)
        DashPressable(
          onTap: enabled ? () => onChanged(o.value) : null,
          onIntent: onIntent == null ? null : () => onIntent!(o.value),
          enabled: enabled,
          selected: o.value == value,
          checked: o.value == value,
          isButton: false,
          semanticLabel: o.label,
          excludeChildSemantics: true,
          pressScale: false,
          builder: (context, s) {
            final on = o.value == value;
            return AnimatedContainer(
              duration: DashMotion.of(context, DashMotion.base),
              height: DashMetrics.control - Space.xs - 2,
              padding: const EdgeInsets.symmetric(horizontal: Space.md),
              alignment: Alignment.center,
              foregroundDecoration: dashFocusRing(
                context,
                s,
                BorderRadius.circular(Radii.xs),
              ),
              decoration: BoxDecoration(
                color: on
                    ? c.accent
                    : s.hovered
                    ? c.hover
                    : null,
                borderRadius: BorderRadius.circular(Radii.xs),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: Space.xs + DashMetrics.hair,
                children: [
                  if (o.icon != null)
                    DashIcon(
                      o.icon!,
                      size: IconSize.sm,
                      color: on ? c.textOnAccent : c.textSecondary,
                    ),
                  Text(
                    o.label,
                    maxLines: 1,
                    style: DashType.bodyMedium.copyWith(
                      color: on
                          ? c.textOnAccent
                          : s.hovered
                          ? c.textPrimary
                          : c.textSecondary,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
    ];
    return Semantics(
      container: true,
      label: semanticLabel,
      child: Opacity(
        opacity: enabled ? 1 : 0.6,
        child: Container(
          height: DashMetrics.control,
          padding: const EdgeInsets.all(DashMetrics.ring),
          decoration: BoxDecoration(
            color: c.muted,
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
          child: expand
              ? Row(children: [for (final s in segs) Expanded(child: s)])
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(mainAxisSize: MainAxisSize.min, children: segs),
                ),
        ),
      ),
    );
  }
}

/// A date with its label and error.
class DashDateFormField extends StatelessWidget {
  const DashDateFormField({
    required this.value,
    required this.onChanged,
    this.label,
    this.description,
    this.errorText,
    this.validator,
    this.placeholder,
    this.today,
    this.disableFuture = false,
    this.disablePast = false,
    this.warnPast = false,
    this.enabled = true,
    this.onCleared,
    this.yearLabel,
    super.key,
  });

  final DateTime? value;
  final ValueChanged<DateTime> onChanged;

  /// See [DashDateField.onCleared] and [DashDateField.yearLabel].
  final VoidCallback? onCleared;
  final String? yearLabel;
  final String? label;
  final String? description;
  final String? errorText;
  final DashValidator<DateTime?>? validator;
  final String? placeholder;
  final DateTime? today;
  final bool disableFuture;
  final bool disablePast;
  final bool warnPast;
  final bool enabled;

  @override
  Widget build(BuildContext context) => DashFormField<DateTime?>(
    label: label,
    description: description,
    errorText: errorText,
    validator: validator,
    value: value,
    builder: (context, invalid) => DashDateField(
      value: value,
      onChanged: onChanged,
      placeholder: placeholder,
      semanticLabel: label,
      today: today,
      disableFuture: disableFuture,
      disablePast: disablePast,
      warnPast: warnPast,
      invalid: invalid,
      enabled: enabled,
      onCleared: onCleared,
      yearLabel: yearLabel,
    ),
  );
}

/// A time with its label and error.
class DashTimeFormField extends StatelessWidget {
  const DashTimeFormField({
    required this.value,
    required this.onChanged,
    this.label,
    this.description,
    this.errorText,
    this.validator,
    this.placeholder,
    this.clearable = false,
    this.step = 15,
    this.enabled = true,
    this.describeOption,
    this.onSubmitted,
    super.key,
  });

  /// See [DashTimeField.onSubmitted].
  final VoidCallback? onSubmitted;
  final String? value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String? description;
  final String? errorText;
  final DashValidator<String?>? validator;
  final String? placeholder;
  final bool clearable;
  final int step;
  final bool enabled;
  final String? Function(String hhmm)? describeOption;

  @override
  Widget build(BuildContext context) => DashFormField<String?>(
    label: label,
    description: description,
    errorText: errorText,
    validator: validator,
    value: value,
    builder: (context, invalid) => DashTimeField(
      value: value,
      onChanged: onChanged,
      placeholder: placeholder,
      semanticLabel: label,
      clearable: clearable,
      step: step,
      invalid: invalid,
      enabled: enabled,
      describeOption: describeOption,
      onSubmitted: onSubmitted,
    ),
  );
}

/// The searchable, select-only timezone picker (the web's
/// `TimezoneSelect`): options are the backend's zone names, "new york"
/// finds America/New_York, and a set value missing from the list stays
/// visible.
class DashTimezoneSelect extends StatelessWidget {
  const DashTimezoneSelect({
    required this.zones,
    required this.value,
    required this.onChanged,
    this.label,
    this.errorText,
    this.enabled = true,
    this.inheritLabel,
    super.key,
  });

  /// The value of the "follow the business's zone" choice ([inheritLabel]).
  static const String inheritValue = '__inherit__';

  /// Offers "follow the business's zone" first, under this label; picking it
  /// reports [inheritValue] (a branch with no zone of its own).
  final String? inheritLabel;

  /// From `GET /timezones`.
  final List<String> zones;
  final String? value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String? errorText;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = context.dashStrings;
    final opts = [
      if (inheritLabel != null)
        DashOption(
          value: inheritValue,
          label: inheritLabel!,
          keywords: inheritLabel!,
        ),
      if (value != null &&
          value!.isNotEmpty &&
          value != inheritValue &&
          !zones.contains(value))
        DashOption(
          value: value!,
          label: value!,
          keywords: value!.replaceAll(RegExp('[/_]'), ' '),
        ),
      for (final z in zones)
        DashOption(
          value: z,
          label: z,
          keywords: z.replaceAll(RegExp('[/_]'), ' '),
        ),
    ];
    return DashSelectField<String>(
      options: opts,
      value: value,
      onChanged: onChanged,
      label: label,
      errorText: errorText,
      enabled: enabled,
      searchable: true,
      placeholder: t.selectTimezone,
      searchPlaceholder: t.searchTimezone,
    );
  }
}

// ── phone ──────────────────────────────────────────────────────────────

/// The canonical phone (the web's `canonicalPhone`, madar-shared's
/// `phone_vectors.json`): E.164 digits without the `+` (`201001234567`),
/// from however it was typed (`010…`, `+20 10…`, `0020…`, Arabic digits);
/// null when it is not a phone. Never change the rule here alone.
String? dashCanonicalPhone(String? raw) {
  if (raw == null || raw.runes.length > 32) return null;
  var d = DashTime.latinDigits(raw).replaceAll(RegExp('[^0-9]'), '');
  if (d.startsWith('00')) {
    d = d.substring(2);
  } else if (d.startsWith('20')) {
    // Already country-coded.
  } else if (d.startsWith('0')) {
    d = '20${d.substring(1)}';
  } else if (d.length == 10 && d.startsWith('1')) {
    d = '20$d';
  }
  if (d.length < 10 || d.length > 15) return null;
  // An Egyptian mobile is exactly 12 digits; landlines are untouched.
  if (RegExp('^201[0125]').hasMatch(d) && d.length != 12) return null;
  return d;
}

/// Why a typed phone fails (the web's `phoneProblem`): `short`, `long`,
/// `prefix` or `bad`; null when it is fine or empty.
String? dashPhoneProblem(String raw) {
  final text = raw.trim();
  if (text.isEmpty || dashCanonicalPhone(text) != null) return null;
  final digits = DashTime.latinDigits(text).replaceAll(RegExp(r'\D'), '');
  final national = digits.replaceFirst(RegExp('^(00)?20'), '0');
  if (!national.startsWith('01')) return 'bad';
  if (!RegExp('^01[0125]').hasMatch(national)) return 'prefix';
  return national.length < 11 ? 'short' : 'long';
}

/// A phone for reading (`formatPhoneDisplay`): `+20 100 123 4567` for an
/// Egyptian mobile, `+<digits>` otherwise; a non-phone as given. Always left
/// to right: isolate it inside Arabic text.
String dashFormatPhoneDisplay(String? phone) {
  if (phone == null || phone.isEmpty) return '';
  final c = dashCanonicalPhone(phone);
  if (c == null) return phone;
  final m = RegExp(r'^20(1\d{2})(\d{3})(\d{4})$').firstMatch(c);
  return m == null ? '+$c' : '+20 ${m[1]} ${m[2]} ${m[3]}';
}

/// A phone number, Egyptian-first (the web's `PhoneField`): typed as
/// digits on the phone keypad, always left to right (Arabic too), read back
/// with its country code (`+20 100 123 4567`) and a tick once it is a real
/// number, and what is wrong (too short, not a mobile prefix) is said after
/// the field is left, not while typing. [value] stays as typed: send
/// [dashCanonicalPhone] of it. A form error ([errorText]) wins over the
/// field's own words.
class DashPhoneField extends StatefulWidget {
  const DashPhoneField({
    required this.value,
    required this.onChanged,
    this.label,
    this.placeholder,
    this.description,
    this.errorText,
    this.validator,
    this.enabled = true,
    this.onSubmitted,
    super.key,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String? label;

  /// Defaults to `010 1234 5678`.
  final String? placeholder;
  final String? description;
  final String? errorText;
  final DashValidator<String>? validator;
  final bool enabled;

  /// Enter: the form's submit.
  final ValueChanged<String>? onSubmitted;

  @override
  State<DashPhoneField> createState() => _DashPhoneFieldState();
}

class _DashPhoneFieldState extends State<DashPhoneField> {
  bool _touched = false;

  @override
  Widget build(BuildContext context) {
    final t = context.dashStrings;
    final c = context.madarColors;
    final canonical = dashCanonicalPhone(widget.value);
    final own = switch (_touched ? dashPhoneProblem(widget.value) : null) {
      'short' => t.phoneShort,
      'long' => t.phoneLong,
      'prefix' => t.phonePrefix,
      'bad' => t.phoneBad,
      _ => null,
    };
    return DashFormField<String>(
      label: widget.label,
      description: widget.description,
      errorText: widget.errorText ?? own,
      validator: widget.validator,
      value: widget.value,
      builder: (context, invalid) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          DashTextInput(
            value: widget.value,
            semanticLabel: widget.label,
            placeholder: widget.placeholder ?? '010 1234 5678',
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            autofillHints: const [AutofillHints.telephoneNumber],
            invalid: invalid,
            enabled: widget.enabled,
            onSubmitted: widget.onSubmitted,
            trailing: canonical == null
                ? null
                : DashIcon('check', size: IconSize.sm, color: c.success),
            onFocusChange: (focused) {
              if (!focused && !_touched) setState(() => _touched = true);
            },
            onChanged: (v) {
              if (_touched && dashCanonicalPhone(v) != null) {
                setState(() => _touched = false);
              }
              widget.onChanged(v);
            },
          ),
          if (!invalid && canonical != null)
            Text(
              dashFormatPhoneDisplay(canonical),
              textDirection: TextDirection.ltr,
              textAlign: Directionality.of(context) == TextDirection.rtl
                  ? TextAlign.right
                  : TextAlign.left,
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
        ],
      ),
    );
  }
}

/// Paired English + Arabic inputs for a translatable field (the web's
/// `BilingualField`): side by side on a window 640 or wider (the web's
/// `sm:grid-cols-2`, by the screen, not the field), stacked below; the
/// Arabic one types right-to-left whatever the page's language.
class DashBilingualField extends StatelessWidget {
  const DashBilingualField({
    required this.label,
    required this.en,
    required this.ar,
    required this.onEnChanged,
    required this.onArChanged,
    this.textarea = false,
    this.enError,
    this.arError,
    this.enValidator,
    this.arValidator,
    this.enabled = true,
    this.onSubmitted,
    super.key,
  });

  /// Enter in either (single-line) input: the form's submit.
  final VoidCallback? onSubmitted;
  final String label;
  final String en;
  final String ar;
  final ValueChanged<String> onEnChanged;
  final ValueChanged<String> onArChanged;
  final bool textarea;
  final String? enError;
  final String? arError;
  final DashValidator<String>? enValidator;
  final DashValidator<String>? arValidator;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = context.dashStrings;
    Widget field(
      String lab,
      String v,
      ValueChanged<String> on,
      String? err,
      DashValidator<String>? val,
      TextDirection dir,
    ) => textarea
        ? DashTextAreaField(
            label: lab,
            value: v,
            onChanged: on,
            errorText: err,
            validator: val,
            textDirection: dir,
            enabled: enabled,
          )
        : DashTextField(
            label: lab,
            value: v,
            onChanged: on,
            errorText: err,
            validator: val,
            textDirection: dir,
            enabled: enabled,
            onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
          );
    final enF = field(
      label,
      en,
      onEnChanged,
      enError,
      enValidator,
      TextDirection.ltr,
    );
    final arF = field(
      t.arabicLabel(label),
      ar,
      onArChanged,
      arError,
      arValidator,
      TextDirection.rtl,
    );
    return MediaQuery.sizeOf(context).width >= DashBreakpoints.sm
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(child: enF),
              Expanded(child: arF),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [enF, arF],
          );
  }
}

/// A colour (`#RRGGBB`): a swatch, the hex typed, and a row of preset
/// swatches to tap — for a brand colour, a category's tint.
class DashColorField extends StatelessWidget {
  const DashColorField({
    required this.value,
    required this.onChanged,
    this.label,
    this.description,
    this.errorText,
    this.presets = const [],
    this.enabled = true,
    super.key,
  });

  /// `#RRGGBB`, or empty.
  final String value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String? description;
  final String? errorText;

  /// Swatches offered under the field (`#RRGGBB`).
  final List<String> presets;
  final bool enabled;

  static final _hex = RegExp(r'^#?[0-9a-fA-F]{6}$');

  /// Whether [s] is a `#RRGGBB` colour.
  static bool isHex(String s) => _hex.hasMatch(s.trim());

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final ok = isHex(value);
    return DashFormField<String>(
      label: label,
      description: description,
      errorText: errorText,
      value: value,
      builder: (context, invalid) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          DashTextInput(
            value: value,
            enabled: enabled,
            invalid: invalid,
            mono: true,
            semanticLabel: label,
            textDirection: TextDirection.ltr,
            placeholder: '#14181E',
            maxLength: 7,
            onChanged: (v) {
              final s = v.trim();
              onChanged(
                s.isEmpty || s.startsWith('#')
                    ? s.toUpperCase()
                    : '#${s.toUpperCase()}',
              );
            },
            trailing: Container(
              width: Space.xl,
              height: Space.xl,
              decoration: BoxDecoration(
                color: ok ? hexColor(value) : c.muted,
                borderRadius: BorderRadius.circular(
                  Space.xs + DashMetrics.hair,
                ),
                border: Border.all(color: c.input),
              ),
            ),
          ),
          if (presets.isNotEmpty)
            Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              children: [
                for (final p in presets)
                  DashPressable(
                    onTap: enabled ? () => onChanged(p.toUpperCase()) : null,
                    enabled: enabled,
                    selected: p.toUpperCase() == value.toUpperCase(),
                    semanticLabel: p,
                    excludeChildSemantics: true,
                    builder: (context, s) => SizedBox.square(
                      dimension: DashMetrics.target,
                      child: Center(
                        child: Container(
                          width: Space.xxl - Space.xs,
                          height: Space.xxl - Space.xs,
                          decoration: BoxDecoration(
                            color: hexColor(p),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: p.toUpperCase() == value.toUpperCase()
                                  ? c.textPrimary
                                  : c.hairline,
                              width: p.toUpperCase() == value.toUpperCase()
                                  ? 2
                                  : 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
