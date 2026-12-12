/// Madar POS — Customers: every customer this till holds, most recent first,
/// searchable, with the open one's profile beside the table.
///
/// `CustomersScreen` is the rail's Customers tab. The profile itself (their
/// figures, their usual, favourites coloured by how strong the habit is,
/// what is worth knowing) is feature_checkout's `CustomerProfileBody`, the
/// same body the customer card and the cart's customer bar open, so a
/// customer reads the same wherever they are looked at.
///
/// Everything is the core's local read; adding lines is the shell's
/// `onStartOrder` (the counter's order for that customer).
library;

export 'src/customers_provider.dart'
    show
        CustomersNotifier,
        CustomersState,
        customersProvider,
        kCustomersPageSize;
export 'src/customers_screen.dart'
    show
        CustomerProfileScreen,
        CustomersScreen,
        StartCustomerOrder,
        customerColumns,
        customerPaneWidth;
