# PF2e Character Fixes for Fantasy Grounds

Type `/fix` in Fantasy Grounds, and a window lists what is wrong on your Pathfinder 2e character: spells, feats and items whose automation is known to
be wrong, and entries older than the current module. Tick what you want, click **Apply**, and the sheet is corrected. **Undo** takes it back.

For the `PFRPG2` ruleset in Fantasy Grounds Unity.

## Install (GM)

1. Download `character-fixes.ext` from [Releases](https://github.com/mbastian71/fg-pf2e-character-fixes/releases/latest).
2. Put it into the `extensions` folder of your Fantasy Grounds data folder (Launcher › Settings › *Data Folder*).
3. Restart Fantasy Grounds and tick it when you load the campaign. Players get it automatically.

Nothing to build and nothing else to install.

## Use

1. Open the modules of the books your group uses (*Library › Modules*). Only open modules can be compared.
2. **Player:** type `/fix`. **GM:** `/fix Alice`, or `/fix` for the active character in the combat tracker.
3. Look at old and new values, tick, **Apply**.

- Nothing changes without **Apply**. Players see only their own character, and values you changed yourself are left alone.
- Did you type in a bonus by hand that the fix brings as an effect? Remove yours, or it counts twice. The window says so.
- Keep the extension as long as someone may want to use **Undo**.

**Early version:** the fixes were used for one character; updating outdated entries has only been tested outside Fantasy Grounds. Try it on a copy of
the character first.

## Check your own group for more errors (optional)

The extension knows the errors found so far. To look for others on your group's sheets, you need Python 3.11 or newer and git:

```sh
git clone https://github.com/mbastian71/fg-pf2e-character-fixes
cd fg-pf2e-character-fixes
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/pf2e-mcp-index                 # downloads the rules data once, about 400 MB
```

On Windows, use `py -m venv .venv` and `.venv\Scripts\` instead of `.venv/bin/`, in `.mcp.json` too.

1. Create a folder `exports/` here and save the characters in it (`/exportchar` in Fantasy Grounds, one file per character or all in one).
2. Check them. Each gets a report, `characters/<name>/report.md`:
   ```sh
   .venv/bin/python check.py exports/
   ```
3. Read the report, or open this folder in Claude Code and say: *Go through the report of Alice with me.* Fixes made by hand go into
   `characters/<name>/fixes.json`, see `FIXES.md`.
4. Build your own `dist/character-fixes.ext` and install it as above:
   ```sh
   .venv/bin/python build.py
   ```
   Add names (`build.py alice`) for only some characters. With Lua installed, Apply and Undo are tried on each sheet first.

`exports/` and `characters/` are personal data; git ignores them. To check the **whole character** (calculations, feats, requirements) and not only the
automation, ask Claude Code to *"audit Alice"*.

## More

[Details](docs/DETAILS.md): what "Outdated" and "Differs" mean, limits, how errors are found, tests.

## License

MIT, see `LICENSE`. Unofficial fan project, not affiliated with or endorsed by Paizo, SmiteWorks or Foundry. It contains no ruleset
code and no rules text from their products.
