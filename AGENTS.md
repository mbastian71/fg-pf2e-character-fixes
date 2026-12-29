# For AI assistants

This project finds wrong automation on Fantasy Grounds PF2e sheets and builds an extension that corrects it. Read `README.md` for the
steps, `docs/DETAILS.md` for limits and `FIXES.md` for the format. The user decides; you find, explain and prepare.

## Going through a character

1. Run `.venv/bin/python check.py <export or exports/>`. Ask for a current export if the file looks old.
2. Read `characters/<name>/report.md`. Confirm the automatic fixes: does the rules text agree with the numbers? Foundry can be wrong.
3. Work through **Spells to look at** and the **leads**. Look things up with the `pf2e-rules` MCP server (`get_many` for lists, `spell_damage`,
   `suggest_fg_automation`, `character`); in Claude Code its tools may be hidden until you search for them. Without the server, read
   `~/.cache/pf2e-mcp/pf2e.sqlite` or the Foundry files in `~/.cache/pf2e-mcp/foundry/packs/pf2e`.
4. Read the export itself for what the checker leaves out: effects of spells (value, bonus type, duration, target), scrolls and wands at their
   rank, items and feats with actions, permanent effects, bonuses typed into Misc.
5. Tell the user what you found: what is wrong, the right value, and the source. Separate errors from things that need a decision by the GM.
6. Write the agreed fixes into `characters/<name>/fixes.json`, run `build.py <name>`, and read `characters/<name>/preview.txt`.
7. An error that any character can have belongs in `fixes/known.json`. Offer that; don't do it unasked.

For a party: one character after the other, then one build with all of them.

## Rules

- Prefer the Remaster. If a sheet has an older spell or item, say so; the group may have allowed it.
- When sources disagree, say so. Paizo's errata: https://paizo.com/pathfinder/faq (the page blocks automated access; give the user the link).
- Archives of Nethys: answers in the server's cache are fine. Ask the user before contacting the website.
- Never copy text from paid modules into a fix, a note or a commit. Names, numbers and your own words are fine.
- Exports, reports and fix lists are personal data. Never commit `exports/` or `characters/`, and don't quote sheets elsewhere.
- Don't change values the player entered on purpose. If unsure, make the fix `optional`.

## How Fantasy Grounds behaves

- Bonuses of one type (item, status, circumstance) don't stack in effects. A number typed into Misc always adds. A bonus without a type
  stacks with everything.
- Perception rolls read `PERC:`, never `SKILL: … perception`. Effect tags are upper case.
- Heal lines ignore `dicemod`. Focus spells and cantrips count half the character level, rounded up, as their rank.
- Permanent effects count only while the character is in the combat tracker. `[EFFECT equip …]` counts while the item is worn.
- A spell or item on the sheet is a copy. Correcting the module doesn't change it, and adding it again brings the module's values back.
- `[strength …]` and the other attribute names are not automation keywords and stop the rest of the string.

## Code

- The extension must run in Lua 5.1 and 5.3 without `setmetatable`, `rawset` or `require`; tabs for indentation.
- `sf_*` (known errors) and `sr_*` (updates from the module) fields on the sheet hold what Undo needs. Don't rename them.
- `sheet_refresh.lua` compares with the loaded modules at run time. Never put module content into the repository; `tests/fgdb.py` output contains it.
- After changes, run `tests/run.sh`.
