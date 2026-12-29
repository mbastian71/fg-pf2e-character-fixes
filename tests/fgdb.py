#!/usr/bin/env python3
"""Turn Fantasy Grounds XML (exports, modules) into a Lua file for tests/fg_stub.lua.
Usage: fgdb.py OUT.lua EXPORT.xml [MODULE.mod | FOLDER ...]    Keep the output out of git: it holds module content."""
import io
import sys
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

WANTED = {'feat', 'item', 'spell', 'spelldesc', 'class', 'race', 'ancestries', 'lookupdata', 'reference'}


def q(s):
    return '"' + ''.join(c if ' ' <= c <= '~' and c not in '"\\' else ''.join(f'\\{b:03d}' for b in c.encode()) for c in s) + '"'


def lua(e):
    t = e.get('type')
    if t is None or (t not in ('string', 'number', 'dice', 'formattedtext', 'windowreference', 'token', 'image') and len(e)):
        seen, out = {}, []
        for i, c in enumerate(e):
            name = c.tag if c.tag not in seen else f'{c.tag}-{i}'
            seen[name] = 1
            out.append(f'[{q(name)}]={lua(c)}')
        return '{' + ','.join(out) + '}'
    if t == 'number':
        try:
            return '{t="number",v=' + repr(float(e.text or 0)).removesuffix('.0') + '}'
        except ValueError:
            return '{t="number",v=0}'
    if t == 'dice':
        return '{t="dice",v={' + ','.join(q(x) for x in (e.text or '').split(',') if x) + '}}'
    s = ''.join(ET.tostring(c, encoding='unicode') for c in e) if t == 'formattedtext' else ''
    return '{t=' + q(t) + ',v=' + q((e.text or '') + s) + '}'


def main():
    out, export, *mods = sys.argv[1:]
    with open(out, 'w', encoding='ascii') as f:
        f.write('local C, M = {}, {}\n')
        chars = list(ET.parse(export).getroot().iter('character'))
        for i, c in enumerate(chars, 1):
            f.write(f'C["id-{i:05d}"]={lua(c)}\n')
        files = [p for m in map(Path, mods) for p in (m.rglob('*.mod') if m.is_dir() else [m])]
        roots = []
        for p in files:
            with zipfile.ZipFile(p) as z:
                roots += [(p.stem, z.read(n)) for n in ('db.xml', 'client.xml') if n in z.namelist()]
        for m in map(Path, mods):
            if m.is_dir():
                roots += [(p.parent.name, p.read_bytes()) for n in ('db.xml', 'client.xml') for p in m.rglob(n)]
        for name, data in roots:
            root = ET.parse(io.BytesIO(data)).getroot()
            f.write(f'M[{q(name)}]=M[{q(name)}] or {{}}\n')
            for top in root:
                if top.tag not in WANTED:
                    continue
                # Categories: <category name="..."> around the records
                lists = [('reference.' + x.tag, x) for x in top] if top.tag == 'reference' else [(top.tag, top)]
                for path, node in lists:
                    recs = [r for c in node for r in (c if c.tag == 'category' else [c])]
                    if not any(r.find('name') is not None for r in recs):
                        continue
                    for i in range(0, len(recs), 200):
                        f.write(f'do local t=M[{q(name)}]; t[{q(path)}]=t[{q(path)}] or {{}}; t=t[{q(path)}]\n')
                        for j, r in enumerate(recs[i:i + 200], i):
                            f.write(f't["id-{j:05d}"]={lua(r)}\n')
                        f.write('end\n')
        f.write('return C, M\n')
    print(f'{len(chars)} characters, {len(roots)} module files', file=sys.stderr)


main()
