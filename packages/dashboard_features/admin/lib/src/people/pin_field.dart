import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/org_errors.dart';

/// A till PIN, with a button that picks one nobody in the business uses. The
/// server chooses it (it can say "is this free" without keeping any PIN), and
/// it is shown in the clear, because whoever types it has to read it out.
class PinField extends ConsumerStatefulWidget {
  const PinField({
    required this.label,
    required this.value,
    required this.onChanged,
    this.validator,
    this.placeholder,
    this.enabled = true,
    super.key,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final DashValidator<String>? validator;
  final String? placeholder;
  final bool enabled;

  @override
  ConsumerState<PinField> createState() => _PinFieldState();
}

class _PinFieldState extends ConsumerState<PinField> {
  bool _busy = false;

  Future<void> _generate() async {
    final t = ref.read(tProvider);
    setState(() => _busy = true);
    try {
      final s = await ref.read(apiProvider).users.suggestPin();
      if (mounted) widget.onChanged(s.pin);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    return DashFormField<String>(
      label: widget.label,
      value: widget.value,
      validator: widget.validator,
      builder: (context, invalid) => Row(
        spacing: Space.sm,
        children: [
          Expanded(
            child: DashTextInput(
              value: widget.value,
              semanticLabel: widget.label,
              placeholder: widget.placeholder,
              keyboardType: TextInputType.number,
              textDirection: TextDirection.ltr,
              mono: true,
              maxLength: 6,
              invalid: invalid,
              enabled: widget.enabled,
              inputFormatters: [_Digits()],
              onChanged: widget.onChanged,
            ),
          ),
          DashButton(
            key: const ValueKey('pin-generate'),
            label: t('users.generatePin'),
            variant: DashButtonVariant.outline,
            loading: _busy,
            onPressed: widget.enabled ? _generate : null,
          ),
        ],
      ),
    );
  }
}

/// Digits only; Arabic-Indic ones read as Latin.
class _Digits extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue v) {
    final d = DashTime.latinDigits(v.text).replaceAll(RegExp(r'\D'), '');
    return d == v.text
        ? v
        : TextEditingValue(
            text: d,
            selection: TextSelection.collapsed(offset: d.length),
          );
  }
}
