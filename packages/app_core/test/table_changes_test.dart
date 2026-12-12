import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('money tables move the drawer and nothing else', () {
    expect(ticksForTables(['orders']), [drawerTickProvider]);
    expect(ticksForTables(['refunds', 'cash_movements']), [drawerTickProvider]);
  });

  test('bookings move the arrivals and the floor', () {
    expect(ticksForTables(['bookings']), [
      bookingTickProvider,
      floorTickProvider,
    ]);
  });

  test('a lagging subscriber re-reads every board', () {
    expect(
      ticksForTables(['*']),
      containsAll([
        drawerTickProvider,
        ticketTickProvider,
        kitchenTickProvider,
        deliveryTickProvider,
        bookingTickProvider,
        floorTickProvider,
        catalogTickProvider,
        syncTickProvider,
      ]),
    );
  });

  test('the waiting taps move the tap question and nothing else', () {
    expect(CoreTables.taps, 'loyalty_taps');
    expect(ticksForTables(['loyalty_taps']), [tapTickProvider]);
    expect(ticksForTables(['orders']), isNot(contains(tapTickProvider)));
  });

  test('the customers move the Customers tab and nothing else', () {
    expect(CoreTables.customers, 'customers');
    expect(ticksForTables(['customers']), [customersTickProvider]);
    expect(ticksForTables(['*']), contains(customersTickProvider));
  });

  test('an unknown table bumps nothing', () {
    expect(ticksForTables(['nope']), isEmpty);
  });
}
