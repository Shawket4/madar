#!/usr/bin/env python3
"""python3 tool/edition/test_stage_kitchen.py: the kitchen app's build tree, laid out and read. No build; no icon
program needed (a stand-in draws them)."""
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
STAND_IN = '''#!/usr/bin/env python3
import struct, sys, zlib
w, h, sys_in = int(sys.argv[2]), int(sys.argv[4]), sys.stdin.read()
chunk = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d))
open(sys.argv[6], 'wb').write(b'\\x89PNG\\r\\n\\x1a\\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 0, 0, 0, 0))
    + chunk(b'IDAT', zlib.compress((b'\\0' + bytes(w)) * h)) + chunk(b'IEND', b''))
'''


class Stage(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp())
        draw = cls.tmp / 'draw'
        draw.write_text(STAND_IN)
        draw.chmod(draw.stat().st_mode | stat.S_IXUSR)
        cls.stage = cls.tmp / 'out/stage'
        subprocess.run([sys.executable, HERE / 'stage_kitchen.py', HERE / 'brand', cls.stage], check=True,
                       env={**os.environ, 'RSVG_CONVERT': str(draw)})
        cls.app = cls.stage / 'apps/kitchen'

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp)

    def test_our_own_sources_name_nothing_the_edition_does_not_have(self):
        sys.path.insert(0, str(HERE))
        from check_kitchen import ours, problems
        self.assertEqual(list(problems(ours(self.stage))), [])
        self.assertEqual([p for p in self.app.rglob('*') if 'madar' in p.name.lower()], [])

    def test_it_is_the_brands(self):
        expo = json.loads((self.app / 'app.json').read_text())['expo']
        self.assertEqual((expo['name'], expo['android']['package'], expo['ios']['bundleIdentifier']),
                         ('Kitchen', 'app.example.kitchen', 'app.example.kitchen'))
        self.assertEqual(expo['ios']['infoPlist']['NSBonjourServices'], ['_till._tcp'])
        self.assertIn('const TYPE = "till"', (self.app / 'src/lib/lan-bonjour.ts').read_text())
        window = json.loads((self.app / 'src-tauri/tauri.conf.json').read_text())
        self.assertEqual((window['productName'], window['identifier']), ('Kitchen', 'app.example.kitchen'))
        self.assertIn('#14181E', (self.app / 'src/theme/tokens.ts').read_text())

    def test_what_it_holds_is_in_nobodys_backup(self):
        # A screen that stays in the shop keeps its people's PIN checks.
        for app in (HERE.parents[1] / 'apps/kitchen', self.app):
            self.assertIs(json.loads((app / 'app.json').read_text())['expo']['android']['allowBackup'], False)

    def test_no_push(self):
        for f in ('app.json', 'package.json', 'src/lib/push.ts', 'src/app.tsx'):
            self.assertNotIn('firebase/', (self.app / f).read_text(), f)
        root = json.loads((self.app / 'package-lock.json').read_text())['packages']['']
        self.assertEqual(root['dependencies'], json.loads((self.app / 'package.json').read_text())['dependencies'])

    def test_every_build_has_the_editions_core(self):
        self.assertEqual((self.app / 'modules/tapp-kitchen-core/ubrn.config.yaml').read_text().count('"--features", "edition"'), 2)
        self.assertIn('features = ["edition"]', (self.app / 'src-tauri/Cargo.toml').read_text())
        for lock in (self.stage / 'rust-core/Cargo.lock', self.app / 'src-tauri/Cargo.lock'):
            self.assertNotIn('tapp-shared', lock.read_text())

    def test_it_reads_a_station_as_its_server_sends_it(self):
        self.assertIn('rename = "org_id", default)', (self.stage / 'rust-core/crates/tapp-api/src/models/kitchen_station.rs').read_text())

    def test_no_address_but_the_one_given(self):
        for f in ('src/data/native-backend.ts', 'src-tauri/src/lib.rs', 'src/components/app/privacy-link.tsx'):
            self.assertNotIn('https://', (self.app / f).read_text(), f)


if __name__ == '__main__':
    unittest.main()
