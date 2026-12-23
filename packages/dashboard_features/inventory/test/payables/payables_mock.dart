// A small set of bills, payments and what is owed, for the pages' tests and
// pictures: three suppliers of the seed, amounts in piastres, on the seed's
// clock (8 October 2026).
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_inventory/dashboard_inventory.dart';
import 'package:dashboard_inventory/src/area_seed.dart';

abstract final class PayT {
  static const docs = '/purchasing/orgs/{org_id}/docs';
  static const doc = '/purchasing/docs/{id}';
  static const postDoc = '/purchasing/docs/{id}/post';
  static const match = '/purchasing/docs/{id}/match';
  static const payments = '/purchasing/orgs/{org_id}/payments';
  static const postPayment = '/purchasing/payments/{id}/post';
  static const balances = '/purchasing/orgs/{org_id}/supplier-balances';
  static const aging = '/purchasing/orgs/{org_id}/aging';
  static const due = '/purchasing/orgs/{org_id}/due';
  static const statement = '/purchasing/suppliers/{id}/statement';
}

String billId(int n) => mockUuid('payables:bill:$n');
String paymentId(int n) => mockUuid('payables:payment:$n');
String installmentId(int bill, int seq) =>
    mockUuid('payables:installment:$bill:$seq');

final String nile = InvIds.supplier('nile-roasters');
final String delta = InvIds.supplier('delta-dairy');
final String metro = InvIds.supplier('metro');

final DateTime _at = DateTime.utc(2026, 10, 1, 9);

SupplierDoc _doc(
  int n, {
  required String supplierId,
  required String supplierName,
  required int subtotal,
  required int vat,
  DocKind kind = DocKind.bill,
  DocStatus status = DocStatus.posted,
  PayState? payState,
  int allocated = 0,
  String? due,
  bool onHold = false,
  int warnings = 0,
  String? theirNumber,
}) => SupplierDoc(
  allocated: allocated,
  branchId: SeedIds.zamalek,
  branchName: 'Zamalek',
  createdAt: _at,
  createdBy: mockUuid('payables:user'),
  deliveredTo: const ['Zamalek'],
  docDate: '2026-09-2$n',
  dueDate: due,
  id: billId(n),
  kind: kind,
  matchWarningCount: warnings,
  number: n,
  onHold: onHold,
  holdNote: onHold ? 'Two crates were short' : null,
  orgId: SeedIds.sabahOrg,
  payState: payState,
  postedAt: status == DocStatus.posted ? _at : null,
  purchaseOrders: const [],
  ref: kind == DocKind.debitNote ? 'DN-1' : 'BL-$n',
  residual: subtotal + vat - allocated,
  status: status,
  subtotal: subtotal,
  supplierId: supplierId,
  supplierName: supplierName,
  supplierNumber: theirNumber,
  total: subtotal + vat,
  vat: vat,
);

final List<SupplierDoc> _docs = [
  _doc(
    1,
    supplierId: nile,
    supplierName: 'Nile Roasters',
    subtotal: 1000000,
    vat: 140000,
    payState: PayState.partial,
    allocated: 570000,
    due: '2026-10-20',
    theirNumber: 'NR-2207',
  ),
  _doc(
    2,
    supplierId: delta,
    supplierName: 'Delta Dairy',
    subtotal: 322000,
    vat: 0,
    payState: PayState.notPaid,
    due: '2026-10-12',
    onHold: true,
  ),
  _doc(
    3,
    supplierId: metro,
    supplierName: 'Metro Wholesale',
    subtotal: 215000,
    vat: 0,
    status: DocStatus.draft,
    warnings: 1,
  ),
  _doc(
    4,
    supplierId: nile,
    supplierName: 'Nile Roasters',
    subtotal: 60000,
    vat: 0,
    kind: DocKind.debitNote,
  ),
];

final List<SupplierPayment> _payments = [
  SupplierPayment(
    allocated: 570000,
    allocations: [
      AllocationView(
        allocatedOn: '2026-10-02',
        amount: 570000,
        fromId: paymentId(1),
        fromKind: AllocationSource.payment,
        fromRef: 'PAY-1',
        id: mockUuid('payables:allocation:1'),
        installmentId: installmentId(1, 1),
        installmentSeq: 1,
        toDocId: billId(1),
        toRef: 'BL-1',
      ),
    ],
    amount: 570000,
    createdAt: _at,
    createdBy: mockUuid('payables:user'),
    id: paymentId(1),
    method: PaymentMethod.bankTransfer,
    number: 1,
    orgId: SeedIds.sabahOrg,
    paidOn: '2026-10-02',
    postedAt: _at,
    ref: 'PAY-1',
    status: PaymentStatus.posted,
    supplierId: nile,
    supplierName: 'Nile Roasters',
    unallocated: 0,
  ),
  SupplierPayment(
    allocated: 0,
    allocations: const [],
    amount: 322000,
    createdAt: _at,
    createdBy: mockUuid('payables:user'),
    id: paymentId(2),
    method: PaymentMethod.cheque,
    number: 2,
    orgId: SeedIds.sabahOrg,
    scheduledFor: '2026-10-12',
    ref: 'PAY-2',
    status: PaymentStatus.draft,
    supplierId: delta,
    supplierName: 'Delta Dairy',
    unallocated: 322000,
  ),
];

DueLine _due(
  int bill,
  int seq, {
  required int of,
  required String on,
  required int amount,
  required String supplierId,
  required String supplierName,
}) => DueLine(
  amount: amount,
  branchName: 'Zamalek',
  docId: billId(bill),
  dueDate: on,
  installmentId: installmentId(bill, seq),
  installmentsOf: of,
  ref: 'BL-$bill',
  residual: amount,
  scheduled: 0,
  seq: seq,
  supplierId: supplierId,
  supplierName: supplierName,
);

/// Answers what [registerInventoryMocks] does not: the bills & payments.
void registerPayablesMock(MockServer server) {
  final docs = [..._docs];
  final payments = [..._payments];
  String? one(MockRequest r, String key) => r.q(key);

  server.on('GET', PayT.docs, (r) {
    final rows = [
      for (final d in docs)
        if ((one(r, 'kind') ?? d.kind.value) == d.kind.value &&
            (one(r, 'status') ?? d.status.value) == d.status.value &&
            (one(r, 'supplier_id') ?? d.supplierId) == d.supplierId &&
            (one(r, 'pay_state') ?? d.payState?.value) == d.payState?.value)
          d,
    ];
    return MockResponse.ok(
      SupplierDocPage(items: rows, total: rows.length).toJson(),
    );
  });

  MockResponse full(String id) {
    final d = docs.firstWhere((d) => d.id == id);
    return MockResponse.ok({
      ...d.toJson(),
      'allocations': [
        for (final p in payments)
          for (final a in p.allocations)
            if (a.toDocId == id) a.toJson(),
      ],
      'installments': [
        if (d.kind == DocKind.bill)
          DocInstallment(
            allocated: d.allocated,
            amount: d.total,
            dueDate: d.dueDate ?? d.docDate,
            id: installmentId(d.number, 1),
            residual: d.residual,
            seq: 1,
          ).toJson(),
      ],
      'lines': [
        SupplierDocLine(
          id: mockUuid('payables:line:${d.number}'),
          description: 'Goods of the week',
          lineSubtotal: d.subtotal,
          lineTotal: d.total,
          position: 1,
          quantity: 1,
          unitPriceExact: d.subtotal.toDouble(),
          vat: d.vat,
          vatRateBp: d.vat == 0 ? 0 : 1400,
        ).toJson(),
      ],
    });
  }

  server
    ..on('GET', PayT.doc, (r) => full(r.pathParams['id']!))
    ..on(
      'GET',
      PayT.match,
      (r) => MockResponse.ok(
        DocMatch(
          docId: r.pathParams['id']!,
          billControl: BillControl.received,
          toleranceBp: 200,
          matchBlocks: false,
          blocksPosting: false,
          canApprove: true,
          warnings: const [],
          lines: const [],
        ).toJson(),
      ),
    )
    ..on('POST', PayT.postDoc, (r) {
      final i = docs.indexWhere((d) => d.id == r.pathParams['id']);
      docs[i] = SupplierDoc.fromJson({
        ...docs[i].toJson(),
        'status': 'posted',
        'pay_state': 'not_paid',
        'posted_at': _at.toIso8601String(),
      });
      return full(docs[i].id);
    })
    ..on('GET', PayT.payments, (r) {
      final rows = [
        for (final p in payments)
          if ((one(r, 'status') ?? p.status.value) == p.status.value &&
              (one(r, 'supplier_id') ?? p.supplierId) == p.supplierId)
            p,
      ];
      return MockResponse.ok(
        SupplierPaymentPage(items: rows, total: rows.length).toJson(),
      );
    })
    ..on('POST', PayT.postPayment, (r) {
      final i = payments.indexWhere((p) => p.id == r.pathParams['id']);
      payments[i] = SupplierPayment.fromJson({
        ...payments[i].toJson(),
        'status': 'posted',
        'paid_on': '2026-10-08',
        'posted_at': _at.toIso8601String(),
      });
      return MockResponse.ok(payments[i].toJson());
    })
    ..on(
      'GET',
      PayT.balances,
      (r) => MockResponse.ok(
        SupplierBalances(
          asOf: '2026-10-08',
          rows: [
            SupplierBalanceRow(
              balance: 510000,
              lastPaymentAmount: 570000,
              lastPaymentOn: '2026-10-02',
              onAccount: 60000,
              openBills: 1,
              overdue: 270000,
              supplierId: nile,
              supplierName: 'Nile Roasters',
            ),
            SupplierBalanceRow(
              balance: 322000,
              onAccount: 0,
              openBills: 1,
              overdue: 0,
              supplierId: delta,
              supplierName: 'Delta Dairy',
            ),
          ],
          totalBalance: 832000,
          totalOverdue: 270000,
        ).toJson(),
      ),
    )
    ..on(
      'GET',
      PayT.aging,
      (r) => MockResponse.ok(
        AgingReport(
          asOf: one(r, 'as_of') ?? '2026-10-08',
          rows: [
            AgingRow(
              d130: 270000,
              d3160: 0,
              d6190: 0,
              d90Plus: 0,
              notDue: 300000,
              onAccount: 60000,
              supplierId: nile,
              supplierName: 'Nile Roasters',
              total: 510000,
            ),
            AgingRow(
              d130: 0,
              d3160: 0,
              d6190: 0,
              d90Plus: 0,
              notDue: 322000,
              onAccount: 0,
              supplierId: delta,
              supplierName: 'Delta Dairy',
              total: 322000,
            ),
          ],
          totals: const AgingTotals(
            d130: 270000,
            d3160: 0,
            d6190: 0,
            d90Plus: 0,
            notDue: 622000,
            onAccount: 60000,
            total: 832000,
          ),
        ).toJson(),
      ),
    )
    ..on(
      'GET',
      PayT.due,
      (r) => MockResponse.ok(
        DueSchedule(
          today: '2026-10-08',
          groups: [
            DueGroupView(
              cashNeeded: 270000,
              group: DueGroup.overdue,
              lines: [
                _due(
                  1,
                  1,
                  of: 2,
                  on: '2026-10-05',
                  amount: 270000,
                  supplierId: nile,
                  supplierName: 'Nile Roasters',
                ),
              ],
            ),
            DueGroupView(
              cashNeeded: 322000,
              from: '2026-10-11',
              to: '2026-10-17',
              group: DueGroup.nextWeek,
              lines: [
                _due(
                  2,
                  1,
                  of: 1,
                  on: '2026-10-12',
                  amount: 322000,
                  supplierId: delta,
                  supplierName: 'Delta Dairy',
                ),
              ],
            ),
            DueGroupView(
              cashNeeded: 300000,
              from: '2026-10-18',
              group: DueGroup.later,
              lines: [
                _due(
                  1,
                  2,
                  of: 2,
                  on: '2026-10-20',
                  amount: 300000,
                  supplierId: nile,
                  supplierName: 'Nile Roasters',
                ),
              ],
            ),
          ],
        ).toJson(),
      ),
    )
    ..on(
      'GET',
      PayT.statement,
      (r) => MockResponse.ok(
        SupplierStatement(
          closingBalance: 510000,
          from: one(r, 'from') ?? '2026-10-01',
          to: one(r, 'to') ?? '2026-10-08',
          openingBalance: 0,
          supplierId: r.pathParams['id']!,
          supplierName: 'Nile Roasters',
          totalCredit: 1140000,
          totalDebit: 630000,
          lines: [
            StatementLine(
              balance: 1140000,
              credit: 1140000,
              debit: 0,
              date: '2026-10-01',
              deliveredTo: const ['Zamalek'],
              docId: billId(1),
              kind: LedgerKind.bill,
              purchaseOrders: const [],
              ref: 'BL-1',
              supplierNumber: 'NR-2207',
            ),
            StatementLine(
              balance: 570000,
              credit: 0,
              debit: 570000,
              date: '2026-10-02',
              deliveredTo: const [],
              kind: LedgerKind.payment,
              method: PaymentMethod.bankTransfer,
              paymentId: paymentId(1),
              purchaseOrders: const [],
              ref: 'PAY-1',
            ),
            StatementLine(
              balance: 510000,
              credit: 0,
              debit: 60000,
              date: '2026-10-04',
              deliveredTo: const [],
              docId: billId(4),
              kind: LedgerKind.debitNote,
              purchaseOrders: const [],
              ref: 'DN-1',
            ),
          ],
        ).toJson(),
      ),
    );
}

void _registerMocks(MockServer server, MockDb db) {
  registerInventoryMocks(server, db);
  registerPayablesMock(server);
  final org = db['orgs'].get(SeedIds.sabahOrg);
  db['orgs'].update(SeedIds.sabahOrg, {
    'modules': [...?org['modules'] as List?, 'payables'],
  });
}

/// The inventory area with its bills & payments answered too, for a business
/// that has the module.
final DashArea payablesArea = DashArea(
  key: inventoryArea.key,
  routes: inventoryArea.routes,
  registerMocks: _registerMocks,
  i18nSupplements: inventoryArea.i18nSupplements,
);
