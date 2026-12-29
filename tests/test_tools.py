"""check.py and build.py with made-up characters and a small made-up index. Run through tests/run.sh."""
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TMP = tempfile.TemporaryDirectory()
os.environ['PF2E_MCP_HOME'] = TMP.name
sys.path.insert(0, str(ROOT))
import build  # noqa: E402
import check  # noqa: E402
from pf2e_mcp import common  # noqa: E402


def spell(name, level, formula, step, per, kind='fire', text='', save=None, basic=False, kinds=('damage',)):
    p = {'damage': {'0': {'formula': formula, 'type': kind, 'kinds': list(kinds)}} if formula else {},
         'heightening': {'type': 'interval', 'interval': per, 'damage': {'0': step}} if step else None,
         'defense': {'save': {'statistic': save, 'basic': basic}} if save else None}
    return name, level, json.dumps(p), text


def make_index():
    db = sqlite3.connect(common.DB_PATH)
    db.executescript('CREATE TABLE records (id INTEGER PRIMARY KEY, source, book, type, category, name, nname, level, rarity, traits, remaster, payload, text);'
                     'CREATE TABLE renames (kind, old, nold, status, new, targets);')
    for n, lv, p, t in [spell('Test Bolt', 3, '6d6', '2d6', 1, save='reflex', basic=True), spell('Test Mend', 5, '5d8', '1d8', 1, 'vitality', 'Heightened (+2) more', kinds=['healing']),
                        spell('Test Dread', 1, None, None, 1, save='will'), spell('Good Bolt', 1, '2d6', '2d6', 1)]:
        db.execute("INSERT INTO records (source, type, name, nname, level, remaster, payload, text) VALUES ('foundry', 'spell', ?, ?, ?, 1, ?, ?)", (n, common.norm(n), lv, p, t))
    db.execute("INSERT INTO records (source, type, name, nname, level, remaster, payload, text) VALUES ('foundry', 'equipment', 'Test Cloak', 'test cloak', 3, 1, ?, '')",
               (json.dumps({'rules': [{'key': 'FlatModifier', 'selector': 'stealth', 'type': 'item', 'value': 1}]}),))
    db.execute("INSERT INTO renames VALUES ('spell', 'Old Bolt', 'old bolt', 'renamed', 'Good Bolt', '')")
    db.commit()


def el(tag, v):
    if isinstance(v, list):
        return f'<{tag}>' + ''.join(el(f'id-{i + 1:05d}', x) for i, x in enumerate(v)) + f'</{tag}>'
    if isinstance(v, dict):
        return f'<{tag}>' + ''.join(el(k, x) for k, x in v.items()) + f'</{tag}>'
    kind = 'dice' if tag == 'dice' else 'number' if isinstance(v, (int, float)) else 'string'
    return f'<{tag} type="{kind}">{v}</{tag}>'


def export(name, spells, **more):
    p = Path(TMP.name) / f'{name}.xml'
    body = {'name': name, 'level': 9, 'spellset': [{'label': 'Sorcerer', 'levels': {'level5': {'spells': spells}}}], 'skilllist': [], **more}
    p.write_text('<root>' + el('character', body) + '</root>', encoding='utf-8')
    return p


def entry(name, *actions):
    return {'name': name, 'actions': list(actions)}


def party(path, *exports):
    parts = [x.read_text(encoding='utf-8')[len('<root>'):-len('</root>')] for x in exports]
    path.write_text('<root>' + ''.join(parts) + '</root>', encoding='utf-8')
    return path


def damage(dice, stat='', kind='fire', lst='damagelist'):
    return {'type': 'damage' if lst == 'damagelist' else 'heal', lst: [{'dice': dice, 'dicestat': stat, 'type': kind}]}


class Tools(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        make_index()
        cls.out = Path(TMP.name) / 'characters'
        cls.alice = export('Alice', [
            entry('*(S) Test Bolt *', {'type': 'cast', 'savetype': 'reflex'}, damage('6d6')),
            entry('Test Mend', damage('5d8', kind='', lst='heallist')),
            entry('Test Dread', {'type': 'cast'}, {'type': 'effect', 'label': 'Frightned: 1'}),
            entry('Good Bolt', damage('2d6', 'sl')), entry('Good Bolt Grad 5', damage('10d6')), entry('Old Bolt', damage('2d6')), entry('Own Idea', damage('1d6')),
        ], inventorylist=[{'name': 'Test Cloak', 'carried': 2, 'automation': ''}])
        cls.bob = export('Bob', [entry('Test Bolt', {'type': 'cast', 'savetype': 'reflex', 'onmissdamage': 'half'}, damage('3d6', 'sl'))])
        cls.run_tool('check.py', cls.alice, cls.bob, '--out', cls.out)

    @staticmethod
    def run_tool(tool, *args, ok=True):
        p = subprocess.run([sys.executable, str(ROOT / tool), *map(str, args)], capture_output=True, text=True, env=os.environ)
        if ok and p.returncode:
            raise AssertionError(p.stdout + p.stderr)
        return p

    def fixes(self, who):
        return {f['name']: f for f in build.load(self.out / who / 'generated.json')}

    def test_finds_wrong_rolls_saves_and_labels(self):
        f = self.fixes('alice')
        self.assertEqual(sorted(f), ['Test Bolt', 'Test Dread', 'Test Mend'])
        new = f['Test Bolt']['lines'][0]['new']
        self.assertEqual((new['dice'], new['dicestat'], new['dicemod'], f['Test Bolt']['half']), ('2d6', 'sl', 0, 'reflex'))
        self.assertEqual((f['Test Dread']['save'], f['Test Dread']['labels']), ('will', [['Frightned', 'Frightened']]))

    def test_the_text_wins_over_a_wrong_step_and_heal_lines_have_no_extra_dice(self):
        r = self.fixes('alice')['Test Mend']['lines'][0]
        self.assertEqual((r['new']['dice'], r['new']['dicestat'], r['add']['dice'], r['add']['dicestat'], r['new']['dicemod'], r['add']['dicemod']), ('2d8', '', '1d8', 'oddsl', 0, 0))

    def test_report(self):
        text = (self.out / 'alice' / 'report.md').read_text(encoding='utf-8')
        for part in ('Own Idea**: not in the Foundry data', 'the Remaster has Good Bolt', '| Test Cloak | nothing | [EFFECT equip SKILL: +1 item, stealth] |'):
            self.assertIn(part, text)
        self.assertNotIn('**Good Bolt', text)

    def test_party_in_one_extension(self):
        p = self.run_tool('build.py', '--from', self.out, '--dist', self.out / 'dist')
        self.assertIn('alice: dry run ok, 3 entries', p.stdout)
        self.assertIn('bob: dry run ok, 1 entries', p.stdout)
        with zipfile.ZipFile(self.out / 'dist' / 'character-fixes.ext') as z:
            self.assertIn('extension.xml', z.namelist())
            data = z.read('scripts/fixes_data.lua').decode()
        self.assertEqual(data.count('name = "Test Bolt"'), 1)
        self.assertIn('dice = "6d6"', data)
        self.assertIn('dice = "3d6"', data)

    def test_own_fixes_are_kept_and_checked(self):
        own = self.out / 'bob' / 'fixes.json'
        before = own.read_text()
        try:
            own.write_text('[{"name": "Mine", "save": "will"}]')
            self.run_tool('check.py', self.bob, '--out', self.out)
            self.assertIn('Mine', own.read_text())
            own.write_text('[{"name": "Mine", "savee": "will"}]')
            p = self.run_tool('build.py', '--from', self.out, '--dist', self.out / 'dist2', ok=False)
            self.assertIn('Mine: unknown key: savee', p.stderr)
            self.assertFalse((self.out / 'dist2').exists())
        finally:
            own.write_text(before)

    def check_one(self, name, *spells, **more):
        out = self.out.parent / 'more'
        self.run_tool('check.py', export(name, list(spells), **more), '--out', out)
        d = out / check.slug(name)
        return {f['name']: f for f in build.load(d / 'generated.json')}, (d / 'report.md').read_text(encoding='utf-8')

    def test_a_party_export_has_all_characters(self):
        out = self.out.parent / 'party'
        self.run_tool('check.py', party(Path(TMP.name) / 'party.xml', self.alice, self.bob), '--out', out)
        self.assertEqual(sorted(p.name for p in out.iterdir()), ['alice', 'bob'])
        self.assertEqual(build.load(out / 'alice' / 'generated.json'), build.load(self.out / 'alice' / 'generated.json'))

    def test_actions_with_different_amounts_are_only_reported(self):
        fixes, text = self.check_one('Cleo', entry('Test Bolt', {'type': 'cast', 'savetype': 'reflex', 'onmissdamage': 'half'}, damage('2d6'), damage('3d6')))
        self.assertEqual(fixes, {})
        self.assertIn('roll different amounts', text)

    def test_a_copy_for_one_rank_is_not_changed(self):
        cast = {'type': 'cast', 'savetype': 'reflex', 'onmissdamage': 'half'}
        fixes, text = self.check_one('Dora', entry('Test Bolt (Rank 5)', cast, damage('10d6')), entry('Good Bolt (Rank 5)', damage('9d6')))
        self.assertEqual(fixes, {})
        self.assertNotIn('Test Bolt', text)
        self.assertIn('made for rank 5', text)

    def test_wrong_damage_type_is_reported(self):
        self.assertIn('damage type negative', self.check_one('Emil', entry('Good Bolt', damage('2d6', 'sl', kind='negative')))[1])

    def test_export_after_apply_still_builds(self):
        undo = [damage('6d6')]
        sp = {'name': 'Test Bolt', 'actions': [{'type': 'cast', 'savetype': 'reflex', 'onmissdamage': 'half'}, damage('2d6', 'sl')], 'sf_undo': undo, 'sf_sig': 'x'}
        out = self.out.parent / 'after'
        self.run_tool('check.py', export('Finn', [sp]), '--out', out)
        self.assertEqual(build.load(out / 'finn' / 'generated.json'), [])
        self.assertIn('finn: dry run ok', self.run_tool('build.py', '--from', out, '--dist', out / 'dist').stdout)
        self.assertIn('Fixed before the export: Undone', (out / 'finn' / 'preview.txt').read_text(encoding='utf-8'))

    def test_folder_names_differ(self):
        self.assertEqual(check.slug('Alice B.'), 'alice-b')
        names = ['Jäger', 'Jager', 'Jaeger', 'Ольга', 'Иван', '']
        self.assertEqual(len({check.slug(n) for n in names}), len(names))

    def test_wrong_types_are_refused(self):
        line = {'dice': '1d6', 'dicestat': '', 'dicemod': 0, 'bonus': 0, 'stat': '', 'statmult': 1, 'type': ''}
        for bad in ({'minrank': '4', 'save': 'will'}, {'names': 'X', 'save': 'will'}, {'lines': {}}, {'labels': [['a']]}, {'duration': {'old': [], 'new': [1, 'hour']}},
                    {'duration': {'old': [1, 'hour'], 'new': [1, 'hour']}}, {'actions': [{'type': 'effect', 'label': 'x', 'end': 1}]}, {'save': 5},
                    {'lines': [{'list': 'damagelist', 'old': line, 'new': {**line, 'bonus': '1'}}]}):
            self.assertIsNotNone(build.check({'name': 'X', **bad}), bad)

    def test_one_name_can_have_fixes_for_different_ranks(self):
        low, high = {'name': 'X', 'save': 'will', 'maxrank': 4}, {'name': 'X', 'save': 'reflex', 'minrank': 5}
        self.assertEqual(len(build.combine([[low, high]])), 2)
        with self.assertRaises(SystemExit):
            build.combine([[low, {**high, 'minrank': 4}]])

    def test_contradicting_fixes_stop_the_build(self):
        with self.assertRaises(SystemExit):
            build.combine([[{'name': 'X', 'save': 'will'}], [{'name': 'x (S)', 'save': 'reflex'}]])

    def test_known_fixes_are_valid(self):
        self.assertGreater(len(build.load(ROOT / 'fixes' / 'known.json')), 20)

    def test_two_exports_of_one_character_are_refused(self):
        copy = Path(TMP.name) / 'Alice_old.xml'
        copy.write_bytes(self.alice.read_bytes())
        self.assertIn('both "Alice"', self.run_tool('check.py', self.alice, copy, '--out', self.out / 'x', ok=False).stderr)

    def test_lua_text(self):
        self.assertEqual(build.lua_string('a"\\\né'), '"a\\034\\092\\010\\195\\169"')


if __name__ == '__main__':
    unittest.main()
