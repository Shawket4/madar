#!/usr/bin/env python3
"""Fails when the edition's built app holds what the edition does not have.

    check.py OUT_DIR     the folder build.sh wrote (macos/, android/, ios/, windows/, linux/)

Reads every file of every app, archives opened, for the names in stage.py's NAMES (the shared code's
own words, which the build renames) and for the bridge functions the app calls but its library lacks.
"""
import json
import re
import sys
import zipfile
from pathlib import Path

from stage import NAMES, SAME_BYTES

# Not ours: a word list inside a compression library, and the like. (text around the hit, why)
# Google's engine, downloaded ready built: nothing of ours is compiled into it, and it lists the names of
# certificate fields and accessibility roles (proofOfDelivery, comboBoxGrouping). An App Bundle also carries, for the
# store alone, the engine's list of symbols and the names of Google's Java classes.
ENGINE = ('FlutterMacOS', 'Flutter', 'libflutter.so', 'flutter_windows.dll', 'libflutter_linux_gtk.so', 'icudtl.dat',
          'libflutter.so.sym', 'proguard.map')
KNOWN = [
    (rb'(?s)timedownlifeleftback.{122764}', 'the dictionary every brotli library carries: common words of the web'),
    (rb'any_item_costbirthday_giftcardmax_', 'three field names of a loyalty scan, which a Windows library stores with nothing between them'),
]
# An Intel program loads them in pieces: sixteen bytes, or eight with machine code right behind (its first byte may be a letter).
KNOWN += [(re.escape(s[:16].encode()) + b'|' + re.escape(s[:8].encode()) + rb'(?=[h-o]?[^\x20-\x7e])',
           'bytes both the till and the server compute from') for s in SAME_BYTES]


def files(out):
    for path in sorted(p for t in ('macos', 'android', 'ios', 'windows', 'linux') for p in (out / t).rglob('*') if p.is_file() and not p.is_symlink()):
        if path.suffix in ('.apk', '.aab'):
            with zipfile.ZipFile(path) as z:
                for n in z.namelist():
                    yield f'{path.name}!{n}', z.read(n)
        else:
            yield path.relative_to(out).as_posix(), path.read_bytes()


def words(data):
    """The forbidden words in `data`, less the known places."""
    low = data.lower()
    spans = [m.span() for text, _ in KNOWN for m in re.finditer(text, low)]
    found = {}
    # Last: Madar's own addresses, as the build tree spells them.
    for name in [*NAMES, 'tapp-pos.']:
        for kind in {name, name.replace('_', '-'), name.replace('_', ' '), name.replace('_', '')} if '_' in name else {name}:
            for enc in ('utf-8', 'utf-16-le'):
                for m in re.finditer(re.escape(kind.encode(enc)), low):
                    if not any(a <= m.start() < b for a, b in spans):
                        found.setdefault(kind, re.sub(rb'[^\x20-\x7e]+', b'~', data[max(0, m.start() - 40):m.end() + 40]).decode())
    return found


def pictures():
    """A piece from the middle of every brand picture in the checkout, by name. A picture's words are not
    text, so words() never sees them. Icons a platform's tools pack again (res/, Assets.car) can slip by."""
    root = Path(__file__).resolve().parents[2]
    found = {}
    for folder in ('packages/design_system', 'packages/features/checkout', 'apps/madar', 'rust-core/crates/madar-core'):
        for p in (root / folder / 'assets').rglob('*.png'):
            data = p.read_bytes()
            found[str(p.relative_to(root))] = data[len(data) // 2:][:64]
    if not any(name.endswith('receipt-chit.png') for name in found):
        sys.exit('the brand pictures moved: tell pictures() where')
    return found


def lost_words(out):
    """The translations the core's build dropped (build.rs): a screen asking for one would show its key."""
    key = re.compile(r'^\s*"([a-z0-9_]+(?:\.[a-z0-9_]+)+)" =>', re.M)
    # Cargo's folder for a build script: name-hash/ up to 1.98, name/hash/ in newer ones.
    kept = [*out.rglob('tapp-core-*/out/i18n.rs'), *out.rglob('tapp-core/*/out/i18n.rs')]
    if not kept:
        sys.exit(f'no words of the edition under {out}: was the core built there?')
    kept = max(kept, key=lambda p: p.stat().st_mtime)
    whole = out / 'stage/rust-core/crates/tapp-core/src/i18n.rs'
    return {k.encode() for k in set(key.findall(whole.read_text())) - set(key.findall(kept.read_text()))}


def bridge_calls(folder):
    """The bridge functions left in the app after the compiler dropped what nothing reaches: its own
    list of what it built, read back through the names it changed."""
    names = json.loads((folder / 'names.json').read_text())
    real = dict(zip(names[1::2], names[0::2]))
    parts = {real.get(p, p) for f in json.loads((folder / 'sizes.json').read_text()) for p in re.split(r'[^\w$]+', f['n'])}
    return {m[1].lower() for m in (re.match(r'crateApi[A-Za-z]+?TappBridge(\w+)', p) for p in parts) if m}


def main():
    out, bad, seen = Path(sys.argv[1]).resolve(), 0, 0
    lost = lost_words(out)
    brand = pictures()
    allowed = set((out / 'stage/rust-core/crates/tapp-frb/edition.txt').read_text().split())
    allowed = {a.replace('_', '') for a in allowed}
    called = {t.name: bridge_calls(t) for t in (out / 'symbols').iterdir()}
    for name, calls in sorted(called.items()):
        # A call the library does not hold stops the whole app when it is made.
        for call in sorted(calls - allowed):
            bad += 1
            print(f"{name}: calls {call}, which the edition's library does not hold (edition.txt)")
    for name, data in files(out):
        seen += 1
        if name.rsplit('/', 1)[-1] in ENGINE:
            continue
        # An AppImage is one compressed file, whose bytes spell words by chance: build.sh lays our files in it beside it.
        for hit, around in words(name.encode() + b'\n' + (b'' if name.endswith('.AppImage') else data)).items():
            bad += 1
            print(f'{name}: {hit}: …{around}…')
        for picture in (p for p, piece in brand.items() if piece in data):
            bad += 1
            print(f'{name}: the picture {picture}')
        # The app's own compiled code: its texts are whole runs of plain characters.
        if name.endswith(('App.framework/Versions/A/App', 'App.framework/App', 'libapp.so', 'data/app.so')):
            for key in sorted(lost & set(re.findall(rb'[a-z0-9_]+(?:\.[a-z0-9_]+)+', data))):
                bad += 1
                print(f'{name}: asks for the words of {key.decode()}, which the edition does not have')
    if not seen or not called or not all(called.values()):
        sys.exit(f'no app in {out}, or no list of what the compiler put in it')
    print(f'{seen} files read, {", ".join(f"{len(c)} bridge calls in {n}" for n, c in sorted(called.items()))}, {bad} problems')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
