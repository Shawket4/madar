import 'package:rust_bridge_dashboard/src/generated/api/bridge.dart';
import 'package:rust_bridge_dashboard/src/generated/api/error.dart';

/// Localize a [MadarError] exactly the way the native apps do (their
/// `humanMessage`): host-side conditions get core-localized strings; server
/// and validation details pass through verbatim.
extension MadarErrorMessage on MadarBridge {
  String humanMessage(MadarError e) {
    return switch (e) {
      // A firewall or WAF answering in the server's place (`net::BLOCKED_UPSTREAM`).
      MadarError_Offline(
        detail:
            'blocked before reaching the Madar server (403 without a Madar answer)',
      ) =>
        tr(key: 'err.blocked_upstream'),
      // The dashboard has no offline sign-in: no connection is just that.
      MadarError_Offline() => tr(key: 'err.needs_connection'),
      MadarError_Unauthenticated(:final detail) => _or(detail),
      // Keep the FIELD in the message: bare details read as "is required" with
      // no subject. Prettify ("password is required" — underscores spaced).
      MadarError_Validation(:final field, :final detail) => _or(
        field.trim().isEmpty ? detail : '${field.replaceAll('_', ' ')} $detail',
      ),
      // The server's limiter: slow down, in the app's language.
      MadarError_Server(status: 429) => tr(key: 'staff.err_rate_limited'),
      MadarError_Server(:final detail) => _or(detail),
      MadarError_Transient() => tr(key: 'err.network'),
      // A plan refusal: the plan's own sentence in the app's language.
      MadarError_Forbidden(:final resource)
          when planRefusalWords(resource: resource) != null =>
        planRefusalWords(resource: resource)!,
      MadarError_Forbidden(resource: 'ORG_SUSPENDED') => tr(
        key: 'login.org_suspended',
      ),
      // Any other CODED refusal: the server's own sentence says why, where
      // "no permission" would send the owner hunting for a missing grant.
      MadarError_Forbidden(:final resource, :final action)
          when _coded.hasMatch(resource) && action.trim().isNotEmpty =>
        action,
      MadarError_Forbidden() => tr(key: 'err.not_allowed'),
      MadarError_Internal(:final detail) => _or(detail),
    };
  }

  /// A refusal code (`ORG_SUSPENDED`), as opposed to a resource name.
  static final _coded = RegExp(r'^[A-Z][A-Z0-9_]+$');

  String _or(String detail) =>
      detail.trim().isEmpty ? tr(key: 'err.generic') : detail;
}
