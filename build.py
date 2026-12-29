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
NAME_PATTERN = re.compile(r'[A-Za-z_]\w*')
LINE = {'dice': str, 'dicestat': str, 'dicemod': (int, float), 'bonus': (int, float), 'stat': str, 'statmult': (int, float), 'type': str}
SIMPLE = {'name', 'note', 'lines', 'labels', 'save', 'half'}
ENTRY = SIMPLE | {'names', 'records', 'rank', 'minrank', 'maxrank', 'minlevel', 'maxlevel', 'duration', 'exact', 'fields', 'heal', 'actions'}
CHAR = {'name', 'note', 'kind', 'list', 'source', 'automation', 'effects', 'add', 'speed', 'skills', 'equipped', 'optional', 'bloodline'}
SAVES = ('fortitude', 'reflex', 'will')
UNITS = ('', 'minute', 'hour', 'day')
# Fields of an effect that a fix may add to an item without actions.
ACTION = {'type': str, 'label': str, 'targeting': str, 'durunit': str, 'resultstate': str, 'apply': str,
          'order': int, 'durmod': int, 'durmult': int, 'applyusage': int, 'includeinminlist': int}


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


def is_number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def texts(v, n=None):
    return isinstance(v, list) and all(isinstance(x, str) for x in v) and (len(v) == n if n else len(v) > 0)


def check_types(f):
    """The values the extension relies on: a wrong type there is a script error for every player."""
    for k in ('note', 'save', 'half', 'list', 'add'):
        if k in f and not isinstance(f[k], str):
            return f'{k} must be a text'
    for k in ('rank', 'minrank', 'maxrank', 'minlevel', 'maxlevel'):
        if k in f and (not isinstance(f[k], int) or isinstance(f[k], bool)):
            return f'{k} must be a whole number, without quotes'
    for k in ('records', 'exact', 'equipped', 'optional', 'bloodline', 'speed'):
        if k in f and not isinstance(f[k], bool):
            return f'{k} must be true or false'
    for k in ('names', 'source'):
        if k in f and not texts(f[k]):
            return f'{k} must be a list of texts'
    for k in ('lines', 'labels', 'fields', 'actions', 'effects', 'skills'):
        if k in f and not (isinstance(f[k], list) and f[k]):
            return f'{k} must be a list with at least one entry'
    for k in ('lines', 'fields', 'actions'):
        if any(not isinstance(x, dict) for x in f.get(k, [])):
            return f'every entry of {k} must be in curly brackets'
    if 'heal' in f and not isinstance(f['heal'], dict):
        return 'heal must be in curly brackets'
    return None


def check(f):
    """What is wrong with a fix, or None."""
    if not isinstance(f, dict) or not isinstance(f.get('name'), str) or not clean(f['name']):
        return 'needs a name'
    allowed = CHAR if f.get('kind') == 'char' else ENTRY
    if set(f) - allowed:
        return 'unknown key: ' + ', '.join(sorted(set(f) - allowed))
    problem = check_types(f)
    if problem:
        return problem
    if f.get('kind') == 'char':
        if f.get('list') not in ('inventorylist', 'specialabilitylist') or not f.get('source') or not texts(f.get('automation'), 2):
            return 'needs list (inventorylist or specialabilitylist), source and automation [old, new]'
        if any(s != s.strip().lower() for s in f['source']):
            return 'source must be in lower case'
        if any(not isinstance(x, list) or len(x) != 2 or not isinstance(x[0], str) or not (x[1] is False or isinstance(x[1], str)) for x in f.get('effects', [])):
            return 'an effect change is [old, new] or [old, false]'
        if any(not isinstance(x, list) or len(x) != 2 or not isinstance(x[0], str) or not is_number(x[1]) for x in f.get('skills', [])):
            return 'a skill bonus is [skill, number]'
        return None if f.get('effects') or f.get('add') else 'needs effects or add'
    if not set(f) & {'lines', 'labels', 'save', 'half', 'fields', 'duration', 'heal', 'actions'}:
        return 'changes nothing'
    if f.get('exact') and not f.get('names'):
        return 'exact needs names'
    if any(f.get(k, 'will') not in SAVES for k in ('save', 'half')):
        return 'save and half must be fortitude, reflex or will'
    lines = []
    for r in f.get('lines', []):
        if r.get('list') not in ('damagelist', 'heallist') or 'old' not in r or 'new' not in r or set(r) - {'list', 'old', 'new', 'add'}:
            return 'a line needs list, old and new (false = remove the line), and can have add'
        lines += [(r['list'], r['old'])] + [(r['list'], r[k]) for k in ('new', 'add') if r.get(k)]
    if f.get('heal'):
        lines += [('damagelist', f['heal'].get('old'))] + [('heallist', f['heal'].get(k)) for k in ('new', 'add') if k == 'new' or f['heal'].get(k)]
    for lst, x in lines:
        if not isinstance(x, dict) or set(x) != set(LINE) or any(not isinstance(x[k], t) or isinstance(x[k], bool) for k, t in LINE.items()):
            return 'a line needs exactly these values: ' + ', '.join(LINE)
        if lst == 'heallist' and x['dicemod']:
            return 'FG ignores dicemod on heal lines; use a second line (add)'
        if not re.fullmatch(r'(\d+d\d+(\+\d+d\d+)*)?', x['dice']):
            return f"dice must look like 2d6 or 1d10+2d6, not {x['dice']!r}"
    if any(not texts(x, 2) or x[0] == x[1] or not x[0] for x in f.get('labels', [])):
        return 'a label change is [old, new]'
    if 'duration' in f:
        d = f['duration']
        if not isinstance(d, dict) or set(d) != {'old', 'new'} or not isinstance(d['old'], list) or not d['old'] or any(
                not isinstance(x, list) or len(x) != 2 or not isinstance(x[0], int) or isinstance(x[0], bool) or x[1] not in UNITS for x in durations(d) + [d['new']]):
            return 'duration needs old and new, each as [number, "minute"] (or "hour", "day", "" for rounds); old can be a list of them'
        if d['new'] in durations(d):
            return 'the new duration is also an old one'
    for x in f.get('fields', []):
        kind = {'string': str, 'number': (int, float)}.get(x.get('type'))
        if not {'field', 'type', 'old', 'new'} <= set(x) or set(x) - {'field', 'type', 'old', 'new', 'unit', 'result'} or not kind \
                or not isinstance(x['field'], str) or not NAME_PATTERN.fullmatch(x['field']) or not isinstance(x['old'], kind) or not isinstance(x['new'], kind):
            return 'a field needs field, type ("string" or "number"), old and new of that type'
        if not isinstance(x.get('unit', ''), str) or not isinstance(x.get('result', True), bool):
            return 'unit must be a text, result true or false'
    for x in f.get('actions', []):
        wrong = [k for k, v in x.items() if k not in ACTION or not isinstance(v, ACTION[k]) or isinstance(v, bool)]
        if wrong or x.get('type') != 'effect' or not x.get('label'):
            return 'an action needs type "effect" and a label, and can only have ' + ', '.join(ACTION) + (f". Wrong: {', '.join(wrong)}" if wrong else '')
    return None


def durations(d):
    """The old durations as a list, whether one or several are given."""
    return d['old'] if isinstance(d['old'][0], list) else [d['old']]


def shown_name(s):
    """The name without player tags and suffixes: '*(S) (B) Fireball (Rank 6) *' -> 'Fireball'. Like plainName in the extension."""
    s = re.sub(r'^[\s*]*(?:\([^()]{1,3}\)\s*)*', '', s or '')
    s = re.sub(r'\s*\*+\s*$', '', s)
    return re.sub(r'(?:\s*\([^()]*\))+\s*$', '', s).strip()


def clean(s):
    return shown_name(s).lower()


def spans(f):
    """Ranks and levels a fix is for. An entry on a sheet can only get one fix, so they must not overlap for one name."""
    return f.get('minrank', -1), f.get('maxrank', 99), f.get('minlevel', -1), f.get('maxlevel', 99)


def overlap(a, b):
    x, y = spans(a), spans(b)
    return x[0] <= y[1] and y[0] <= x[1] and x[2] <= y[3] and y[2] <= x[3]


def mergeable(a, b):
    return set(a) | set(b) <= SIMPLE and all(a.get(k, b.get(k)) == b.get(k, a.get(k)) for k in ('save', 'half')) \
        and not any(x['list'] == y['list'] and x['old'] == y['old'] and x != y for x in a.get('lines', []) for y in b.get('lines', []))


def clash(a, b):
    sys.exit(f"{a['name']}: two fixes for the same entry that can't be combined automatically. Put everything into one of them and delete "
             'the other. If one is in fixes/known.json, make the change there.')


def merge(a, b):
    """Two simple fixes for the same spell (for example from two characters) as one."""
    if not mergeable(a, b):
        clash(a, b)
    out = {**b, **a}
    for k in ('lines', 'labels'):
        both = a.get(k, []) + [x for x in b.get(k, []) if x not in a.get(k, [])]
        if both:
            out[k] = both
    return out


def combine(lists):
    out = {}
    for f in (f for fixes in lists for f in fixes):
        if f.get('kind'):
            key = ('char', f['name'].lower())
        else:
            key = (clean(f['name']), *spans(f), f['name'].lower() if f.get('exact') else '')
        if key in out and out[key] != f:
            f = clash(out[key], f) if f.get('kind') else merge(out[key], f)
        out[key] = f
    owner = {}
    for f in out.values():
        if f.get('kind'):
            continue
        for n in {clean(n) for n in [f['name'], *f.get('names', [])]}:
            for g in owner.get(n, []):
                both_exact = f.get('exact') and g.get('exact') and not {x.lower() for x in f['names']} & {x.lower() for x in g['names']}
                if overlap(f, g) and not both_exact:
                    clash(f, g)
            owner.setdefault(n, []).append(f)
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
    fixes = [{**f, 'duration': {'old': durations(f['duration']), 'new': f['duration']['new']}} if 'duration' in f else f for f in fixes]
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
            p = subprocess.run([interpreter, str(ROOT / 'tests' / 'runtime_test.lua'), str(src / 'scripts') + '/', str(d / 'sheet.lua')], capture_output=True, text=True,
                               encoding='utf-8', errors='replace')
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
