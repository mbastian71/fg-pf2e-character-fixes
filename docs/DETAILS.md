# Character Fixes: details

Installing and using it: see the [README](../README.md).

## What the states in the window mean

Open the modules of the books your group uses first (*Library › Modules*); only loaded modules can be compared.

| State | Means | Ticked |
|---|---|---|
| **To fix** | A known error | yes |
| **Outdated** | The module has actions or automation that the copy lacks | only if it lacks nothing but actions; if the rules text differs too, no, because notes you wrote into it would be replaced |
| **Differs** | Both have some, but not the same: a module update, or somebody's own correction. Compare first | no |
| **Other book** | Another loaded book has an entry of this name, the one it names isn't loaded. Only reported | |

- An update changes actions, rules text and permanent effects. Name, notes, count, prepared spells, and an item's level, Bulk, traits, damage and AC stay.
- **If the module's version has a known error, it is corrected in the same step.** One Undo takes back both.
- If you entered a bonus by hand and the update brings it as an effect, remove yours, or it counts twice. The window says so.
- Other automation (Diehard's dying value, granted feats, choices) can't be taken back reliably, so it is only reported: remove the entry and add it again.
- **If your GM changed the library** (for example with the [Patch Builder](https://github.com/mbastian71/fg-pf2e-patch-builder)), `/fix` brings those
  values to the sheet. If they differ from a known fix for the same spell, neither line is ticked and you choose.
- *Show all* also lists your own values and differing rules text; *Not checked* what couldn't be compared, and why.

## Limits

- Fantasy Grounds doesn't record who changed an entry. Entries are found by name, so renamed ones are not compared.
- Players may not see modules that are only for the GM, such as GM Core. The GM can run `/fix Alice` for those entries.
- Items the GM left unidentified are not listed for the player.
- Some fixes depend on the rank (Invisibility from rank 4 on). With Heightened Cast they correct the copy of that day; after a rest, a new copy needs `/fix` again.
- Foundry is community data, and it can be wrong too. Look at the automatic fixes once.
- Spells that roll differently per number of actions or per result are only reported, never fixed automatically.
- Not compared automatically: persistent and splash damage, durations and targets of effects, and whether a character was built
  correctly.
- Characters are matched by what is on the sheet, not by name: two characters with the same wrong spell get the same fix.

## How errors are found

- `check.py` compares every spell with the public [Foundry PF2e data](https://github.com/foundryvtt/pf2e): dice at every rank,
  saves, conditions. What it is sure of becomes a fix; the rest goes into a report.
- **An AI assistant such as Claude Code** can work through that report with you: spell effects, items, feats, numbers entered by
  hand. It uses the [pf2e-mcp](https://github.com/mbastian71/pf2e-mcp) rules server, which setup installs. `AGENTS.md` tells it how.
- `fixes/known.json` holds errors found so far. They are always included and only show up on sheets that have them.

## Tests

`tests/run.sh` (needs Lua). `tests/fg_sim.lua` stands in for Fantasy Grounds, with the real window scripts. It uses made-up characters and a small made-up index.
