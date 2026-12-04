/// Who sold an order (teller pick, MadarRust `orders.sold_by`): on a branch
/// that asks who's serving at checkout, the till records the picked person
/// as `sold_by`, and `teller_id` stays whoever was signed in (the drawer and
/// the money permissions are theirs). One rule for every screen that names
/// an order's teller: the order sheets, the orders list and the export.
///
/// A sale can also be split across the people who served it (`serve_shares`,
/// MadarRust `orders::serve_split`): each person then has their own part of
/// every figure, and the API lists them largest share first with the lead
/// person (`sold_by`) at the head. Such a sale names them all, in that order;
/// nothing here orders or adds anything up.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Order, OrderExport, OrderFull, ServeShare, ServedBy;

/// [teller] is who sold; [signedIn] is whoever was signed in, set only when
/// someone else was picked (the "Signed in" line), else null.
typedef OrderSeller = ({String teller, String? signedIn});

/// The people a split sale is shared between, as the API lists them; empty
/// for a sale one person served (no shares, or a single one).
List<ServeShare> orderServers(List<ServeShare>? shares) =>
    shares != null && shares.length > 1 ? shares : const [];

/// Names joined the way their script reads: the Arabic comma between names
/// written in Arabic, a comma otherwise.
String joinPeople(Iterable<String> names) {
  final list = names.toList();
  final arabic = list.any((n) => RegExp(r'[\u0600-\u06FF]').hasMatch(n));
  return list.join(arabic ? '، ' : ', ');
}

/// The picked person ([soldByName]), else the signed-in one ([tellerName]);
/// the signed-in person again as [OrderSeller.signedIn] when [soldBy] is set
/// and is not [tellerId]. Nobody picked reads exactly as before.
///
/// With [serveShares] of a split sale, [OrderSeller.teller] names everyone
/// ("Mona, Karim"), and the signed-in person is not named apart when they
/// are one of them.
OrderSeller orderSeller({
  required String tellerId,
  required String tellerName,
  String? soldBy,
  String? soldByName,
  List<ServeShare>? serveShares,
}) {
  final people = orderServers(serveShares);
  final names = [
    for (final p in people)
      if ((p.name ?? '').isNotEmpty) p.name!,
  ];
  return (
    teller: names.length > 1 ? joinPeople(names) : soldByName ?? tellerName,
    signedIn:
        soldBy != null &&
            soldBy != tellerId &&
            !people.any((p) => p.person == tellerId)
        ? tellerName
        : null,
  );
}

/// Who served a line's units, as words: "Mona" when one person served all
/// of it, "Mona 2 · Karim 1" when the line was divided. Null on a line of a
/// sale that was not split.
String? servedByText(List<ServedBy>? served) {
  final people = [
    for (final p in served ?? const <ServedBy>[])
      if (p.units > 0) p,
  ];
  if (people.isEmpty) return null;
  String name(ServedBy p) => (p.name ?? '').isEmpty ? '—' : p.name!;
  return people.length == 1
      ? name(people.first)
      : people.map((p) => '${name(p)} ${p.units}').join(' · ');
}

/// The people of a split sale who took part of its tip, with what each took.
List<({String person, String name, int tip})> tipShares(
  List<ServeShare>? shares,
) => [
  for (final p in orderServers(shares))
    if (p.tip > 0)
      (
        person: p.person,
        name: (p.name ?? '').isEmpty ? '—' : p.name!,
        tip: p.tip,
      ),
];

extension OrderSellerOfOrder on Order {
  /// Who sold this order ([orderSeller]).
  OrderSeller get seller => orderSeller(
    tellerId: tellerId,
    tellerName: tellerName,
    soldBy: soldBy,
    soldByName: soldByName,
    serveShares: serveShares,
  );
}

extension OrderSellerOfOrderFull on OrderFull {
  /// Who sold this order ([orderSeller]).
  OrderSeller get seller => orderSeller(
    tellerId: tellerId,
    tellerName: tellerName,
    soldBy: soldBy,
    soldByName: soldByName,
    serveShares: serveShares,
  );
}

extension OrderSellerOfOrderExport on OrderExport {
  /// Who sold this order ([orderSeller]).
  OrderSeller get seller => orderSeller(
    tellerId: tellerId,
    tellerName: tellerName,
    soldBy: soldBy,
    soldByName: soldByName,
    serveShares: serveShares,
  );
}
