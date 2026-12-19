/// What Settings > Tills reads besides the org: the people of the org, for
/// the summary's "tellers with their own setting" rows (owner 2026-12-19,
/// Release D, S13).
library;

import 'package:dashboard_api/dashboard_api.dart' show UserPublic;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `GET /users?org_id=`: same read as the Users page, so the realtime key is
/// shared and a change there refreshes the summary.
final tillUsersProvider = FutureProvider.autoDispose
    .family<List<UserPublic>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/users?org_id=$orgId'));
      return ref.watch(apiProvider).users.listUsers(orgId: orgId);
    });
