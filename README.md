# PF2e Character Fixes for Fantasy Grounds

Finds wrong automation on Pathfinder Second Edition characters (`PFRPG2`, Fantasy Grounds Unity) and builds an extension that
corrects it on the character sheet. Works for one character or a whole party.

It is a one-shot tool: check the sheets, build the extension, each player applies the fixes once. After that the corrected values
are on the sheet. The library modules are never changed.

**How it finds errors**
- `check.py` compares every spell with the public [Foundry PF2e data](https://github.com/foundryvtt/pf2e): dice at every rank,
  saves, conditions. What it is sure of becomes a fix; the rest goes into a report.
- **An AI assistant such as Claude Code** can work through that report with you: spell effects, items, feats, numbers entered by
  hand. It uses the [pf2e-mcp](https://github.com/mbastian71/pf2e-mcp) rules server, which setup installs. `AGENTS.md` tells it how.
- To check the **whole character** (calculations, feats, requirements), ask Claude Code to *"audit Alice"*. That needs pf2e-mcp 0.6.0 or newer
  and gives you a list, not a fix.
- `fixes/known.json` holds errors found so far. They are always included and only show up on sheets that have them.

**Early version:** used for one character so far. The checker has run on a party of five, but not every kind of fix has been tried
in a live game yet. Try it on a copy of the character first.

## Setup (once)

Needs Python 3.11 or newer and git. Lua is optional, for the dry run.

```sh
git clone https://github.com/mbastian71/fg-pf2e-character-fixes
cd fg-pf2e-character-fixes
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/pf2e-mcp-index      # downloads the Foundry data once, about 400 MB
```

On Windows, use `py -m venv .venv` and `.venv\Scripts\` instead of `.venv/bin/`, in `.mcp.json` too.

## Use

1. Create the folder `exports/` here. In Fantasy Grounds, export the characters (`/exportchar`, one or all in one file) and put the `.xml` files into it.
2. Check them:
   ```sh
   .venv/bin/python check.py exports/              # everyone
   .venv/bin/python check.py exports/Alice.xml     # or one character
   ```
3. Read `characters/<name>/report.md`, or open this folder in Claude Code and say: *Go through the report of Alice with me.*
   Fixes made by hand go into `characters/<name>/fixes.json`; `FIXES.md` describes the format.
4. Build the extension:
   ```sh
   .venv/bin/python build.py                       # everyone checked so far
   .venv/bin/python build.py alice                 # or only some
   ```
   The result is always one file, `dist/character-fixes.ext`. With Lua installed, the fixes are tried on each sheet first:
   Apply must leave nothing wrong, and Undo must restore the sheet exactly.

`exports/` and `characters/` are personal data; git ignores them.

## In Fantasy Grounds

- **GM:** copy `character-fixes.ext` into the `extensions` folder of the Fantasy Grounds data folder (Launcher › Settings › *Data
  Folder*), restart, and tick it when loading the campaign. Players get it automatically.
- **Player:** type `/fix`. The window lists what is wrong on your own sheet, with old and new values. Tick, **Apply**. **Undo** takes
  it back. Values you changed yourself are left alone.
- Everyone sees only their own character's errors, and nothing changes without **Apply**.
- **Keep the extension** as long as someone may want to use Undo. A new version for more characters simply replaces the old file;
  fixes applied with the old one can still be undone.

## Limits

- Foundry is community data, and it can be wrong too. Look at the automatic fixes once.
- Spells that roll differently per number of actions or per result are only reported, never fixed automatically.
- Not compared automatically: persistent and splash damage, durations and targets of effects, and whether a character was built
  correctly.
- Characters are matched by what is on the sheet, not by name: two characters with the same wrong spell get the same fix.

## Tests

`tests/run.sh` (needs Lua). It uses made-up characters and a small made-up index.

## License

MIT, see `LICENSE`. Unofficial fan project, not affiliated with or endorsed by Paizo, SmiteWorks or Foundry. It contains no ruleset
code and no rules text from their products.
