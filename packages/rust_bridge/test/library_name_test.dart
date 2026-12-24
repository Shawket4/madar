// The generated bindings open the Rust library by this name. The generator
// writes 'UNKNOWN' when it cannot read the crate (its `cargo metadata` failed:
// a madar-shared crate not pinned yet, say) and reports success; the app then
// never gets past its splash, and no other test notices: they all run on fakes
// or open the library by its path.

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/src/generated/frb_generated.dart';

void main() {
  test('the bindings know the name of the library they open', () {
    expect(
      RustBridge.kDefaultExternalLibraryLoaderConfig.stem,
      'madar_frb',
      reason: 'run tool/gen-bindings.sh again, from a tree that resolves',
    );
  });
}
