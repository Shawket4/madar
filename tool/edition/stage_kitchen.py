#!/usr/bin/env python3
"""Lay out the edition's kitchen screen app: apps/kitchen and the Rust core, under another name.

    stage_kitchen.py BRAND_DIR STAGE_DIR

As stage.py does for the till, and with its rules: copied fresh, renamed, the brand's pictures put in. It leaves out
push (no server of an edition sends any) and Firebase with it: a screen hears its shop's network and the live stream.
"""
import json
import shutil
import sys
import tempfile
from pathlib import Path

from stage import absent, brand, centred, copy, rename, settle, shared, sub, write_blank

FIREBASE = ('@react-native-firebase/', './plugins/with-firebase-pods')
DESKTOP_LOCK = 'apps/kitchen/src-tauri/Cargo.lock'


def who(b):
    """The kitchen app's names and id: the brand's own, else made from the till's."""
    name = b.get('KITCHEN_NAME') or f"{b['APP_NAME']} Kitchen"
    return name, b.get('KITCHEN_NAME_AR') or f"مطبخ {b['APP_NAME_AR']}", b.get('KITCHEN_ID') or f"{b['APP_ID']}.kitchen"


def rgb(argb):
    return '#' + argb[-6:]


def edit(path, change):
    data = json.loads(path.read_text())
    change(data)
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n')


def names(tree, b):
    name, name_ar, ident = who(b)
    app = tree / 'apps/kitchen'

    def expo(d):
        e = d['expo']
        e.update(name=name, slug='kitchen-screen')
        e['ios'].update(bundleIdentifier=ident)
        for gone in ('appleTeamId', 'googleServicesFile', 'entitlements'):
            e['ios'].pop(gone, None)
        plist = e['ios']['infoPlist']
        plist.pop('UIBackgroundModes', None)
        plist['NSLocalNetworkUsageDescription'] = f'{name} finds the tills and waiter tablets on this Wi-Fi so orders keep arriving when the internet is down.'
        plist['NSBonjourServices'] = ['_till._tcp']
        e['android'].update(package=ident)
        e['android'].pop('googleServicesFile', None)
        e['android']['adaptiveIcon']['backgroundColor'] = rgb(b['BRAND_INK'])
        e['android']['permissions'] = [p for p in e['android']['permissions'] if p != 'POST_NOTIFICATIONS']
        e['plugins'] = [p for p in e['plugins'] if not (p if isinstance(p, str) else p[0]).startswith(FIREBASE)]

    def lang(shown):
        return lambda d: d['app'].update(name=shown)

    def no_push(d):
        for deps in (d.get('dependencies', {}), d.get('packages', {}).get('', {}).get('dependencies', {})):
            for gone in [k for k in deps if k.startswith(FIREBASE)]:
                del deps[gone]

    def window(d):
        d.update(productName=name, mainBinaryName='kitchen-screen', identifier=ident)
        d['bundle'].update(shortDescription=name, longDescription='Order tickets for the kitchen screen, online or offline.')

    edit(app / 'app.json', expo)
    edit(app / 'src/i18n/locales/en.json', lang(name))
    edit(app / 'src/i18n/locales/ar.json', lang(name_ar))
    edit(app / 'package.json', no_push)
    edit(app / 'package-lock.json', no_push)
    edit(app / 'src-tauri/tauri.conf.json', window)
    # Said to a cook.
    sub(app / 'src/i18n/locales/en.json', (r'They sync to Madar when', 'They sync when'))
    sub(app / 'src/i18n/locales/ar.json', (r' مع مدار', ''))
    sub(app / 'src-tauri/src/lib.rs', (r'"Madar Kitchen \{\}"', f'"{name} {{}}"'), (r'\.title\("Madar Kitchen"\)', f'.title("{name}")'),
        (r'None => "https://api\.madar-pos\.cloud"', 'None => ""'))
    sub(app / 'src/data/native-backend.ts', (r'\?\? "https://api\.madar-pos\.cloud"', '?? ""'))
    # The privacy page is the brand's own (PRIVACY in brand.env); without one there is no link.
    sub(app / 'src/components/app/privacy-link.tsx', (r'"https://legal\.madar-pos\.cloud/[^"]*"', json.dumps(b.get('PRIVACY', ''))))
    # The name the edition's core goes by on the shop's network.
    sub(app / 'src/lib/lan-bonjour.ts', (r'const TYPE = "madar"', 'const TYPE = "till"'))
    # No push: what the web build says instead of it.
    shutil.copy(app / 'src/lib/push.web.ts', app / 'src/lib/push.ts')
    (app / 'plugins/with-firebase-pods.js').unlink()
    (app / 'scripts/dev-kitchen-demo.py').unlink()


def looks(tree, folder, b):
    app = tree / 'apps/kitchen'
    # The frame and the main buttons are the brand's ink.
    sub(app / 'src/theme/tokens.ts', (r'#0D1A1E', rgb(b['BRAND_INK'])))
    for png in [*(app / 'assets').glob('*.png'), *(app / 'src-tauri/icons').glob('*.png')]:
        if 'background' in png.name:
            size = int.from_bytes(png.read_bytes()[16:20], 'big')
            write_blank(png, size, rgb(b['BRAND_INK']))
        elif 'foreground' in png.name or 'monochrome' in png.name:
            centred(folder / 'mark-reversed.svg', png, 0.5)
        else:
            centred(folder / 'icon.svg', png, 1.0)


def core(tree):
    """The core with the edition's words and nothing else, in every kind of build."""
    absent(tree)
    app = tree / 'apps/kitchen'
    only = '  cargoExtras: ["--features", "edition"]\n'
    sub(app / 'modules/madar-kitchen-core/ubrn.config.yaml', (r'\nandroid:\n', '\nandroid:\n' + only), (r'\n\Z', '\nios:\n' + only))
    sub(app / 'src-tauri/Cargo.toml', (r'(rust-core/crates/madar-kitchen-ffi") \}', r'\1, features = ["edition"] }'))


def main():
    folder, stage = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    b = brand(folder)
    stage.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=stage.parent) as tmp:
        tree = Path(tmp) / 'tree'
        tree.mkdir()
        copy(tree, 'apps/kitchen', 'rust-core', 'docs/design/format_fixtures.json', 'tool/old_client_api_check')
        names(tree, b)
        looks(tree, folder, b)
        core(tree)
        shared(tree, DESKTOP_LOCK)
        rename(tree)
        settle(tree, stage)


if __name__ == '__main__':
    main()
