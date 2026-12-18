/// "Who's serving?" (owner, 2026-12-09): when a till asks who served a sale.
/// The organisation sets the rule and a branch may keep its own; a branch's
/// `serve_pick` null follows the business, which is not the same as Off. The
/// server resolves the two (`serve_pick_effective`); these are the words the
/// branch dialog uses for each rule (the web's `features/serve-pick/util.ts`).
library;

import 'package:dashboard_api/dashboard_api.dart' show Branch, Org, ServePick;
import 'package:dashboard_core/dashboard_core.dart' show Translator;

/// The select's value for "Same as the business" (sent as an explicit null).
const String kServePickInherit = 'inherit';

/// A rule's name: Off, At Charge, At handover.
String servePickLabel(Translator t, ServePick v) => switch (v) {
  ServePick.off => t('servePick.off'),
  ServePick.atCharge => t('servePick.atCharge'),
  ServePick.atHandover => t('servePick.atHandover'),
  _ => v.value,
};

/// What a rule does, in one line.
String servePickHintText(Translator t, ServePick v) => switch (v) {
  ServePick.off => t('servePick.offHint'),
  ServePick.atCharge => t('servePick.atChargeHint'),
  ServePick.atHandover => t('servePick.atHandoverHint'),
  _ => '',
};

/// The business's rule as far as this screen knows it: the organisation's own
/// when it could be read (only with `org.settings.read`), else what a branch
/// that follows the business resolves to, else unknown (null).
ServePick? businessServePick(Org? org, Branch? branch) =>
    org?.servePick ??
    (branch != null && branch.servePick == null
        ? branch.servePickEffective
        : null);
