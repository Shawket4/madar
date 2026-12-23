/// A customer's name wherever staff meet it — an order row, the order sheet,
/// a floor sitting, a booking (the web's `features/customers/customer-link.tsx`,
/// SELL-ALL-015).
///
/// It leads to the customer's page when there is one to open (`customerId`)
/// and the viewer holds `customers.view`; otherwise it is plain text in its
/// own direction. The name shown is the row's SNAPSHOT, never today's
/// customer name. A tap on the link never reaches the row underneath (rows
/// are often tappable themselves).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// One customer's page, its tab named by the link.
String customerPath(String id, {String? tab}) => Uri(
  path: '/customers/$id',
  queryParameters: tab == null ? null : {'tab': tab},
).toString();

/// Opens [location] from anywhere on a page, closing the sheets over it
/// first: they belong to the page being left.
void leaveSheetsFor(BuildContext context, String location) {
  final router = GoRouter.of(context);
  // Every sheet and dialog is a pageless route over the router's pages.
  Navigator.of(
    context,
    rootNavigator: true,
  ).popUntil((route) => route.settings is Page);
  router.go(location);
}

class CustomerLink extends ConsumerWidget {
  const CustomerLink({
    required this.name,
    this.customerId,
    this.card = false,
    this.style,
    this.maxLines = 1,
    super.key,
  });

  final String name;
  final String? customerId;

  /// The name of a loyalty member: opens their card, for whoever may read
  /// either side of them (a member is a customer under the same id).
  final bool card;

  /// The plain text's style (the link keeps its size, in the link colour).
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final base = style ?? DashType.body.copyWith(color: c.textPrimary);
    final id = customerId;
    final canOpen = ref.watch(
      authzStateProvider.select(
        (a) =>
            a.can(Cap.customersView) ||
            card && a.canAny(const [Cap.loyaltyMembersList, Cap.loyaltyRead]),
      ),
    );
    if (id == null || id.isEmpty || !canOpen) {
      return MadarClippedText(
        name,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        textDirection: dashTextDirectionOf(name),
        style: base,
      );
    }
    final to = customerPath(id, tab: card ? 'card' : null);
    return DashPressable(
      onTap: () => leaveSheetsFor(context, to),
      to: to,
      semanticLabel: name,
      excludeChildSemantics: true,
      pressScale: false,
      builder: (context, s) {
        final fg = dashButtonColors(
          context,
          DashButtonVariant.link,
          s,
          enabled: true,
        ).fg;
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: DashMetrics.target),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            child: MadarClippedText(
              name,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              textDirection: dashTextDirectionOf(name),
              style: base.copyWith(
                color: fg,
                decoration: s.highlighted ? TextDecoration.underline : null,
                decorationColor: fg,
              ),
            ),
          ),
        );
      },
    );
  }
}
