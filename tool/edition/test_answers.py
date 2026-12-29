#!/usr/bin/env python3
"""python3 tool/edition/test_answers.py: the edition's till can read every answer its server sends. No build."""
import json
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import answers
import stage

AGAIN = 'write answers.json again: python3 tool/edition/answers.py SERVER_CHECKOUT'


class Answers(unittest.TestCase):
    def test_every_field_the_till_needs_is_sent_or_read_as_empty(self):
        sent = json.loads(answers.ANSWERS.read_text())
        with tempfile.TemporaryDirectory() as tmp:
            crates = Path(tmp) / 'rust-core/crates'
            for part in ('madar-api', 'madar-core'):
                shutil.copytree(answers.CRATES / part / 'src', crates / part / 'src')
            stage.absent(Path(tmp))
            with mock.patch.object(answers, 'CRATES', crates):
                needs = answers.read_by_the_till()
        self.assertGreater(len(needs), 100)
        self.assertEqual(sorted(set(needs) ^ set(sent)), [], AGAIN)
        lost = {name: gone for name, fields in needs.items() if sent[name] is not None and (gone := sorted(set(fields) - set(sent[name])))}
        self.assertEqual(lost, {}, f'the till cannot read these: put them in ABSENT in stage.py if the server never sends them, else {AGAIN}')

    def test_only_what_is_never_sent_is_read_as_empty(self):
        sent = json.loads(answers.ANSWERS.read_text())
        self.assertEqual({name: both for name, fields in stage.ABSENT.items() if (both := set(fields) & set(sent[name] or ()))}, {})


if __name__ == '__main__':
    unittest.main()
