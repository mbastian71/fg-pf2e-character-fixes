# Format of fixes.json

A list of fixes. `build.py` checks them, merges fixes for the same spell from several characters, and stops with a message if
something is wrong. A fix only touches values that are exactly the known wrong ones.

## Spells, items, feats

| Key | Meaning |
|---|---|
| `name` | Name on the sheet. Player tags and anything in brackets at the end are ignored: `(S) Fireball (Rank 6)` is `Fireball` |
| `note` | One sentence for the player: what was wrong |
| `lines` | Damage or healing lines: `{"list": "damagelist" or "heallist", "old": LINE, "new": LINE or false, "add": LINE}`. `false` removes the line, `add` adds a second one |
| `labels` | Text in effect labels: `[["old text", "new text"]]` |
| `save` | Adds a missing save: `fortitude`, `reflex` or `will` |
| `half` | Turns on "half on success" for casts with this save |
| `fields` | Other values of effects: `[{"field": "durunit", "type": "string", "old": "", "new": "minute"}]`. Optional: `"unit"` (only effects with this duration unit), `"result": true` (only effects tied to a check result) |
| `duration` | Duration of effects, number and unit together: `{"old": [10, "minute"], "new": [1, "hour"]}`. Units: `minute`, `hour`, `day`, empty for rounds. `[0, ""]` is no limit. `old` can be a list: `[[1, ""], [2, ""]]` |
| `heal` | A healing spell that rolls damage: `{"old": LINE, "new": LINE, "add": LINE}` |
| `actions` | Actions for an item that has none, for example `[{"type": "effect", "order": 1, "label": "VISION: darkvision", "durmod": 10, "durunit": "minute", "targeting": "self"}]` |
| `names` | More names it goes by, such as the scroll |
| `records` | `true`: also items, feats and activities, not only spells |
| `rank` | Only actions of this spell rank (scrolls and wands) |
| `minrank`, `maxrank`, `minlevel`, `maxlevel` | Only entries listed at these ranks, or only at these character levels. One name can have several fixes if their ranges don't overlap |
| `exact` | `true`: only the full names in `names`, brackets included |

`LINE` always has all seven values:

```json
{"dice": "2d6", "dicestat": "sl", "dicemod": -1, "bonus": 0, "stat": "", "statmult": 1, "type": "fire"}
```

The roll is dice × `dicestat`, plus `dicemod` extra dice, plus `bonus`, plus `statmult` × `stat`. `dicestat` and `stat` can be `sl` (rank),
`oddsl` (rank ÷ 2, rounded up), `evensl` (rank ÷ 2, rounded down), `cl`, `halfcl` and `oddcl` (the same with the character level) or empty.
Fantasy Grounds ignores `dicemod` on heal lines; use `add` there.

## Permanent effects of items and class features

```json
{"name": "Boots of Example", "kind": "char", "list": "inventorylist", "equipped": true, "source": ["boots of example"],
 "automation": ["", "[EFFECT equip SKILL: +1 item, stealth]"], "add": "SKILL: +1 item, stealth",
 "skills": [["Stealth", 1]], "optional": true, "note": "Entered by hand, the +1 stacked with other item bonuses."}
```

| Key | Meaning |
|---|---|
| `list` | `inventorylist` or `specialabilitylist` |
| `source` | Names of the item or feature on the sheet, in lower case |
| `automation` | Its automation text, old and new. The old one must match exactly |
| `add` | The effect the character gets |
| `effects` | Existing effects to change: `[["old", "new"], ["old", false]]` |
| `skills` | Bonuses entered by hand in the skill's Misc that the effect replaces |
| `equipped` | Only while worn |
| `speed` | `true` if the effect changes the Speed |
| `optional` | Not ticked by default |
| `bloodline` | Only for sorcerers with the Imperial bloodline |

Permanent effects count only while the character is in the combat tracker.
