/// A form's state as a hand-written notifier: no `setState`, one value
/// replaced whole (the factory area's `FormCell`, kept per area so the areas
/// never import each other).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

class ValueCell<T> extends Notifier<T> {
  ValueCell(this._init);

  final T Function() _init;

  @override
  T build() => _init();

  void set(T value) => state = value;

  void update(T Function(T current) change) => state = change(state);
}
