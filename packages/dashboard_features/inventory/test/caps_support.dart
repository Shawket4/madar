// A persona with some of its capabilities taken away, for the tests of a
// control the server would refuse (FDASH-W2-8).
import 'package:dashboard_api/mock.dart';

/// Answers `/authz/me` for [persona] without [drop].
void grantWithout(MockServer server, Persona persona, Set<String> drop) =>
    server.on(
      'GET',
      '/authz/me',
      (req) => MockResponse.ok({
        'user_id': persona.userId,
        'capabilities': [
          for (final c in persona.capabilities)
            if (!drop.contains(c)) c,
        ],
        'ask_manager': <String>[],
        'limits': <String, Object>{},
        'owner': false,
        'platform': false,
        'role_kinds': persona.roleKinds,
        'epoch': 1,
        'spec_version': 2,
      }),
    );
