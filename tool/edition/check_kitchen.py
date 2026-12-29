#!/usr/bin/env python3
"""Fails when the edition's built kitchen app holds what the edition does not have.

    check_kitchen.py OUT_DIR     the folder build-kitchen.sh wrote (android/, ios/, linux/)

As check.py for the till: the same forbidden words, in every file of every app, archives opened. The app's libraries
say a few of them themselves; those are forbidden in our own sources instead, which are read as they were built.
"""
import sys
from pathlib import Path

from check import files, words

# Read in the libraries, 2026-12-28: an icon called Warehouse, the kinds a text field may be (giftCardNumber,
# loyalty...), the role combobox, and "delivery" and "accounting" in comments and names of React Native.
LIBRARIES = {'warehouse', 'loyalty', 'gift_card', 'gift-card', 'gift card', 'giftcard', 'combo', 'delivery', 'accounting'}
OURS = ('apps/kitchen/app.json', 'apps/kitchen/src', 'apps/kitchen/plugins', 'apps/kitchen/src-tauri/src', 'apps/kitchen/src-tauri/tauri.conf.json')


def ours(stage):
    for part in OURS:
        path = stage / part
        for f in [path] if path.is_file() else sorted(p for p in path.rglob('*') if p.is_file() and '.test.' not in p.name):
            yield f'our own {f.relative_to(stage)}', f.read_bytes()


def problems(named, but=frozenset()):
    for name, data in named:
        for hit, around in words(name.encode() + b'\n' + (b'' if name.endswith('.AppImage') else data)).items():
            if hit not in but:
                yield f'{name}: {hit}: …{around}…'


def main():
    out = Path(sys.argv[1]).resolve()
    built = list(files(out))
    if not built:
        sys.exit(f'no app in {out}')
    bad = [*problems(ours(out / 'stage')), *problems(built, LIBRARIES)]
    print(*bad, f'{len(built)} files read, {len(bad)} problems', sep='\n')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
