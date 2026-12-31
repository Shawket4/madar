/// Madar POS — Charge, the Done card, and the loyalty moments.
///
/// One drawer for every caller: `showCharge(context, ChargeTarget.cart())`,
/// `.bill(ticket)`, `.online(order)` presents the tender drawer (a centred
/// modal on a tablet, a full-height sheet on a phone), takes the money
/// through the one bridge call that caller has, and slides the `DoneCard`
/// down over the host (in Fast mode's panel, Done is a `DonePage` in place
/// of the menu instead). State lives in `checkoutProvider`; the session
/// starts itself.
///
/// Also exported: `ReceiptSheet` (a receipt preview with Print + Done) and
/// `ReceiptPaper`, for the history and till screens' reprints.
library;

export 'src/charge_sheet.dart'
    show
        ChargeOpenNotifier,
        ChargeSheet,
        DoneCardCallback,
        chargeOpenProvider,
        chargeTwoColumns,
        discountLabel,
        kChargeTwoColumnMinWidth,
        showCartDiscountPicker,
        showCharge;
export 'src/charge_strings.dart' show chargeTr;
export 'src/charge_target.dart'
    show
        BillChargeTarget,
        CartChargeTarget,
        ChargeOutcome,
        ChargeTarget,
        OnlineChargeTarget,
        afterPaymentWord;
export 'src/checkout_provider.dart'
    show
        ChargeBlock,
        CheckoutNotifier,
        CheckoutState,
        CheckoutSummary,
        checkoutProvider;
export 'src/customer_card.dart'
    show CustomerCardSheet, LinkedCustomerRow, showCustomerCard;
export 'src/customer_profile.dart'
    show
        AddProfileLines,
        CustomerBalanceCard,
        CustomerProfileBody,
        CustomerTierTag,
        ProfileHue,
        customerBalanceProvider,
        customerProfileProvider,
        insightHue,
        showCustomerProfile,
        showEditCustomer,
        strengthHue,
        tierHue,
        tierLook;
export 'src/customer_sheet.dart' show CustomerSheet;
export 'src/delivery_printing.dart' show printDeliveryPaper;
export 'src/discount_sheet.dart' show cartDiscountLabel, showCartDiscountSheet;
export 'src/done_card.dart'
    show DoneCard, DoneCardResult, DonePage, showDoneCard, showDonePage;
export 'src/hub_questions.dart'
    show HubAskNow, HubQuestionHost, hubAskNowProvider;
export 'src/hub_way_on.dart' show HubWay, HubWayOn, hubCodeOf;
export 'src/kitchen_chit_sheet.dart'
    show
        CartChitPreviewNotifier,
        CartChitPreviewState,
        CartKitchenChitSheet,
        ChitPreviewNotifier,
        ChitPreviewState,
        KitchenChitPaper,
        KitchenChitSheet,
        cartChitPreviewProvider,
        chitPreviewProvider,
        sayChitPrint;
export 'src/kitchen_papers.dart'
    show KitchenPapersHost, printCartToKitchen, printOwnKitchenPapers;
export 'src/loyalty_award_sheet.dart' show LoyaltyAwardSheet;
export 'src/loyalty_scan_sheet.dart' show LoyaltyScanSheet;
export 'src/loyalty_words.dart' show loyaltyTrackProgress, loyaltyUnit;
export 'src/manager_approval_sheet.dart' show askManagerWith;
export 'src/money_back.dart'
    show
        MoneyGoesBack,
        MoneyWays,
        MoneyWaysNotifier,
        moneyLegsText,
        moneyWaysProvider;
export 'src/order_flow.dart'
    show
        FlowCloseAllButton,
        FlowStrip,
        FlowUnitSheet,
        flowGlyph,
        flowStepLabel,
        flowTone,
        flowUnitTitle,
        flowWaitLabel,
        kFlowStripHeight,
        showFlowUnitSheet;
export 'src/payment_ways.dart'
    show PaymentWays, SplitAllocator, SplitLegs, paymentGlyph;
export 'src/receipt_paper.dart' show ReceiptPaper;
export 'src/receipt_printing.dart'
    show
        PrintState,
        buildCartKitchenChit,
        buildCartLineChit,
        buildCartLineRecipeChit,
        kPrintTimeout,
        kReceiptChars,
        openCashDrawer,
        printCartLineChit,
        printReceiptView,
        printerBrandOf,
        withinPrintTimeout;
export 'src/receipt_sheet.dart'
    show
        PrintPreviewFrame,
        ReceiptPreviewNotifier,
        ReceiptPreviewState,
        ReceiptSheet,
        receiptPreviewProvider;
export 'src/refused_bill.dart'
    show
        PickBillTable,
        RefusedBillNotice,
        billWordKey,
        refusedBillKey,
        refusedBillWord,
        resendBeforeCharge;
export 'src/riders.dart'
    show
        RiderPane,
        RidersStrip,
        deliveryTitle,
        printBagSlip,
        shopUsesRidersProvider,
        showRiderPane,
        showSendSheet;
export 'src/serve_pick.dart'
    show
        ServePickSection,
        handOverOrAsk,
        serveChargerLabel,
        showServePickCloseAllSheet;
export 'src/serve_split_panel.dart' show ServeSplitPanel;
export 'src/tap_award.dart'
    show
        CartCustomerRemoval,
        LastSale,
        TapQueueNotifier,
        lastSaleProvider,
        sameCartOrder,
        takeCustomerOffCart,
        tapMemberId,
        tapQueueProvider;
export 'src/who_serving.dart' show WhoServing;
export 'src/who_serving_provider.dart'
    show
        WhoServingNotifier,
        WhoServingState,
        handoverServingProvider,
        whoServingProvider;
