import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// What the arrivals list says beyond the booking itself. Nothing here: the
// edition's build puts its own file in this one's place (tool/edition/overlay).

/// Lines the row's second text may take.
int get arrivalLines => 1;

/// Where the party of [bookingId] booked, when known.
String? arrivalSource(WidgetRef ref, String bookingId) => null;

/// How far they are, when known.
Widget? arrivalPill(WidgetRef ref, String bookingId) => null;
