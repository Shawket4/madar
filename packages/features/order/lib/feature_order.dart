/// Madar POS — Sell, the Floor, and the Bill.
///
/// The three screens the redesign put at the centre of the till, over the
/// shared `orderProvider` (one cart / board truth for every surface):
///
///   * `TakeawaySellScreen` / `TableOrderScreen` — the menu beside ONE cart
///                     (a column on an iPad, a bar on a phone); the counter
///                     screen and, entered from a table or a bill, the round
///                     builder.
///   * `FloorScreen` — the room, plan-first on an iPad and list-first on a
///                     phone; one tap, one sheet, contents by state.
///   * `BillScreen`  — one bill, full screen: rounds, lines, subtotal, add a
///                     round, move, void, and (teller) Charge.
///   * `BillsScreen` — the waiter's tab: every open bill, mine first.
///
/// Which side a feature falls on is the shell's to decide: `canCharge` on
/// the Floor, the Bills tab and the Bill says whether taking money is
/// offered, and the shell that mounts them passes it.
library;

export 'src/bill_screen.dart' show BillScreen;
export 'src/bills_screen.dart' show BillsScreen;
export 'src/clash_alert.dart' show ClashWatch;
export 'src/customer_picks.dart'
    show CustomerPicksBar, addProfileLines, startOrderFor;
export 'src/floor_screen.dart'
    show FloorBookingNotifier, FloorScreen, FloorView, floorBookingProvider;
export 'src/order_providers.dart'
    show
        CartNotifier,
        CartState,
        OrderNotifier,
        OrderState,
        cartMetaWith,
        cartProvider,
        orderProvider;
export 'src/sale_on_screen.dart'
    show
        BillOnScreen,
        CartOnScreen,
        SaleOnScreen,
        SaleOnScreenMarker,
        SaleOnScreenNotifier,
        saleOnScreenProvider;
export 'src/sell_screen.dart'
    show MenuGrid, OrderScreen, TableOrderScreen, TakeawaySellScreen;
export 'src/staff_drink_sheet.dart'
    show StaffDrinkSheet, StaffDrinkTile, showStaffDrinkSheet;
export 'src/table_clear_prompt.dart'
    show listenForTableClear, showTableClearPrompt;
export 'src/table_history_sheet.dart' show showTableHistory;
export 'src/tables_screen.dart'
    show TablePick, TableStatusWords, showTablePickerSheet;
export 'src/tap_question.dart'
    show
        TapQuestion,
        TapQuestionHost,
        TapQuestionNotifier,
        TapQuestionState,
        tapQuestionDueProvider,
        tapQuestionProvider;
export 'src/tap_queue.dart' show TapQueueBar, switchTappedCustomer;
