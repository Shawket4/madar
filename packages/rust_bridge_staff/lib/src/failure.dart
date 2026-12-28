import 'package:rust_bridge_staff/src/generated/api/bridge.dart';
import 'package:rust_bridge_staff/src/generated/api/error.dart';

/// Localize a [MadarError] for the staff app: host-side conditions get
/// core-localized strings; server and validation details pass through
/// verbatim.
extension MadarErrorMessage on MadarBridge {
  String humanMessage(MadarError e) => staffErrorText(e, (k) => tr(key: k));
}

/// The core's detail for a 403 that did not come from the Madar server.
const String blockedUpstreamDetail =
    'blocked before reaching the Madar server (403 without a Madar answer)';

/// The staff app's words for [e]; [words] looks up a core i18n key.
String staffErrorText(MadarError e, String Function(String key) words) {
  String or(String detail) =>
      detail.trim().isEmpty ? words('err.generic') : detail;
  return switch (e) {
    // A firewall or WAF answering in the server's place
    // (`net::BLOCKED_UPSTREAM`): the phone is online, the network blocks us.
    MadarError_Offline(detail: blockedUpstreamDetail) => words(
      'err.blocked_upstream',
    ),
    // Dawam has no offline sign-in to set up (that is the POS teller's
    // sentence, E2E clocking C1): offline, an action that needs the server
    // says so.
    MadarError_Offline() => words('staff.needs_connection'),
    MadarError_Unauthenticated(:final detail) => or(detail),
    // Keep the FIELD in the message: bare details read as "is required" with
    // no subject. Prettify ("password is required" — underscores spaced).
    MadarError_Validation(:final field, :final detail) => or(
      field.trim().isEmpty ? detail : '${field.replaceAll('_', ' ')} $detail',
    ),
    MadarError_Server(:final detail) => or(detail),
    MadarError_Transient() => words('err.network'),
    MadarError_Forbidden() => words('err.not_allowed'),
    MadarError_Internal(:final detail) => or(detail),
  };
}
