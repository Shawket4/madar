/// Is this the separate edition (`--dart-define=EDITION=true`)?
///
/// A compile-time constant: what stands behind `if (!kEdition)` is not in the
/// edition's build at all, words included. It pairs with the core's cargo
/// feature `edition`, whose library answers only the functions listed in
/// `rust-core/crates/madar-frb/edition.txt`; `tool/edition/check.sh` holds
/// the two together.
const bool kEdition = bool.fromEnvironment('EDITION');
