/// What Settings › Till rules reads besides the business and its branches, and
/// what a hover on its rail row warms.
library;

import 'package:dashboard_api/dashboard_api.dart' show UserPublic;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `GET /users?org_id=`: the people with a closing report of their own. The
/// same read as People, so the realtime key is shared and a change there
/// refreshes the list.
final tillUsersProvider = FutureProvider.autoDispose
    .family<List<UserPublic>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/users?org_id=$orgId'));
      return ref.watch(apiProvider).users.listUsers(orgId: orgId);
    });

/// May this person read the business's own rules? Without it the page never
/// asks for the business.
bool readsBusinessRules(Authz a) => a.can(Cap.orgSettingsRead);

/// May they open the page? Whoever edits branches may: it is the only home of
/// a branch's own till rules.
bool opensTillRules(Authz a) =>
    readsBusinessRules(a) || a.can(Cap.branchesEdit);

void prefetchTillRules(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId == null) return;
  final authz = warm.read(authzProvider);
  if (!authz.ready || !opensTillRules(authz)) return;
  if (readsBusinessRules(authz)) warm(currentOrgProvider);
  warm(branchesProvider);
  if (authz.can(Cap.staffUsersRead)) warm(tillUsersProvider(orgId));
}
