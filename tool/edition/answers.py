#!/usr/bin/env python3
"""What the edition's server always sends, of the types its till reads: answers.json.

    answers.py SERVER_CHECKOUT     writes it again, after the API or the till's client changed

test_answers.py reads it: a field the till needs and the server never sends makes the whole answer unreadable.
"""
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
CRATES = HERE.parents[1] / 'rust-core/crates'
ANSWERS = HERE / 'answers.json'


def models():
    """Every type of the till's client: the fields it cannot do without, and the types inside it."""
    out = {}
    for path in (CRATES / 'madar-api/src/models').glob('*.rs'):
        text = path.read_text()
        inside = set(re.findall(r'models::(\w+)', text))
        for name, body in re.findall(r'pub (?:struct|enum) (\w+) \{(.*?)\n\}', text, re.S):
            needs = [re.search(r'rename = "([^"]+)"', a)[1] for a in re.findall(r'#\[serde\(([^\n]*)\)\]\s*pub ', body)
                     if 'default' not in a and 'skip_serializing_if' not in a]
            out[name] = (needs, inside)
    return out


def read_by_the_till():
    """The types madar-core names, those its calls answer with, and all that is inside them. Not what it only sends."""
    known, todo = models(), set()
    for path in (CRATES / 'madar-core/src').rglob('*.rs'):
        if 'test' in path.name:
            continue
        text = re.sub(r'(?m)//.*$', '', path.read_text())
        for names in re.findall(r'models::(\{[^}]*\}|[A-Z]\w+)', text):
            todo |= set(re.findall(r'[A-Z]\w+', names))
        alias = {short: api for api, short in re.findall(r'(\w+_api) as (\w+)', text)}
        for api, call in set(re.findall(r'\b(\w+)::(\w+)\(', text)):
            api = CRATES / f'madar-api/src/apis/{alias.get(api, api)}.rs'
            if api.name.endswith('_api.rs') and api.exists():
                for answer in re.findall(rf'pub async fn {call}\b[^{{]*?-> Result<(.*?), Error<', api.read_text(), re.S):
                    todo |= set(re.findall(r'models::(\w+)', answer))
    seen = {}
    while todo:
        name = todo.pop()
        if name in known and name not in seen and not name.endswith(('Request', 'Input')):
            seen[name] = known[name][0]
            todo |= known[name][1]
    return seen


def sent(server):
    """By type, the fields always in it. A till's rows also lose what `trim` in the server's src/edition/mod.rs takes off."""
    types = json.loads((server / 'edition-openapi.json').read_text())['components']['schemas']
    rules = (server / 'src/edition/mod.rs').read_text()
    parts, keys = (re.findall(r'"([^"]+)"', re.search(rf'{n}: &\[&str\] = &\[(.*?)\];', rules, re.S)[1]) for n in ('HIDDEN_FIELDS', 'HIDDEN_KEYS'))

    def always(t):
        if '$ref' in t:
            t = types[t['$ref'].split('/')[-1]]
        return set(t.get('required', ())).union(*map(always, t.get('allOf', ())))

    return {name: sorted(k for k in always(t) if k not in keys and not any(p in k for p in parts)) for name, t in types.items()}


def main():
    server = sent(Path(sys.argv[1]))
    # null: a type the edition's server does not have.
    lines = (f'  {json.dumps(name)}: {json.dumps(server.get(name))}' for name in sorted(read_by_the_till()))
    ANSWERS.write_text('{\n' + ',\n'.join(lines) + '\n}\n')


if __name__ == '__main__':
    main()
