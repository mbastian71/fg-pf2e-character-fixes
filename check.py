#!/usr/bin/env python3
"""Step 1: compare Fantasy Grounds character exports with the Foundry PF2e data.

    ./check.py exports/Alice.xml            one character
    ./check.py exports/                     the whole party (every .xml in the folder)

Writes for each character, under characters/<name>/:
    generated.json  fixes it is sure of: spell dice at every rank, missing saves and basic saves, misspelt conditions
    report.md       what it fixed, and what a person or an AI assistant has to look at
    fixes.json      for fixes made by hand; created empty once, never overwritten
    sheet.lua       the sheet's data for the dry run in build.py

Needs the rules index of pf2e-mcp (command pf2e-mcp-index, which downloads the Foundry data). No website is contacted.
"""
import argparse
import collections
import difflib
import itertools
import json
import re
import sqlite3
import sys
import unicodedata
import xml.etree.ElementTree as ET
from pathlib import Path
from zlib import crc32

from pf2e_mcp import common, mechanics

import build
from build import shown_name

ROOT = Path(__file__).resolve().parent
LISTS = ('damagelist', 'heallist')
DAMAGE_TYPES = {'bludgeoning', 'piercing', 'slashing', 'bleed', 'acid', 'cold', 'electricity', 'fire', 'sonic', 'vitality', 'void', 'force', 'spirit',
                'mental', 'poison', 'precision', 'splash', 'persistent', 'nonlethal', 'magic', 'untyped'}
ENERGY = {'acid', 'cold', 'electricity', 'fire', 'sonic', 'vitality', 'void'}
CONDITIONS = ('blinded broken clumsy concealed confused controlled cursebound dazzled deafened doomed drained dying encumbered enfeebled '
              'fascinated fatigued fleeing friendly frightened grabbed helpful hidden hostile immobilized indifferent invisible '
              'observed off-guard paralyzed petrified prone quickened restrained sickened slowed stunned stupefied unconscious '
              'undetected unfriendly unnoticed wounded').split()


# ── Reading the export ────────────────────────────────────────────────────────

def text(e, tag):
    return ' '.join(''.join(n.itertext()) for n in e.findall(tag)).strip()


def actions_of(e):
    out = []
    for c in e.findall('actions/*'):
        a = {k.tag: (k.text or '').strip() for k in c if len(k) == 0 and (k.text or '').strip()}
        for lst in LISTS:
            if c.find(lst) is not None:
                a[lst] = [{k.tag: (k.text or '').strip() for k in x if (k.text or '').strip()} for x in c.find(lst)]
        out.append(a)
    return out


def base_name(n):
    """(spell, rank) for a name with its rank written out: 'Heal Grad 6', 'Invisibility 4th Rank', 'Fireball (Rank 6)'. Rank None without one."""
    n = re.sub(r'\(((?:rank|grad|rang)\s+\d+|\d+(?:st|nd|rd|th)[ -]rank)\)', r'\1', n.replace('\\n', ' '), flags=re.I)
    n = shown_name(n)
    m = re.fullmatch(r'(.+?)\s+(?:(?:rank|grad|rang)\s+(\d+)\w?|(\d+)(?:st|nd|rd|th)[ -]rank)', n, re.I)
    return (m[1], int(m[2] or m[3])) if m else (shown_name(n), None)


def num(v, default=0):
    f = float(v if v not in (None, '') else default)
    return int(f) if f == int(f) else f


def dice(s):
    count = collections.Counter()
    for n, d in re.findall(r'(\d*)d(\d+)', s or ''):
        count['d' + d] += int(n or 1)
    return '+'.join(f'{count[d]}{d}' for d in sorted(count))


def line(e):
    stat = e.get('stat') or ''
    return {'dice': dice(e.get('dice')), 'dicestat': e.get('dicestat') or '', 'dicemod': num(e.get('dicemod')), 'bonus': num(e.get('bonus')),
            'stat': stat, 'statmult': num(e.get('statmult'), 1) if stat else 1, 'type': (e.get('type') or '').strip().lower()}


def capped(actions):
    return any(num(e.get(k)) for a in actions for lst in LISTS for e in a.get(lst, []) for k in ('dicestatmax', 'statmax'))


def simple(actions):
    """The parts a fix may touch, per action."""
    return [{'type': a.get('type') or '', 'label': a.get('label') or '', 'save': a.get('savetype') or '',
             **{k: [line(e) for e in a.get(k) or []] for k in LISTS}} for a in actions]


# ── Spell damage and healing: the sheet against Foundry, at every rank ────────

def is_temp(a):
    return a.get('type') == 'heal' and (a.get('healtype') or '').lower() == 'temp'


def rolls(actions, rank, healing):
    return mechanics.fg_candidates([a for a in actions if not (healing and is_temp(a))], rank, healing)


def wanted(fd, base, rank, healing):
    """What Foundry rolls: a text like '6d6', '' for nothing, None if it can't be worked out."""
    f = mechanics.foundry_damage(fd, base, rank, healing)
    return None if f is None else (mechanics.signature(f[0], f[1]) if (f[0] or f[1]) else '')


def matches(actions, fd, base, healing, ranks=None):
    for rank in ranks or range(base, 11):
        want, have = wanted(fd, base, rank, healing), rolls(actions, rank, healing)
        if want is None or (want and want not in have) or (not want and have and have != {'0'}):
            return False
    return True


def one_line(entry, fd, base, healing):
    """Variants of a line: dice size from Foundry, count, rank multiplier and extra dice searched."""
    formulas = [p.get('formula') for p in (fd.get('damage') or {}).values()]
    formulas += ((fd.get('heightening') or {}).get('damage') or {}).values()
    dies = {d for f in formulas for d in (mechanics._parse_formula(f) or [()])[0]}
    flat = [f for f in formulas if re.fullmatch(r'\s*\d+\s*', str(f or ''))]
    if flat and not dies and not entry.get('dice'):  # flat damage that grows with rank
        for stat, mult in itertools.product(('sl', 'oddsl', 'evensl'), range(1, 31)):
            yield dict(entry, stat=stat, statmult=str(mult), bonus=str(int(flat[0]) - mult * mechanics._level_stat(stat, base, 0)))
    for die, count, stat, extra in itertools.product(sorted(dies), range(1, 11), ('', 'sl', 'oddsl', 'evensl'), range(-10, 11)):
        if not (extra and (healing or not stat)):  # FG ignores extra dice on heal lines
            yield dict(entry, dice=f'{count}d{die}', dicestat=stat, dicemod=str(extra))


def variants(entry, fd, base, healing):
    singles = list(one_line(entry, fd, base, healing))
    yield from ([e] for e in singles)
    for e in singles:  # a fixed line plus a growing one, for what a single line can't express
        if e.get('dicestat') and e.get('dicemod') == '0':
            die = e['dice'].split('d')[1]
            for n in range(1, 11):
                yield [dict(entry, dice=f'{n}d{die}', dicestat='', dicemod='0'), e]


def part_of(fd, kind):
    """Foundry's data reduced to the one part with this damage type."""
    parts = {k: p for k, p in fd['damage'].items() if p.get('category') not in ('persistent', 'splash')}
    keys = [k for k, p in parts.items() if p.get('type') == kind]
    if not keys and kind in ENERGY:  # the caster picks the energy: Foundry stores one example, FG one action per type
        keys = [k for k, p in parts.items() if p.get('type') in ENERGY]
    if len(keys) != 1:
        return None
    h = dict(fd.get('heightening') or {})
    if 'damage' in h:
        h['damage'] = {k: v for k, v in h['damage'].items() if k in keys}
    return dict(fd, damage={keys[0]: parts[keys[0]]}, heightening=h)


def fix_rolls(actions, fd, base):
    """The actions with lines rewritten so that they roll what Foundry rolls at every rank, or (None, why not)."""
    for healing in (False, True):
        if matches(actions, fd, base, healing):
            continue
        kind, lst = ('heal', 'heallist') if healing else ('damage', 'damagelist')
        idx = [(i, j) for i, a in enumerate(actions) if a.get('type') == kind and not (healing and is_temp(a))
               for j, e in enumerate(a.get(lst, [])) if 'persistent' not in (e.get('type') or '').lower()]
        if not idx:
            return None, f'no {kind} roll on the sheet, but Foundry has one'
        if any(wanted(fd, base, r, healing) is None for r in range(base, 11)):
            return None, f"Foundry's {kind} formula depends on the character"
        types = {(actions[i][lst][j].get('type') or '').split(',')[0].strip().lower() for i, j in idx}
        actions = json.loads(json.dumps(actions))
        if len(idx) > 1 and len(types) == 1 and len({i for i, _ in idx}) == 1:  # several lines of one type: merge
            i = idx[0][0]
            actions[i][lst] = [e for k, e in enumerate(actions[i][lst]) if (i, k) not in idx[1:]]
            idx = idx[:1]
        by_type = {}
        for i, j in idx:
            e = line(actions[i][lst][j])
            by_type.setdefault(e['type'], {}).setdefault(i, []).append(e)
        if any(a != b for per_action in by_type.values() for a, b in itertools.combinations(per_action.values(), 2)):
            return None, f'several {kind} actions roll different amounts (per number of actions, or per save result?), and none matches Foundry at every rank'
        if len(idx) == 1:
            i, j = idx[0]
            for v in variants(actions[i][lst][j], fd, base, healing):
                trial = json.loads(json.dumps(actions))
                trial[i][lst][j:j + 1] = v
                if matches(trial, fd, base, healing):
                    actions = trial
                    break
            else:
                return None, f'no FG setting gives the {kind} Foundry has at every rank'
            continue
        for i, j in idx:  # one line per damage type
            old = actions[i][lst][j]
            part = part_of(fd, (old.get('type') or '').split(',')[0].strip().lower())
            if part is None:
                return None, f'{len(idx)} {kind} lines that don\'t map to Foundry\'s damage types'
            if matches([{'type': kind, lst: [old]}], part, base, healing):
                continue
            new = next((e for e in one_line(old, part, base, healing) if matches([{'type': kind, lst: [e]}], part, base, healing)), None)
            if new is None:
                return None, f'no FG setting matches Foundry for the {old.get("type")} line'
            actions[i][lst][j] = new
        if not matches(actions, fd, base, healing):
            return None, f'{len(idx)} {kind} lines; the total differs from Foundry'
    return actions, None


# ── Turning "before and after" into small edits ───────────────────────────────

def odd_types(actions, fd):
    """Damage types on the sheet that don't exist, or differ when both sides have just one."""
    have = {e['type'].split(',')[0].strip() for a in simple(actions) if a['type'] == 'damage' for e in a['damagelist']} - {''}
    want = {p.get('type') for p in (fd.get('damage') or {}).values()} - {None, '', 'untyped'}
    odd = sorted(t for t in have if t not in DAMAGE_TYPES)
    if not odd and len(have) == len(want) == 1 and have != want and not (have | want <= ENERGY):
        odd = sorted(have)
    return [f"damage type {t}, Foundry has {', '.join(sorted(want)) or 'none'}: correct it by hand" for t in odd]


def edits(old, new):
    """The line edits that lead from old to new (both from simple()). Raises ValueError when they aren't that simple."""
    out = []
    if len(old) != len(new):
        raise ValueError('actions added or removed')
    for a, b in zip(old, new):
        for k in LISTS:
            la, lb = a[k], b[k]
            rules = [{'list': k, 'old': x, 'new': y} for x, y in zip(la, lb) if x != y]
            rules += [{'list': k, 'old': x, 'new': False} for x in la[len(lb):]]
            if len(lb) > len(la):
                if not rules or len(lb) != len(la) + 1:
                    raise ValueError('a line would be added without a changed one')
                rules[-1]['add'] = lb[-1]
            out += [r for r in rules if r not in out]
    return out


def apply_edits(lines, actions):
    out = json.loads(json.dumps(actions))
    for a in out:
        for k in LISTS:
            res = []
            for e in a[k]:
                r = next((r for r in lines if r['list'] == k and r['old'] == e), None)
                res += [e] if r is None else ([r['new']] if r['new'] else []) + ([r['add']] if r.get('add') else [])
            a[k] = res
    return out


def misspelt(actions):
    """[(wrong, right)] for condition names in effect labels that are almost, but not quite, a condition."""
    out = []
    for a in actions:
        for part in (a.get('label') or '').split(';') if a.get('type') == 'effect' else []:
            m = re.match(r'\s*([A-Za-z-]{5,})\s*(?::\s*\d+\s*)?$', part)
            if m and m[1].lower() not in CONDITIONS and not any(re.fullmatch(re.escape(m[1].lower().rstrip('e')) + '(e|ed)?', c) or c[:-2] + 'er' == m[1].lower()
                                                                for c in CONDITIONS):  # "Fascinate" and "Controller" are words of their own
                close = difflib.get_close_matches(m[1].lower(), CONDITIONS, 1, 0.85)
                if close and [m[1], close[0].capitalize()] not in out:
                    out.append([m[1], close[0].capitalize()])
    return out


STEP = re.compile(r'\(\+(\d+)\)')


class Index:
    def __init__(self):
        if not common.DB_PATH.exists():
            sys.exit('The rules index is missing. Create it with: pf2e-mcp-index   (downloads about 400 MB of Foundry data once)')
        self.db = sqlite3.connect(f'file:{common.DB_PATH}?mode=ro', uri=True)
        self.db.row_factory = sqlite3.Row

    def find(self, name, types):
        marks = ','.join('?' * len(types))
        return self.db.execute(f"SELECT * FROM records WHERE source = 'foundry' AND nname = ? AND type IN ({marks}) ORDER BY remaster DESC",
                               [common.norm(name), *types]).fetchone()

    def renamed(self, name):
        try:
            r = self.db.execute('SELECT new FROM renames WHERE nold = ? AND new IS NOT NULL AND new != ?', [common.norm(name), '']).fetchone()
        except sqlite3.OperationalError:  # index made by an older pf2e-mcp
            return None
        return r['new'] if r else None


def check_spell(name, acts, sheet_heightened, index):
    """(fix or None, why, [things to look at])"""
    spell, only = base_name(name)
    rec = index.find(spell, ['spell'])
    if not rec:
        new = index.renamed(spell)
        return None, None, [f'old name; the Remaster has {new}. Not compared' if new else 'not in the Foundry data under this name: not compared']
    fd, base, look = json.loads(rec['payload']), rec['level'] or 1, []
    if not rec['remaster']:
        look.append('only a pre-Remaster version in Foundry')
    if not acts:
        return None, None, look + ['no actions on the sheet: add the spell again from the module, or roll by hand']
    if capped(acts):
        return None, None, look + ['a line has a maximum set by hand: not compared']
    fix, why = {'name': shown_name(name)}, []
    look += odd_types(acts, fd)
    h = fd.get('heightening') or {}
    if h.get('type') == 'interval' and fd.get('damage'):
        in_text, on_sheet = set(STEP.findall(rec['text'].partition('Heightened')[1] + rec['text'].partition('Heightened')[2])), set(STEP.findall(sheet_heightened))
        step = str(h.get('interval') or 1)
        if len(in_text) == 1 and step not in in_text:
            step = next(iter(in_text))
            fd = dict(fd, heightening=dict(h, interval=int(step)))
            why.append(f"Foundry's data and text disagree on the step; used (+{step}) from the text")
        if on_sheet and step not in on_sheet:
            return None, None, look + [f'heightens every (+{step}) in Foundry, (+{"/".join(sorted(on_sheet))}) on the sheet: check the rules text']
    if fd.get('damage') and only and only >= base:  # a copy for one rank: right at that rank is enough, and a fix would change it for all
        if not all(matches(acts, fd, base, h, [only]) for h in (False, True)):
            look.append(f'made for rank {only}, but the roll there differs from Foundry: correct it by hand')
    elif fd.get('damage'):
        new, problem = fix_rolls(acts, fd, base)
        if problem:
            look.append(problem)
        elif simple(new) != simple(acts):
            old, want = simple(acts), simple(new)
            try:
                lines = edits(old, want)
                if apply_edits(lines, old) != want or apply_edits(lines, want) != want:
                    raise ValueError('the edits are ambiguous')
                fix['lines'] = lines
                r = next(r for r in range(base, 11) for x in (False, True) if wanted(fd, base, r, x) and wanted(fd, base, r, x) not in rolls(acts, r, x))
                for x in (False, True):
                    if wanted(fd, base, r, x) and wanted(fd, base, r, x) not in rolls(acts, r, x):
                        why.append(f'rank {r}: {" or ".join(sorted(rolls(acts, r, x)))} on the sheet, {wanted(fd, base, r, x)} in Foundry')
            except ValueError as e:
                look.append(f'the roll is wrong, but not fixable by simple edits ({e})')
    elif not fd.get('damage') and mechanics.heightening_gap(sheet_heightened, acts):
        look.append("the text says the roll grows with rank, the sheet's roll doesn't, and Foundry has no numbers")
    save = ((fd.get('defense') or {}).get('save') or {}) if isinstance(fd.get('defense'), dict) else {}
    casts = [a for a in acts if a.get('type') == 'cast']
    if save.get('statistic'):
        have = {a['savetype'] for a in casts if a.get('savetype')}
        if not have:
            fix['save'] = save['statistic']
            why.append(f'no save on the sheet, {save["statistic"]} in Foundry')
        elif save['statistic'] not in have:
            look.append(f'{"/".join(sorted(have))} save on the sheet, {save["statistic"]} in Foundry')
        elif save.get('basic') and not any(a.get('savetype') == save['statistic'] and a.get('onmissdamage') for a in casts):
            fix['half'] = save['statistic']
            why.append('a basic save, but "half on success" isn\'t set')
    labels = misspelt(acts)
    if labels:
        fix['labels'] = labels
        why.append('misspelt condition: ' + ', '.join(f'{a} -> {b}' for a, b in labels))
    return (fix if len(fix) > 1 else None), '; '.join(why), look


def check_character(ch, name, index, known):
    fixes, done, todo, spells = [], [], collections.OrderedDict(), 0
    seen = {}
    for lv in ch.findall('spellset/*/levels/*'):
        for sp in lv.findall('spells/*'):
            raw = text(sp, 'name')
            n = shown_name(raw)
            if n:
                seen.setdefault(n.lower(), (n, []))[1].append((actions_of(sp), text(sp, 'heightened'), raw if base_name(raw)[1] else n))
    known_names = {}
    for f in known:
        for x in {build.clean(x) for x in [f['name'], *f.get('names', [])]}:
            known_names.setdefault(x, []).append(f)
    for key, (n, copies) in seen.items():
        spells += 1
        listed = known_names.get(key, [])
        merged = None
        variants_seen = {json.dumps(simple(a), sort_keys=True) + str([x.get('onmissdamage') for x in a]) + full: (a, t, full) for a, t, full in copies}
        for acts, heightened, full in variants_seen.values():
            if not acts and any(a for a, _, _ in copies):
                todo.setdefault(n, []).append('one copy has no actions: add it again from the module')
                continue
            fix, why, look = check_spell(full, acts, heightened, index)
            if fix and any(not build.mergeable(f, fix) for f in listed):
                look.append(f'also: {why}. Not added, because the known fix for this spell is a special one: check both together')
                fix = None
            if fix:
                merged = build.merge(merged, fix) if merged else fix
                done.append((n, why))
            for x in look:
                if x not in todo.setdefault(n, []):
                    todo[n].append(x)
        if merged:
            fixes.append(merged)
    leads = []
    for lst, types in (('inventorylist', ['equipment', 'weapon', 'armor', 'shield', 'consumable', 'backpack']), ('featlist', ['feat']),
                       ('specialabilitylist', ['feat', 'action']), ('traitlist', ['heritage', 'feat'])):
        for e in ch.findall(f'{lst}/*'):
            n = re.sub(r'^Heritage\s*[-–—]\s*', '', text(e, 'name'))
            rec = index.find(n, types) or (index.find(shown_name(n), types) if lst != 'inventorylist' else None)
            for a in actions_of(e):
                if re.search(r'SKILL:[^;]*\bperception\b', a.get('label') or '', re.I):
                    leads.append((n, a['label'], 'Perception reads PERC:, not SKILL:'))
            if rec:
                have = text(e, 'automation')
                sugg, _ = mechanics.suggest_automation(json.loads(rec['payload']).get('rules'), item=lst == 'inventorylist', record_name=rec['name'])
                if sugg and re.sub(r'\W', '', ''.join(sugg)).lower() not in re.sub(r'\W', '', have).lower():
                    leads.append((n, have or 'nothing', ''.join(sugg)))
    return {'name': name, 'level': text(ch, 'level'), 'spells': spells, 'fixes': fixes, 'done': done,
            'todo': {k: v for k, v in todo.items() if v}, 'leads': list(dict.fromkeys(leads)), 
            'listed': sorted({f['name'] for k in seen for f in known_names.get(k, [])})}


# ── Output ────────────────────────────────────────────────────────────────────

def report(r):
    cell = lambda s: str(s).replace('|', '\\|').replace('\n', ' ')
    out = [f"# {r['name']}, level {r['level']}", '', f"{r['spells']} spells compared with the Foundry data. Personal data: don't publish this file.", '',
           '## Fixed automatically', '', 'In `generated.json`. Based on Foundry only, so look at them once.', '']
    out += [f'- **{n}**: {w}' for n, w in r['done']] or ['Nothing.']
    out += ['', '## On the list of known errors', '', 'Covered by `fixes/known.json` if the sheet still has the wrong values: '
            + (', '.join(r['listed']) or 'none') + '.', '', '## Spells to look at', '']
    out += [f"- **{n}**: {'; '.join(w)}" for n, w in r['todo'].items()] or ['Nothing.']
    out += ['', '## Items, feats and features: leads', '', 'What Foundry automates and the sheet does not, or does differently. Many are right as they are: entered by hand, '
            'granted another way, or not in use. Put real errors into `fixes.json`.', '', '| Entry | On the sheet | Foundry suggests |', '|---|---|---|']
    out += [f'| {cell(a)} | {cell(b)} | {cell(c)} |' for a, b, c in r['leads']]
    out += ['', '## Not checked here', '', 'Persistent and splash damage, effects of spells (values, durations, targets), numbers entered by hand, errata, '
            'and whether the character was built correctly.', '']
    return '\n'.join(out)


def sheet_lua(ch):
    def lua(e):
        t = e.get('type')
        if t == 'dice':
            return '{ _dice = { ' + ', '.join(f'"{d}"' for n, s in re.findall(r'(\d*)(d\d+)', e.text or '') for d in [s] * int(n or 1)) + ' } }'
        if t == 'number':
            return str(num(e.text))
        if t == 'string':
            return build.lua_string(e.text or '')
        return '""' if t else '{ ' + ', '.join(f'["{c.tag}"] = {lua(c)}' for c in e) + ' }'
    parts = ('name', 'level', 'spellset', 'inventorylist', 'featlist', 'specialabilitylist', 'activityset', 'effects', 'skilllist', 'speed', 'sf_char')
    return 'return { ' + ', '.join(f'{p} = {lua(ch.find(p))}' for p in parts if ch.find(p) is not None) + ' }\n'


def slug(name):
    """A folder name. Letters it can't express would make different names equal, so those get a checksum."""
    plain = name.lower().translate(str.maketrans({'ä': 'ae', 'ö': 'oe', 'ü': 'ue', 'ß': 'ss'}))
    plain = ''.join(c for c in unicodedata.normalize('NFKD', plain) if not unicodedata.combining(c))
    short = re.sub(r'[^a-z0-9]+', '-', plain).strip('-')
    return short if name.isascii() and short else f"{short or 'character'}-{crc32(name.encode()) & 0xffff:04x}"


def main():
    ap = argparse.ArgumentParser(description='Compare character exports with the Foundry PF2e data.')
    ap.add_argument('exports', nargs='+', type=Path, help='export files (.xml) or folders with them')
    ap.add_argument('--out', type=Path, default=ROOT / 'characters', help=argparse.SUPPRESS)
    a = ap.parse_args()
    files = [f for p in a.exports for f in (sorted(p.glob('*.xml')) if p.is_dir() else [p])]
    if not files:
        sys.exit('No .xml files found.')
    index, known = Index(), build.load(ROOT / 'fixes' / 'known.json')
    found = {}  # everything is read before anything is written
    for f in files:
        try:
            characters = ET.parse(f).getroot().findall('character')
            if not characters:
                raise ValueError('not a Fantasy Grounds character export')
        except (ET.ParseError, ValueError, OSError) as e:
            sys.exit(f'{f}: {e}')
        for ch in characters:  # an export of the whole party has several
            name = text(ch, 'name') or f.stem
            if name in found:
                sys.exit(f'{f} and {found[name][0]} are both "{name}". Check only the current export of a character.')
            found[name] = f, ch
    for name, (_, ch) in found.items():
        r = check_character(ch, name, index, known)
        d = a.out / slug(name)
        d.mkdir(parents=True, exist_ok=True)
        build.save(d / 'generated.json', r['fixes'])
        (d / 'report.md').write_text(report(r), encoding='utf-8')
        (d / 'sheet.lua').write_text(sheet_lua(ch), encoding='utf-8')
        if not (d / 'fixes.json').exists():
            build.save(d / 'fixes.json', [])
        print(f"{name}: {len(r['fixes'])} spells fixed, {len(r['todo'])} spells to look at, {len(r['leads'])} other leads -> {d / 'report.md'}")


if __name__ == '__main__':
    main()
