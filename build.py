#!/usr/bin/env python3
"""Step 2: build the extension from the known fixes and those of one or more characters.

    ./build.py                  every character under characters/
    ./build.py alice bob        only these
    ./build.py --known          only the list of known errors, without any character
    ./build.py --install <dir>  also copy it to <dir> (the "extensions" folder of the Fantasy Grounds data folder)

Always writes one file, dist/character-fixes.ext. If lua is installed, the fixes are tried on each sheet first: after Apply
nothing may be wrong any more, and Undo must restore the sheet exactly.
"""
import argparse
import json
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
LINE = {'dice': str, 'dicestat': str, 'dicemod': (int, float), 'bonus': (int, float), 'stat': str, 'statmult': (int, float), 'type': str}
SIMPLE = {'name', 'note', 'lines', 'labels', 'save', 'half'}
ENTRY = SIMPLE | {'names', 'records', 'rank', 'minrank', 'maxrank', 'minlevel', 'duration', 'exact', 'fields', 'heal', 'actions'}
CHAR = {'name', 'note', 'kind', 'list', 'source', 'automation', 'effects', 'add', 'speed', 'skills', 'equipped', 'optional', 'bloodline'}
SAVES = ('fortitude', 'reflex', 'will')


def load(path):
    try:
        fixes = json.loads(Path(path).read_text(encoding='utf-8'))
    except json.JSONDecodeError as e:
        sys.exit(f'{path}: not valid JSON ({e})')
    if not isinstance(fixes, list):
        sys.exit(f'{path}: must be a list of fixes')
    for f in fixes:
        problem = check(f)
        if problem:
            sys.exit(f"{path}: {f.get('name', '?') if isinstance(f, dict) else f}: {problem}")
    return fixes


def save(path, fixes):
    Path(path).write_text('[\n' + ',\n'.join('  ' + json.dumps(f, ensure_ascii=False) for f in fixes) + '\n]\n', encoding='utf-8')


def check(f):
    """What is wrong with a fix, or None."""
    if not isinstance(f, dict) or not isinstance(f.get('name'), str) or not f['name'].strip():
        return 'needs a name'
    allowed = CHAR if f.get('kind') == 'char' else ENTRY
    if set(f) - allowed:
        return 'unknown key: ' + ', '.join(sorted(set(f) - allowed))
    if f.get('kind') == 'char':
        if f.get('list') not in ('inventorylist', 'specialabilitylist') or not f.get('source') or len(f.get('automation') or []) != 2:
            return 'needs list (inventorylist or specialabilitylist), source and automation [old, new]'
        return None if f.get('effects') or f.get('add') else 'needs effects or add'
    if not set(f) & {'lines', 'labels', 'save', 'half', 'fields', 'duration', 'heal', 'actions'}:
        return 'changes nothing'
    if f.get('exact') and not f.get('names'):
        return 'exact needs names'
    if any(f.get(k, 'will') not in SAVES for k in ('save', 'half')):
        return 'save and half must be fortitude, reflex or will'
    lines = []
    for r in f.get('lines', []):
        if r.get('list') not in ('damagelist', 'heallist') or 'old' not in r or 'new' not in r:
            return 'a line needs list, old and new (false = remove the line)'
        lines += [(r['list'], r['old'])] + [(r['list'], r[k]) for k in ('new', 'add') if r.get(k)]
    if f.get('heal'):
        lines += [('damagelist', f['heal'].get('old'))] + [('heallist', f['heal'].get(k)) for k in ('new', 'add') if k == 'new' or f['heal'].get(k)]
    for lst, x in lines:
        if not isinstance(x, dict) or set(x) != set(LINE) or any(not isinstance(x[k], t) for k, t in LINE.items()):
            return 'a line needs exactly these values: ' + ', '.join(LINE)
        if lst == 'heallist' and x['dicemod']:
            return 'FG ignores dicemod on heal lines; use a second line (add)'
        if not re.fullmatch(r'(\d+d\d+(\+\d+d\d+)*)?', x['dice']):
            return f"dice must look like 2d6 or 1d10+2d6, not {x['dice']!r}"
    if any(len(x) != 2 or x[0] == x[1] or not x[0] for x in f.get('labels', [])):
        return 'a label change is [old, new]'
    d = f.get('duration')
    if d is not None and (set(d) != {'old', 'new'} or any(len(x) != 2 or not isinstance(x[0], int) or x[1] not in ('', 'minute', 'hour', 'day') for x in d.values())):
        return 'duration needs old and new, each as [number, "minute"] (or "hour", "day", "" for rounds)'
    if any(not {'field', 'type', 'old', 'new'} <= set(x) for x in f.get('fields', [])):
        return 'a field needs field, type, old and new'
    return None


def clean(s):
    return re.sub(r'(?:\s*\([^()]*\))+\s*$', '', s).strip().lower()


def mergeable(a, b):
    return set(a) | set(b) <= SIMPLE and all(a.get(k, b.get(k)) == b.get(k, a.get(k)) for k in ('save', 'half')) \
        and not any(x['list'] == y['list'] and x['old'] == y['old'] and x != y for x in a.get('lines', []) for y in b.get('lines', []))


def merge(a, b):
    """Two simple fixes for the same spell (for example from two characters) as one."""
    if not mergeable(a, b):
        sys.exit(f"{a['name']}: two fixes that contradict each other. Combine them by hand in one fixes.json, or delete one.")
    out = {**b, **a}
    for k in ('lines', 'labels'):
        both = a.get(k, []) + [x for x in b.get(k, []) if x not in a.get(k, [])]
        if both:
            out[k] = both
    return out


def combine(lists):
    out = {}
    for f in (f for fixes in lists for f in fixes):
        key = (f.get('kind', ''), f['name'].lower() if f.get('kind') or f.get('exact') else clean(f['name']))
        out[key] = f if key not in out or out[key] == f else merge(out[key], f)
    return list(out.values())


def lua_string(s):
    return '"' + ''.join(c if 32 <= b < 127 and c not in '"\\' else f'\\{b:03d}' for b in str(s).encode('utf-8') for c in [chr(b)]) + '"'


def lua(v):
    if isinstance(v, bool) or v is None:
        return 'true' if v else 'false'
    if isinstance(v, str):
        return lua_string(v)
    if isinstance(v, dict):
        if set(v) >= {'field', 'old', 'new'}:  # { field, type, old, new, unit = .., result = .. }
            first = [lua(v[k]) for k in ('field', 'type', 'old', 'new')]
            return '{ ' + ', '.join(first + [f'{k} = {lua(x)}' for k, x in v.items() if k not in ('field', 'type', 'old', 'new')]) + ' }'
        return '{ ' + ', '.join(f'{k} = {lua(x)}' for k, x in v.items()) + ' }'
    if isinstance(v, list):
        return '{ ' + ', '.join(lua(x) for x in v) + ' }'
    return str(v)


def data_lua(fixes):
    return '-- Written by build.py; do not edit by hand.\n\nFIXES = {\n' + ''.join(f'\t{lua(f)},\n' for f in fixes) + '};\n'


def main():
    ap = argparse.ArgumentParser(description='Build character-fixes.ext.')
    ap.add_argument('characters', nargs='*', help='names of folders under characters/ (default: all)')
    ap.add_argument('--known', action='store_true', help='only the list of known errors')
    ap.add_argument('--install', type=Path, metavar='DIR', help='also copy it to this folder')
    ap.add_argument('--from', dest='base', type=Path, default=ROOT / 'characters', help=argparse.SUPPRESS)
    ap.add_argument('--dist', type=Path, default=ROOT / 'dist', help=argparse.SUPPRESS)
    a = ap.parse_args()
    folders = [] if a.known else [a.base / c for c in a.characters] or sorted(p.parent for p in a.base.glob('*/generated.json'))
    missing = [f.name for f in folders if not (f / 'generated.json').exists()]
    if missing:
        sys.exit(f"Not checked yet: {', '.join(missing)}. Run check.py with the export first.")
    if not folders and not a.known:
        sys.exit('No characters yet. Run check.py with an export first, or use --known.')
    fixes = combine([load(ROOT / 'fixes' / 'known.json')] + [load(d / f) for d in folders for f in ('fixes.json', 'generated.json') if (d / f).exists()])
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / 'ext'
        shutil.copytree(ROOT / 'extension', src)
        (src / 'scripts' / 'fixes_data.lua').write_text(data_lua(fixes), encoding='ascii')
        interpreter = shutil.which('lua') or shutil.which('lua5.4') or shutil.which('lua5.3')
        for d in folders if interpreter else []:
            p = subprocess.run([interpreter, str(ROOT / 'tests' / 'runtime_test.lua'), str(src / 'scripts') + '/', str(d / 'sheet.lua')], capture_output=True, text=True)
            if p.returncode or 'FAIL' in p.stdout or 'ALL OK' not in p.stdout:
                sys.exit(f'{d.name}: the dry run failed, nothing built.\n{p.stdout[-3000:]}{p.stderr[-1500:]}')
            (d / 'preview.txt').write_text(p.stdout, encoding='utf-8')
            print(f"{d.name}: dry run ok, {p.stdout.count('[To fix]')} entries to fix (see {d / 'preview.txt'})")
        if folders and not interpreter:
            print('lua is not installed: the dry run was skipped.')
        a.dist.mkdir(parents=True, exist_ok=True)
        out = a.dist / 'character-fixes.ext'
        with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
            for f in sorted(p for p in src.rglob('*') if p.is_file()):
                z.write(f, f.relative_to(src).as_posix())
    print(f'{out}: {len(fixes)} fixes' + (f" for {', '.join(d.name for d in folders)}" if folders else ''))
    if a.install:
        if not a.install.is_dir():
            sys.exit(f'{a.install} is not a folder.')
        shutil.copy(out, a.install)
        print(f'copied to {a.install}')


if __name__ == '__main__':
    main()
