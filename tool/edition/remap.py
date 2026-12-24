#!/usr/bin/env python3
"""The --remap-path-prefix flags of the edition's build, as CARGO_ENCODED_RUSTFLAGS wants them.
rustc takes the last one that fits, so the general ones come first."""
import os
import sys
from pathlib import Path

stage = Path(sys.argv[1]).resolve()
home = Path.home()
pairs = [(home, 'home'), (os.environ.get('CARGO_HOME') or home / '.cargo', 'cargo'), (os.environ.get('RUSTUP_HOME') or home / '.rustup', 'rustup'), (stage, 'src')]
for crate in sorted([*(stage / 'rust-core/crates').iterdir(), *(stage / 'rust-core/shared/crates').iterdir()]):
    short = 'src/' + crate.name.split('-', 1)[-1]
    # Cargo names a workspace's own files from its root, and the others in full.
    pairs += [(crate, short), (crate.relative_to(stage / 'rust-core'), short)]
print('\x1f'.join(f'--remap-path-prefix={a}={b}' for a, b in pairs), end='')
