#!/usr/bin/env python3
"""python3 tool/edition/test_labels.py: a label that goes into a key or a signature keeps its bytes in the build tree.

The edition's server is renamed by a list of its own. A label only one of the two renames makes that server refuse every
device, with nothing failing before a shop tries it. So each label in the shared crates and the core is either in
stage.py's SAME_BYTES, or here with why it may change. The server's own check reads stage.py and tries both together.
"""
import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
from stage import SAME_BYTES, word  # noqa: E402

LABEL = re.compile(r'b?"(madar[-/._][a-z][a-z0-9_./-]*?(?:[-/]v?[0-9]+))(?:\\n[^"]*)?"')
# An id's namespace is a number, which no build renames; check.py meets its bytes in the built library.
NUMBER = re.compile(r'from_u128\(0x(6d61_6461_72[0-9a-f_]+)\)')
# Only devices built by stage.py ever compare these, so any name does.
ONLY_DEVICES = {
    'madar-device-key-seal-v1': "a device's own disk",
    'madar-link/1': 'two devices of one shop',
}


def sources():
    meta = json.loads(subprocess.run(['cargo', 'metadata', '--format-version', '1', '--manifest-path', ROOT / 'rust-core/Cargo.toml'],
                                     capture_output=True, check=True).stdout)
    shared = Path(next(p for p in meta['packages'] if p['name'] == 'madar-link')['manifest_path']).parents[1]
    for folder in (*shared.glob('*/src'), ROOT / 'rust-core/crates/madar-core/src'):
        for f in folder.rglob('*.rs'):
            if not f.stem.endswith('tests'):
                yield f.read_text()


def labels():
    for text in sources():
        yield from LABEL.findall(text)


class Labels(unittest.TestCase):
    def test_each_keeps_its_bytes_or_says_why_not(self):
        found = set(labels())
        self.assertLessEqual({'madar-authz-snapshot-v1', 'madar/offline-pin/v2', 'madar-device-key-enroll-v1',
                              'madar-device-list-v1', *ONLY_DEVICES}, found, 'the labels moved: tell LABEL where')
        for label in sorted(found - set(ONLY_DEVICES)):
            self.assertIn(label, SAME_BYTES)
            self.assertEqual(word(label), label)

    def test_a_number_that_spells_a_name_is_known_to_the_check(self):
        found = {bytes.fromhex(n.replace('_', '')).decode() for text in sources() for n in NUMBER.findall(text)}
        self.assertIn('madar_flow__unit', found, 'the numbers moved: tell NUMBER where')
        self.assertLessEqual(found, set(SAME_BYTES))


if __name__ == '__main__':
    unittest.main()
