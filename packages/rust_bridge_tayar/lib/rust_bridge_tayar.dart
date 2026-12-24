/// Tayar's FFI bridge to madar-core via flutter_rust_bridge.
///
/// A SEPARATE bindings binary from the POS, dashboard and staff bridges, and
/// two of them never go into one app. Consumers get `BridgeTayar`, the records
/// it draws from and its one refusal; the generated internals stay private.
library;

export 'src/generated/api/tayar.dart' hide TayarBridge;
export 'src/tayar.dart';
