/// A record page's form over what the server says: only the fields the person
/// touched are held; every other one follows the server, so a refresh that
/// lands while they type never replaces the typing, and never goes stale.
library;

class FormDraft {
  FormDraft(this._stored);

  Map<String, Object?> _stored;
  final Map<String, Object?> _typed = {};

  T get<T>(String field) =>
      (_typed.containsKey(field) ? _typed[field] : _stored[field]) as T;

  void set(String field, Object? value) {
    if (_stored[field] == value) {
      _typed.remove(field);
    } else {
      _typed[field] = value;
    }
  }

  bool get dirty => _typed.isNotEmpty;

  /// [field] is not what the server has.
  bool touched(String field) => _typed.containsKey(field);

  /// The server answered again.
  void follow(Map<String, Object?> stored) {
    _stored = stored;
    _typed.removeWhere((k, v) => stored[k] == v);
  }

  /// What a Save sends: hand it to [saved] once it went through.
  Map<String, Object?> get sent => {..._typed};

  /// [sent] was saved: it is what the server has. What was typed since stays.
  void saved(Map<String, Object?> sent) => follow({..._stored, ...sent});

  void discard() => _typed.clear();
}
