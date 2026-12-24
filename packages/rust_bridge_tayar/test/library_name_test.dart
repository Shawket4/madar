// The generated bindings open the Rust library by this name. The generator
// writes 'UNKNOWN' when it cannot read the crate (its `cargo metadata` failed:
// a madar-shared crate not pinned yet, say) and reports success; the app then
// never gets past its splash on Android, and no other test notices: they all
// run on fakes or open the library by its path. An iPhone hides it too: there
// the library is inside the app and the name is never used.

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge_tayar/src/generated/frb_generated.dart';

void main() {
  test('the bindings know the name of the library they open', () {
    expect(
      TayarRust.kDefaultExternalLibraryLoaderConfig.stem,
      'madar_frb_tayar',
      reason: 'run tool/gen-bindings-tayar.sh again, from a tree that resolves',
    );
  });
}
