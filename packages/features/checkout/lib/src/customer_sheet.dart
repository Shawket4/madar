import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/checkout_provider.dart';
import 'package:feature_checkout/src/customer_card.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// What "Add new" fills in from the search typed before it: a search that is
/// mostly digits is a phone, anything else a name. The digits are folded
/// first ([MadarDigitsFormatter.foldDigits]), so a number typed on an Arabic
/// keyboard's number row (٠-٩) is a phone too and lands as ASCII, the way the
/// phone field would have kept it.
@visibleForTesting
({String name, String phone}) newCustomerFromQuery(String query) {
  final typed = query.trim();
  final q = MadarDigitsFormatter.foldDigits(typed);
  final digits = q.replaceAll(RegExp('[^0-9]'), '');
  if (digits.length >= 3 && digits.length * 2 >= q.length) {
    return (name: '', phone: q);
  }
  return (name: typed, phone: '');
}

/// Pick (or add) the customer a sale is for.
///
/// By default the pick lands on the open charge; [onPicked] takes it instead
/// (the order history attaches it to a sale already rung).
///
/// Works offline: the list is the synced one, and a customer added here is
/// usable at once and reaches the server through the queue. The phone shows
/// only for `customers.view`; anyone else sees its last four digits.
class CustomerSheet extends ConsumerStatefulWidget {
  const CustomerSheet({
    this.initialQuery,
    this.onPicked,
    this.title,
    this.startAdding = false,
    this.saveLabel,
    super.key,
  });

  /// Open on the new-customer form (the Customers tab's "New customer").
  final bool startAdding;

  /// The new-customer form's button; "Save and attach" by default (the sale
  /// in hand gets them). The Customers tab attaches them to nothing.
  final String? saveLabel;

  /// The sheet's heading; the sale's own by default.
  final String? title;

  /// What the search starts with — an online order's phone.
  final String? initialQuery;

  /// Where the pick goes instead of the open charge.
  final ValueChanged<CustomerView>? onPicked;

  @override
  ConsumerState<CustomerSheet> createState() => _CustomerSheetState();
}

class _CustomerSheetState extends ConsumerState<CustomerSheet> {
  final _query = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();

  /// Where the name field's return key goes.
  final _phoneFocus = FocusNode();
  List<CustomerView> _results = const [];
  bool _adding = false;
  String? _error;

  /// The customer the typed number already belongs to: offered instead of
  /// a second customer the server would only merge into them.
  CustomerView? _holder;

  @override
  void initState() {
    super.initState();
    _query.text = widget.initialQuery?.trim() ?? '';
    _adding = widget.startAdding;
    _search(_query.text);
  }

  @override
  void dispose() {
    _query.dispose();
    _name.dispose();
    _phone.dispose();
    _phoneFocus.dispose();
    super.dispose();
  }

  void _search(String q) {
    final bridge = ref.read(bridgeProvider);
    try {
      setState(() => _results = bridge.searchCustomers(query: q));
    } on MadarError catch (e) {
      setState(() => _error = bridge.humanMessage(e));
    }
  }

  void _pick(CustomerView c) {
    final onPicked = widget.onPicked;
    if (onPicked != null) {
      onPicked(c);
    } else {
      ref.read(checkoutProvider.notifier).attachCustomer(c);
    }
    MadarSheet.close<void>(context);
  }

  void _save() {
    final bridge = ref.read(bridgeProvider);
    final phone = _phone.text.trim();
    // A number someone here already has: they are the customer.
    final holder = phone.isEmpty ? null : _holderOf(phone);
    if (holder != null) {
      setState(() {
        _holder = holder;
        _error = bridge
            .tr(key: 'customers.phone_taken')
            .replaceAll('{name}', holder.name);
      });
      return;
    }
    try {
      final c = bridge.createCustomer(
        name: _name.text,
        phone: phone.isEmpty ? null : phone,
      );
      _pick(c);
    } on MadarError catch (e) {
      setState(() => _error = bridge.humanMessage(e));
    }
  }

  CustomerView? _holderOf(String phone) {
    try {
      return ref.read(bridgeProvider).customerWithPhone(phone: phone);
    } on MadarError {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    String t(String k) => bridge.tr(key: k);
    final canCreate = bridge.can(cap: Cap.customersCreate);

    Widget field(
      TextEditingController c,
      String hint, {
      MadarFieldKind kind = MadarFieldKind.text,
      ValueChanged<String>? onChanged,
      bool autofocus = false,
      FocusNode? focusNode,
      FocusNode? nextFocus,
    }) => MadarField(
      controller: c,
      placeholder: hint,
      kind: kind,
      onChanged: onChanged,
      autofocus: autofocus,
      focusNode: focusNode,
      nextFocus: nextFocus,
    );

    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            widget.title ?? t('customers.sheet_title'),
            style: MadarType.h3.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
            textAlign: TextAlign.center,
          ),
          if (!_adding) ...[
            field(
              _query,
              t('customers.search_hint'),
              kind: MadarFieldKind.search,
              autofocus: true,
              onChanged: _search,
            ),
            if (_results.isEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(
                  vertical: Space.md,
                ),
                child: Text(
                  t('customers.none_found'),
                  style: MadarType.body.copyWith(color: colors.textMuted),
                  textAlign: TextAlign.center,
                ),
              )
            else
              for (final c in _results.take(8))
                _CustomerTile(
                  customer: c,
                  pendingLabel: t('customers.pending'),
                  memberLabel: t('customers.member'),
                  cardLabel: t('customers.view_card'),
                  onTap: () => _pick(c),
                  onCard: () => showCustomerCard(context, c),
                ),
            if (canCreate)
              MadarButton(
                label: t('customers.add_new'),
                variant: MadarButtonVariant.secondary,
                onTap: () => setState(() {
                  _adding = true;
                  _error = null;
                  final q = newCustomerFromQuery(_query.text);
                  if (q.phone.isNotEmpty) {
                    _phone.text = q.phone;
                  } else {
                    _name.text = q.name;
                  }
                }),
              ),
          ] else ...[
            // Name then phone, in that order, on a hardware keyboard too:
            // the name's return key moves to the phone instead of dropping
            // focus and putting the keyboard away mid-form.
            field(
              _name,
              t('customers.name'),
              kind: MadarFieldKind.name,
              autofocus: true,
              nextFocus: _phoneFocus,
            ),
            field(
              _phone,
              t('customers.phone'),
              kind: MadarFieldKind.phone,
              focusNode: _phoneFocus,
              onChanged: (_) {
                if (_holder != null) {
                  setState(() {
                    _holder = null;
                    _error = null;
                  });
                }
              },
            ),
            MadarButton(
              key: const ValueKey('customer.add.save'),
              label: widget.saveLabel ?? t('customers.save'),
              onTap: _save,
            ),
          ],
          if (_error != null)
            Text(
              _error!,
              style: MadarType.bodySm.copyWith(color: colors.danger),
              textAlign: TextAlign.center,
            ),
          if (_holder case final holder?)
            MadarButton(
              key: const ValueKey('customer.add.use-existing'),
              label: t(
                'customers.use_existing',
              ).replaceAll('{name}', holder.name),
              glyph: MadarGlyph.user,
              variant: MadarButtonVariant.secondary,
              onTap: () => _pick(holder),
            ),
        ],
      ),
    );
  }
}

class _CustomerTile extends StatelessWidget {
  const _CustomerTile({
    required this.customer,
    required this.pendingLabel,
    required this.memberLabel,
    required this.cardLabel,
    required this.onTap,
    required this.onCard,
  });

  final CustomerView customer;
  final String pendingLabel;
  final String memberLabel;
  final String cardLabel;
  final VoidCallback onTap;

  /// Opens the customer card without picking them.
  final VoidCallback onCard;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final phone = customer.phone ?? customer.phoneHint;
    final sub = [
      if (phone != null) MadarFormat.ltr(phone),
      if (customer.balanceLabel != null) customer.balanceLabel!,
      if (customer.pending) pendingLabel,
    ].join(' · ');
    return Semantics(
      button: true,
      label: customer.isMember
          ? '${customer.name}, $memberLabel'
          : customer.name,
      child: Row(
        spacing: Space.sm,
        children: [
          Expanded(child: _body(colors, sub)),
          // The card, without picking them: who is this, where do they live.
          MadarGlyphTile(
            glyph: MadarGlyph.user,
            semanticLabel: '$cardLabel: ${customer.name}',
            onTap: onCard,
          ),
        ],
      ),
    );
  }

  Widget _body(MadarColors colors, String sub) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(vertical: Space.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              spacing: Space.sm,
              children: [
                Flexible(
                  child: MadarClippedText(
                    customer.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MadarType.body.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (customer.isMember) MadarTag(label: memberLabel),
              ],
            ),
            if (sub.isNotEmpty)
              Text(
                sub,
                style: MadarType.bodySm.copyWith(color: colors.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}
