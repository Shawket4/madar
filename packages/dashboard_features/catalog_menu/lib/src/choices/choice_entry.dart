/// How a choice made on a drink from Studio joins the drink's local attached
/// list.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/menu_providers.dart';
import '../studio/studio_model.dart';

/// [attached] plus the choice [choiceId] when the drink's list lacks it (the
/// server already attached it; Studio's own next save must keep it).
Future<List<AttachDraft>> withMadeChoice(
  WidgetRef ref, {
  required String orgId,
  required String choiceId,
  required List<AttachDraft> attached,
}) async {
  if (attached.any((a) => a.groupId == choiceId)) return attached;
  try {
    final groups = await ref.read(
      modifierGroupsProvider((orgId: orgId, includeInactive: false)).future,
    );
    final g = groups.where((x) => x.id == choiceId).firstOrNull;
    return g == null ? attached : [...attached, attachFromGroup(g)];
  } on Object {
    return attached;
  }
}
