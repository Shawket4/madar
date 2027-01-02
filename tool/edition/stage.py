#!/usr/bin/env python3
"""Lay out the edition's build tree: this repo, under another name.

    stage.py BRAND_DIR STAGE_DIR

No screen and no module is kept twice: the tree is this checkout, copied fresh
at every build, with the names of the things around the code changed (app id,
library, channels, class prefixes), the brand's pictures put in, and the push
and crash-report files swapped for the empty ones in overlay/. What the app
does NOT contain is decided in the source itself: `kEdition` in Dart, the
`edition` cargo feature in Rust.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
RSVG = os.environ.get('RSVG_CONVERT', 'rsvg-convert')
# What the build writes; it survives a new staging, so a second build is quick.
KEEP = ['build/', '.dart_tool/', 'target/', 'node_modules/', 'Pods/', 'ephemeral/', '.gradle/', 'Podfile.lock', 'pubspec.lock',
        'Generated.xcconfig', 'flutter_export_environment.sh', 'local.properties', 'GeneratedPluginRegistrant.*',
        '.flutter-plugins*', '.symlinks/', 'Package.resolved']
# Shared modules keep their own names for what the edition does not have, on code it does not call
# and on columns that are always empty for it. The build tree gives those names neutral ones, in
# every file at once (Rust, Dart, SQL, tests), so nothing but the spelling changes: the core's
# ordinary tests pass on such a tree (cargo nextest run -p tapp-core in it). None of them crosses the wire: the edition's API holds none.
NAMES = {
    'madar': 'tapp', 'basira': 'extbq', 'sufrix': 'oldtill', 'shawket': 'owner', 'dawam': 'extaa', 'loyalty': 'extab', 'reward': 'extac', 'winback': 'extad',
    'recipe': 'extaf', 'ingredient': 'extag', 'inventory': 'extah', 'warehouse': 'extai', 'supplier': 'extaj',
    'purchase_order': 'extak', 'purchasing': 'extal', 'stocktake': 'extam', 'goods_receipt': 'extan', 'branch_stock': 'extao',
    'production_order': 'extap', 'accounting': 'extaq', 'journal_entry': 'extar', 'chart_of_accounts': 'extas', 'payable': 'extat',
    'payroll': 'extau', 'attendance': 'extav', 'payslip': 'extaw', 'geofence': 'extax', 'staff_drink': 'extay', 'staff_pool': 'extaz',
    'work_shift': 'extba', 'leave_request': 'extbb', 'delivery': 'extbc', 'aggregator': 'extbd', 'talabat': 'extbe', 'foodics': 'extbf',
    'super_admin': 'extbg', 'prospect': 'extbh', 'combo': 'extbi', 'deal_rule': 'extbj', 'org_addon': 'extbk', 'stamp_track': 'extbl',
    'gift_card': 'extbm', 'menu_engineering': 'extbn', 'order_now': 'extbo', 'superadmin': 'extbp', 'tayar': 'extbr',
}
# Both sides compute these from the same bytes, so the bytes stay.
SAME_BYTES = ['madar_' + 'kitchen_ns', 'madar_flow__unit', 'madar_flow_track', 'madar-authz-snapshot-v1', 'madar/offline-pin/v2',
              # A device's key, and its branch's list of devices: one side signs, the other checks.
              'madar-device-key-enroll-v1', 'madar-device-list-v1',
              # Numbers in the hub's rules, for ids both sides make; their bytes spell these.
              'madar_hub_quest1', 'madar_hub_act_ke', 'madar_hub_after_',
              # A sale's line ids, which the till and the server both make.
              'madar_sync__line']
# Said first: the service name the edition's core browses for, and words a person could read.
FIRST = [('_madar._tcp', '_till._tcp'), ('madar-n-', 'till-n-'), ('Only Madar', 'Only support'),
         ('LucideIcons.warehouse', 'LucideIcons.store')]


def spellings():
    out = {}
    for old, new in NAMES.items():
        parts = old.split('_')
        camel = parts[0] + ''.join(p.title() for p in parts[1:])
        for a, b in ((old, new), (old.replace('_', '-'), new), (old.replace('_', ' '), new), (old.upper(), new.upper()),
                     (camel, new), (camel[0].upper() + camel[1:], new.title())):
            out.setdefault(a, b)
    return out


SPELT = spellings()
ANY = re.compile('|'.join(map(re.escape, [*SAME_BYTES, *sorted(SPELT, key=len, reverse=True)])))


def word(text):
    for a, b in FIRST:
        text = text.replace(a, b)
    return ANY.sub(lambda m: SPELT.get(m[0], m[0]), text)


def brand(folder):
    out = {}
    for line in (folder / 'brand.env').read_text().splitlines():
        if line.strip() and not line.startswith('#'):
            key, value = line.split('=', 1)
            out[key] = value.strip()
    return out


def sub(path, *pairs):
    text = path.read_text()
    for old, new in pairs:
        text, n = re.subn(old, new, text, flags=re.S)
        if not n:
            sys.exit(f'{path}: nothing matches {old!r}; the source moved, stage.py has to follow')
    path.write_text(text)


def desktop(tree, b):
    """The Windows and Linux programs: the client's name, id and file details, and nothing of the updater."""
    app, name, ident = tree / 'apps/madar', b['APP_NAME'], b['APP_ID']
    exe = re.sub(r'\W', '', name)
    sub(app / 'windows/CMakeLists.txt', (r'BINARY_NAME "madar"', f'BINARY_NAME "{exe}"'),
        (r'# Beside the exe: opens the diagnostic screen.*?COMPONENT Runtime\)\n\n', ''))
    (app / 'windows/Send diagnostics.cmd').unlink()
    sub(app / 'windows/runner/Runner.rc', (r'"com\.madar"', f'"{name}"'), (r'com\.madar\. All', f'{name}. All'),
        (r'"madar\.exe"', f'"{exe}.exe"'), (r'"madar"', f'"{name}"'))
    sub(app / 'windows/runner/main.cpp', (r'L"madar"', f'L"{name}"'), (r'MadarCashier\.SingleInstance', f'{ident}.SingleInstance'),
        (r'// Started by the update helper.*?core only, no window, no instance lock\.', '// No start of this app is without a window.'),
        (r'  for \(const auto& arg : args\) \{\n    if \(arg == "--madar.*?\n  \}\n', ''))
    sub(app / 'linux/CMakeLists.txt', (r'BINARY_NAME "madar"', f'BINARY_NAME "{exe.lower()}"'),
        (r'com\.madar\.cashier', ident), (r'"Madar Cashier"', f'"{name}"'))
    sub(tree / 'tool/linux/build-appimage.sh', (r'bin=madar id=com\.madar\.cashier file=Madar-POS', f'bin={exe.lower()} id={ident} file={exe}'),
        (r'name="Madar Cashier" name_ar="[^"]*"', f'name="{name}" name_ar="{b["APP_NAME_AR"]}"'),
        (r'actions="diagnostics"', 'actions=""'))


def native(tree, b):
    """Who the app is to the system, and what it no longer asks for."""
    app = tree / 'apps/madar'
    name, ident = b['APP_NAME'], b['APP_ID']
    lan = f'{name} finds the other tills and waiter tablets on this Wi-Fi so orders keep moving when the internet is down.'
    camera_or_push = [(r'\s*<key>NSCameraUsageDescription</key>\s*<string>[^<]*</string>', '')]
    lan_text = [(r'(<key>NSLocalNetworkUsageDescription</key>\s*<string>)[^<]*', rf'\g<1>{lan}')]
    sub(app / 'ios/Runner/Info.plist', *camera_or_push, *lan_text,
        (r'\s*<key>UIApplicationShortcutItems</key>\s*<array>.*?</array>(?=\s*<key>UIApplicationSupports)', ''),
        (r'\s*<key>UIBackgroundModes</key>\s*<array>.*?</array>', ''),
        (r'Madar Cashier', name), (r'<string>madar</string>', f'<string>{name}</string>'),
        (r'Madar connects', f'{name} connects'))
    sub(app / 'macos/Runner/Info.plist', *camera_or_push, *lan_text)
    sub(app / 'ios/Runner/Runner.entitlements', (r'\s*<key>aps-environment</key>\s*<string>[^<]*</string>', ''))
    (app / 'ios/Runner/ar.lproj/InfoPlist.strings').write_text(f'"CFBundleDisplayName" = "{b["APP_NAME_AR"]}";\n')
    sub(app / 'ios/Runner/PrivacyInfo.xcprivacy', (r'<!--.*?-->', ''),
        (r'<dict>\s*<key>NSPrivacyCollectedDataType</key>\s*<string>NSPrivacyCollectedDataType(?:CrashData|PerformanceData)</string>.*?</array>\s*</dict>', ''))
    sub(app / 'macos/Runner/Configs/AppInfo.xcconfig', (r'com\.madar\.cashier', ident), (r'PRODUCT_NAME = madar', f'PRODUCT_NAME = {name}'),
        (r'com\.madar\. All', f'{name}. All'))
    for ios_or_mac in ('ios', 'macos'):
        sub(app / ios_or_mac / 'Runner.xcodeproj/project.pbxproj', (r'com\.madar\.cashier', ident),
            (r'DEVELOPMENT_TEAM = \w+;', 'DEVELOPMENT_TEAM = "";'))
    sub(app / 'macos/Runner.xcodeproj/project.pbxproj', (r'madar\.app', f'{name}.app'), (r'/madar"', f'/{name}"'))
    sub(app / 'macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme', (r'madar\.app', f'{name}.app'))
    sub(app / 'ios/Runner.xcodeproj/project.pbxproj', (r'DisplayName = Madar', f'DisplayName = "{name}"'))
    sub(app / 'macos/Runner/Release.entitlements', (r'\s*<key>keychain-access-groups</key>\s*<array>.*?</array>', ''), (r'\s*<key>com.apple.security.device.camera</key>\s*<true/>', ''))
    sub(app / 'android/app/build.gradle.kts', (r'com\.madar\.cashier', ident),
        (r'if \(file\("google-services.json"\)\.exists\(\)\) \{.*?\n\}', ''))
    for lang, word in (('values', name), ('values-ar', b['APP_NAME_AR'])):
        sub(app / f'android/app/src/main/res/{lang}/strings.xml', (r'(name="app_name">)[^<]*', rf'\g<1>{word}'),
            (r'\s*<string name="diagnostics_shortcut">[^<]*</string>', ''))
    # The launcher's Diagnostics shortcut goes with its word.
    sub(app / 'android/app/src/main/kotlin/com/madar/madar/MainActivity.kt',
        (r'\n        addDiagnosticsShortcut\(\)', ''),
        (r'\n    private fun addDiagnosticsShortcut\(\) \{.*?\n    \}\n', ''))


# What the edition's server never sends, by the type it is missing from (test_answers.py holds the list to the server).
ABSENT = {
    'Branch': ['org_id', 'kind'], 'Category': ['org_id'], 'Device': ['org_id'], 'Discount': ['org_id'], 'FloorSection': ['org_id'],
    'FloorTable': ['org_id'], 'KitchenStation': ['org_id'], 'OfflineAuthBundle': ['org_id'], 'Order': ['delivery_fee'], 'OrderFull': ['delivery_fee'],
    'OrderItemFull': ['cost_missing'], 'OrgPaymentMethod': ['org_id', 'visible_in_integrations'], 'RefundLine': ['restock'], 'ServeShare': ['delivery_fee'],
}


def absent(tree):
    """It is read as empty; anything else missing is still an error."""
    for model, names in ABSENT.items():
        path = tree / 'rust-core/crates/madar-api/src/models' / (re.sub(r'\B([A-Z])', r'_\1', model).lower() + '.rs')
        sub(path, *((rf'#\[serde\(rename = "{n}"\)\]', f'#[serde(rename = "{n}", default)]') for n in names))


def trim(tree):
    """The parts of the workspace the app is not made of."""
    pubspec = tree / 'pubspec.yaml'
    lines = pubspec.read_text().splitlines()
    pubspec.write_text('\n'.join(l for l in lines if not re.match(r'  - (apps|packages)/', l) or (tree / l[4:]).is_dir()) + '\n')
    sub(tree / 'apps/madar/pubspec.yaml', (r'\n  firebase_core:[^\n]*', ''), (r'\n  firebase_messaging:[^\n]*', ''),
        (r'\n  sentry_flutter:[^\n]*', ''), (r'\n  assets:\n    - assets/brand/', ''))
    sub(tree / 'packages/features/checkout/pubspec.yaml', (r'\n  mobile_scanner:[^\n]*', ''),
        (r'\n  assets:\n    - assets/receipt-chit.png', ''))
    absent(tree)
    for stub in (HERE / 'overlay').rglob('*.dart'):
        real = tree / stub.relative_to(HERE / 'overlay')
        if not real.exists():
            sys.exit(f'{stub}: the file it stands in for is gone')
        real.write_text(stub.read_text())
    (tree / 'rust-core/crates/madar-frb/cargokit.yaml').write_text(
        'cargo:\n' + ''.join(f'  {mode}:\n    toolchain: stable\n    extra_flags: [--features, edition]\n' for mode in ('debug', 'profile', 'release')))


def added(tree):
    """Bridge functions only the edition has. build.sh generates its bindings in the build tree;
    the committed ones never hear of them."""
    for new in (HERE / 'added').rglob('*.rs'):
        (tree / new.relative_to(HERE / 'added')).write_text(new.read_text())
        bridge = tree / 'rust-core/crates/madar-frb'
        for path, line in ((bridge / 'src/api/mod.rs', f'pub mod {new.stem};\n'),
                           (tree / 'packages/rust_bridge/lib/rust_bridge.dart', f"export 'src/generated/api/{new.stem}.dart';\n"),
                           (bridge / 'edition.txt', ''.join(f'{f}\n' for f in re.findall(r'(?m)^    pub (?:async )?fn (\w+)', new.read_text())))):
            path.write_text(path.read_text() + line)


def centred(svg, png, share, more=''):
    """The brand's drawing over the picture that is there, at its size, `share` of it wide."""
    box = re.search(r'viewBox="([\d.\s-]+)"', svg.read_text()).group(1).split()
    x, y, w, h = map(float, box)
    side = max(w, h) / share
    body = re.sub(r'<svg\b[^>]*>', f'<svg xmlns="http://www.w3.org/2000/svg" {more}viewBox="{x - (side - w) / 2} {y - (side - h) / 2} {side} {side}">',
                  svg.read_text(), count=1)
    width = png_width(png)
    subprocess.run([RSVG, '-w', str(width), '-h', str(width), '-o', png], input=body.encode(), check=True)


def pictures(tree, folder):
    """Every picture of the brand, at the size the old one had."""
    app = tree / 'apps/madar'
    kit = tree / 'packages/design_system/assets/brand'

    for png in kit.glob('*.png'):
        keep = {'symbol_primary.png': 'mark.svg', 'lockup_latin.png': 'mark.svg', 'lockup_arabic.png': 'mark.svg'}
        if png.name.replace('_reversed', '').replace('symbol.png', 'symbol_primary.png') in keep:
            write_blank(png, 512)
            centred(folder / ('mark-reversed.svg' if 'reversed' in png.name else 'mark.svg'), png, 1.0)
        else:
            png.unlink()
    dark = lambda p: 'night' in str(p) or 'dark' in p.name.lower()
    for png in [*(app / 'ios/Runner/Assets.xcassets').rglob('*.png'), *(app / 'macos/Runner/Assets.xcassets').rglob('*.png'),
                *(app / 'android/app/src/main/res').rglob('*.png')]:
        n = png.name
        if 'background' in n:
            continue
        if n.startswith('AppIcon') or n.startswith('app_icon') or n in ('ic_launcher.png', 'ic_launcher_round.png'):
            centred(folder / 'icon.svg', png, 1.0)
        elif n.startswith('ic_launcher_'):
            centred(folder / 'mark.svg', png, 0.5)
        else:
            centred(folder / ('mark-reversed.svg' if dark(png) or n.startswith('ic_stat') else 'mark.svg'), png, 0.6)
    # Windows keeps every size in one file: a table, then the pictures, each with an alpha channel
    # (the drawing program leaves it out of a picture that is wholly opaque).
    sizes, one = (16, 24, 32, 48, 64, 256), app / 'windows/runner/resources/one.png'
    table, body = b'\0\0\1\0' + len(sizes).to_bytes(2, 'little'), b''
    for n in sizes:
        write_blank(one, n)
        centred(folder / 'icon.svg', one, 1.0, 'opacity="0.996" ')
        data = one.read_bytes()
        table += bytes([n % 256, n % 256, 0, 0, 1, 0, 32, 0]) + len(data).to_bytes(4, 'little') + (6 + 16 * len(sizes) + len(body)).to_bytes(4, 'little')
        body += data
    one.unlink()
    (app / 'windows/runner/resources/app_icon.ico').write_bytes(table + body)
    # The launcher's drawn marks give way to the pictures.
    for xml in (app / 'android/app/src/main/res/mipmap-anydpi-v26').glob('*.xml'):
        xml.unlink()
    for name in ('ic_launcher_foreground', 'ic_launcher_monochrome', 'ic_launcher_background'):
        (app / f'android/app/src/main/res/drawable/{name}.xml').unlink(missing_ok=True)
    for png in (app / 'assets/brand').glob('*.png'):
        png.unlink()


def png_width(png):
    return int.from_bytes(png.read_bytes()[16:20], 'big')


def write_blank(png, size, colour='none'):
    subprocess.run([RSVG, '-w', str(size), '-h', str(size), '-o', png],
                   input=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><rect width="1" height="1" fill="{colour}"/></svg>'.encode(), check=True)


def shared(tree, *locks):
    """The rule crates, beside the code that uses them, so that their names change with it.
    `locks`: the other lock files in the tree that name them."""
    meta = json.loads(subprocess.run(['cargo', 'metadata', '--format-version', '1', '--manifest-path', ROOT / 'rust-core/Cargo.toml'],
                                     capture_output=True, check=True).stdout)
    till = next(p for p in meta['packages'] if p['name'] == 'madar-till')
    crates = Path(till['manifest_path']).parents[1]
    shutil.copytree(crates.parent, tree / 'rust-core/shared', ignore=shutil.ignore_patterns('.git', 'node', 'target'))
    for toml in (tree / 'rust-core/crates').glob('*/Cargo.toml'):
        toml.write_text(re.sub(r'(?m)^([\w-]+) = \{ git = "[^"]*/madar-shared", (?:tag|rev) = "[^"]*"', r'\1 = { path = "../../shared/crates/\1"', toml.read_text()))
    for lock in ('rust-core/Cargo.lock', *locks):
        sub(tree / lock, (r'\nsource = "git\+[^"\n]*/madar-shared[^"\n]*"', ''))
    sub(tree / 'rust-core/Cargo.toml', (r'\[workspace\]\n', '[workspace]\nexclude = ["shared"]\n'))
    # What each right is called on the dashboard's screens; a till never shows it.
    sub(tree / 'rust-core/shared/crates/madar-authz/src/generated.rs', (r'\b(en|ar): "(?:\\.|[^"\\\n])*"', r'\1: ""'),
        (r'\b(hint_en|hint_ar): Some\("(?:\\.|[^"\\\n])*"\)', r'\1: None'))


def rename(tree):
    for path in [p for p in tree.rglob('*') if p.is_file()]:
        try:
            old = path.read_bytes().decode()
        except UnicodeDecodeError:
            continue
        text = word(old)
        if text != old:
            path.write_bytes(text.encode())
    for path in sorted(tree.rglob('*'), key=lambda p: -len(p.parts)):
        if word(path.name) != path.name:
            path.rename(path.with_name(word(path.name)))


def copy(tree, *what):
    """This checkout's files, without its tests and papers."""
    files = subprocess.run(['git', 'ls-files', '-coz', '--exclude-standard', *what], cwd=ROOT, capture_output=True, check=True).stdout
    wanted = (os.fsdecode(f) for f in files.split(b'\0') if f and b'/features/dawam_' not in f and not re.match(
        rb'(apps|packages)/.*?/(test|qa_test|release_notes)/|.*\.md$', f) and (ROOT / os.fsdecode(f)).exists())
    for f in wanted:
        (tree / f).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / f, tree / f)


def settle(tree, stage):
    """The finished tree to where it is built; what the last build wrote there stays."""
    if os.name == 'nt':
        # No rsync there: a build starts from nothing.
        shutil.rmtree(stage)
        shutil.copytree(tree, stage)
    else:
        subprocess.run(['rsync', '-rlpc', '--delete', *(f'--exclude={k}' for k in KEEP), f'{tree}/', f'{stage}/'], check=True)


def main():
    folder, stage = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    b = brand(folder)
    stage.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=stage.parent) as tmp:
        tree = Path(tmp) / 'tree'
        tree.mkdir()
        copy(tree, 'pubspec.yaml', 'pubspec.lock', 'analysis_options.yaml',
             'apps/madar', 'packages/app_core', 'packages/app_update', 'packages/design_system', 'packages/rust_bridge',
             'packages/features', 'rust-core', 'tool/linux/build-appimage.sh',
             # Read by the core's own tests.
             'docs/design/format_fixtures.json', 'tool/old_client_api_check')
        native(tree, b)
        desktop(tree, b)
        trim(tree)
        added(tree)
        pictures(tree, folder)
        shared(tree)
        rename(tree)
        settle(tree, stage)
        # The versions are this checkout's, every time.
        shutil.copy(tree / 'pubspec.lock', stage / 'pubspec.lock')


if __name__ == '__main__':
    main()
