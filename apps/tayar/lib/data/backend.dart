import 'package:tayar/data/models.dart';

/// Why the server said no. The screens hold the words (`error.<name>`).
enum RiderError implements Exception {
  badPhone,
  badCode,

  /// No shop has this number as a rider.
  notRegistered,

  /// A code went out less than a minute ago.
  codeWait,

  /// The code ran out, or was tried too often.
  codeExpired,

  /// The offer ran out, or another rider took it.
  offerGone,

  /// Already carrying as many orders as one rider may.
  tooMany,

  /// The order is not at the step this action needs.
  wrongStep,

  /// Signed in on another phone, or let go by the shop.
  signedOut,

  /// The server could not be reached, or did not answer.
  noConnection,
}

/// Everything the app asks of the server: Madar's, or the demo's pretend one.
abstract interface class RiderBackend {
  RiderSnapshot get snapshot;
  Stream<RiderSnapshot> get changes;

  /// The time on the branch's clock. Screens never read the phone's own.
  DateTime now();

  /// How long an offer waits for an answer.
  Duration get offerLasts;

  Future<void> requestCode(String phone);
  Future<void> signIn(String phone, String code);
  Future<void> signOut();

  Future<void> setOnline({required bool online});
  Future<void> accept(String orderId);
  Future<void> decline(String orderId);

  /// Hands an order back before it is picked up.
  Future<void> giveBack(String orderId);
  Future<void> pickUp(String orderId);
  Future<void> deliver(String orderId);
  Future<void> fail(String orderId, FailReason reason);
  Future<void> returned(String orderId);

  void dispose();
}
