/// The Debit notes tab: the notes that lower what is owed (goods returned, a
/// price allowance), with what of each is still on account.
library;

import 'package:dashboard_api/dashboard_api.dart' show DocKind;
import 'package:flutter/widgets.dart';

import 'bills_tab.dart';

class DebitNotesTab extends StatelessWidget {
  const DebitNotesTab({required this.orgId, super.key});

  final String orgId;

  @override
  Widget build(BuildContext context) => DocsListTab(
    orgId: orgId,
    kinds: const [DocKind.debitNote],
    emptyKey: 'payables.empty.debitNotes',
    keyPrefix: 'debit-notes',
  );
}
