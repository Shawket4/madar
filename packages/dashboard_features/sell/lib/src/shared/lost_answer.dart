/// A save whose answer never came (money, so it must not be done twice).
///
/// The server may hold it already. Until it says otherwise the form stays as
/// it was sent and Save sends that same request: with anything changed it
/// would be a second act beside the first.
library;

import 'package:dashboard_api/dashboard_api.dart' show ApiException;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether [error] leaves it open if the act was booked. After a first lost
/// answer ([before]) only a refusal of the act itself settles that: signed
/// out, not allowed or too many requests says nothing about the first try.
bool answerLost(Object error, {required bool before}) {
  if (error is! ApiException) return true;
  final status = error.status;
  if (before) return !const {400, 404, 409, 422}.contains(status);
  return status < 400 || status >= 500 || status == 408;
}

/// What the toast says of an answer that never came, a failing server's
/// included: "try again later" beside a form that says press again would be two
/// answers. `null` for a refusal, which has words of its own.
String? lostAnswerText(Object error, Translator t) =>
    answerLost(error, before: false) ? t('errors.saveUnconfirmed') : null;

/// [children] as they were sent, not to be changed while it is on its way
/// ([sending]) or [lost]; then with what to do about it above them.
class DashAsSent extends ConsumerWidget {
  const DashAsSent({
    required this.lost,
    required this.children,
    this.sending = false,
    this.words = 'tills.answerLost',
    super.key,
  });

  final bool lost;
  final bool sending;
  final String words;
  final List<Widget> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: Space.lg,
    children: [
      if (lost)
        Semantics(
          key: const ValueKey('answer-lost'),
          liveRegion: true,
          child: Text(
            ref.watch(tProvider)(words),
            style: DashType.bodyMedium.copyWith(
              color: context.madarColors.warning,
            ),
          ),
        ),
      ExcludeFocus(
        excluding: lost || sending,
        child: AbsorbPointer(
          absorbing: lost || sending,
          child: Opacity(
            opacity: lost ? 0.6 : 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.lg,
              children: children,
            ),
          ),
        ),
      ),
    ],
  );
}
