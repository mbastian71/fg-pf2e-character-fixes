-- The whole extension through its window: made-up sheets and modules, real window scripts.
-- Usage: lua tests/window_test.lua <unpacked extension> <file from windows.py>
SIM = { ext = arg[1], windows = arg[2] };
dofile("tests/fg_sim.lua");
local nFail = 0;
local function ok(b, s) if b then print("ok   " .. s) else nFail = nFail + 1; print("FAIL " .. s) end end
local function s(v) return { t = "string", v = v } end
local function n(v) return { t = "number", v = v } end
local function f(v) return { t = "formattedtext", v = v } end
local function rec(sName, t) t = t or {}; t.name = s(sName); t.source = t.source or s("Player Core"); return t end
local function list(...) local t = {}; for i, v in ipairs({ ... }) do t[string.format("id-%05d", i)] = v end return t end
local function eff(sLabel) return { type = s("effect"), label = s(sLabel) } end
local function dmg(sDie, nDice, sType) local a = {}; for _ = 1, nDice do a[#a + 1] = sDie end
	return { type = s("damage"), damagelist = list({ dice = { t = "dice", v = a }, dicestat = s("sl"), statmult = n(1), type = s(sType) }) } end
local WAVE = { type = s("cast"), savetype = s("fortitude") };

loadModules({ Core = {
	["reference.spells"] = list(rec("Bolt", { actions = list(eff("Shocked")), effects = f("<p>New</p>") }), rec("Ray", { actions = list(dmg("d8", 1, "cold")) }),
		rec("Gravity Wave", { actions = list(WAVE, dmg("d4", 6, "bludgeoning")) }), rec("Words", { effects = f("<p>New words</p>") }), rec("Own", {}), rec("Zip", { actions = list(eff("Fast")), effects = f("<p>Z</p>") })),
	["reference.feats"] = list(rec("Stance", { automation = s("[EFFECT char AC: 1 circumstance]"), actions = list(eff("Stance")) }), rec("Tough", { automation = s("[HP 1]") }), rec("Boots of Bounding", {})),
	["reference.magicitems"] = list(rec("Bands", { level = n(9), bulk = s("L"), description = f("<p>B</p>"), automation = s("[EFFECT equip SAVE: 2 item][EFFECT equip AC: 2 item]") }),
		rec("Ring", { level = n(3), automation = s("[EFFECT equip SKILL: 1 item, stealth]") })),
} });
local A = "charsheet.id-00001";
local function reset(t) t = t or {};
	loadSheets({ ["id-00001"] = { name = s("Alice"), level = n(17), sf_enabled = t.enabled or n(1),
		spellset = list({ label = s("Wizard"), levels = {
			level1 = { spells = list(rec("Bolt", { effects = f("<p>Old</p>"), prepared = n(2) }), rec("Ray", { actions = list(dmg("d6", 1, "cold")) }), rec("Words", { effects = f("<p>Old words</p>") }), rec("Own", { effects = f("<p>x</p>") }), rec("Zip", { effects = f("<p>Z</p>") })) },
			level4 = { spells = list(rec("(S) Gravity Wave", {})) } },
			hc_levels = { level1 = { spells = list(rec("Bolt", { effects = f("<p>Old</p>"), prepared = n(2) })) } } }),
		featlist = list(rec("Stance", { automation = s("[EFFECT char AC: 2 circumstance]"), automation_applied = s("="), actions = list(eff("Old stance")) }), rec("Tough")),
		inventorylist = list(rec("Bands", { level = n(12), bulk = s("1"), description = f("<p>B</p>"), carried = n(2), count = n(1) }), rec("Ring", { level = n(3), carried = n(1) })),
		activityset = list({ sections = list({ activities = list(rec("Stance", { recordtype = s("feat"), actions = list(eff("Old stance")) })) }) }),
		effects = list({ name = s("Stance"), label = s("AC: 2 circumstance"), isactive = n(0), effectsourcelink = { t = "windowreference", v = "referencefeat", v2 = A .. ".featlist.id-00001" } }, { name = s("Mine"), label = s("ATK: 1"), isactive = n(1) }) } });
end
local function V(p, d) return DB.getValue(DB.findNode(A), p, d) end
-- Effects return as new nodes, so they are compared by content.
local function state() local a = {}; for _, e in ipairs(DB.getChildList(A, "effects")) do local c, r = DB.getValue(e, "effectsourcelink", "", ""); a[#a + 1] = table.concat({ DB.getValue(e, "name", ""), DB.getValue(e, "label", ""), DB.getValue(e, "isactive", 0), r }, "/") end
	table.sort(a); return dump(DB.findNode(A), { effects = true, sf_enabled = true }) .. table.concat(a, "#") end
local function effects() local a = {}; for _, e in ipairs(DB.getChildList(A, "effects")) do a[#a + 1] = DB.getValue(e, "label", "") end table.sort(a); return table.concat(a, " # ") end
local function open() wOpen = nil; tSlash.fix(nil, "alice"); return wOpen end
local function row(sName, sState) for _, w in ipairs(wOpen.list.getWindows()) do if w.name.getValue() == sName and (not sState or w.state.getValue() == sState) then return w end end end
local function only(...) for _, w in ipairs(wOpen.list.getWindows()) do w.setTicked(false) end for _, w in ipairs({ ... }) do w.setTicked(true) end end
local function press(b) wOpen["button_" .. b].onButtonPress(); return wOpen.status.getValue() end
local W1 = "spellset.id-00001.levels.level1.spells.";

reset(); local s0 = state(); local nBefore = writes(); open();
ok(wOpen and writes() == nBefore, "opening the window writes nothing: " .. wOpen.status.getValue());
ok(row("Zip").state.getValue() == "Outdated" and row("Zip").isTicked(), "only the actions are missing: Outdated, ticked");
ok(row("Bolt").state.getValue() == "Outdated" and row("Bolt").copies.getValue() == "1", "hidden copy not counted");
ok(not row("Bolt").isTicked() and row("Bolt").canTick() and string.find(row("Bolt").getData().detail(), "Notes you wrote", 1, true), "its text would be replaced too: not ticked, and it says why");
ok(row("Ray").state.getValue() == "Differs" and row("Ray").canTick() and not row("Ray").isTicked(), "Differs: can be ticked, isn't");
ok(row("Bands").canTick() and not row("Bands").isTicked() and string.find(row("Bands").getData().detail(), "counts twice", 1, true), "new permanent effect: not ticked, with a warning");
ok(row("Tough").state.getValue() == "Outdated" and not row("Tough").canTick() and string.find(row("Tough").getData().detail(), "add it again", 1, true), "other automation is only reported");
ok(not row("Words") and not row("Own"), "text only: not in the short list");
press("all"); ok(row("Zip").isTicked() == false, "everything safe was ticked: Tick all unticks"); press("all");
ok(row("Zip").isTicked() and not row("Bolt").isTicked() and not row("Ray").isTicked() and not row("Bands").isTicked(), "Tick all leaves out what should be compared first");
press("more"); ok(row("Words") and row("Words").canTick() and not row("Words").isTicked(), "Show all: text only"); press("more"); ok(not row("Words"), "... and back");
press("unchecked"); ok(string.find(wOpen.detail.getValue(), "entries:", 1, true), "Not checked");

only(row("Bolt")); local sMsg = press("apply");
ok(V(W1 .. "id-00001.effects") == "<p>New</p>" and V(W1 .. "id-00001.prepared") == 2 and DB.getChildCount(A, W1 .. "id-00001.actions") == 1, "Bolt: actions and text new, prepared kept: " .. sMsg);
ok(DB.getChildCount(A, "spellset.id-00001.hc_levels.level1.spells.id-00001.actions") == 1, "the Heightened Cast copy too");
ok(row("Bolt").state.getValue() == "Updated", "then: Updated"); only(row("Bolt")); sMsg = press("undo"); ok(state() == s0, "Undo restores the sheet exactly: " .. sMsg);

-- The module's version has a known error: corrected in the same step, one Undo
ok(row("(S) Gravity Wave").state.getValue() == "Outdated", "Gravity Wave without actions");
only(row("(S) Gravity Wave")); sMsg = press("apply");
local L4 = "spellset.id-00001.levels.level4.spells.id-00001";
local function dice() for _, a in ipairs(DB.getChildList(A, L4 .. ".actions")) do for _, l in ipairs(DB.getChildList(a, "damagelist")) do return #DB.getValue(l, "dice") end end end
ok(dice() == 2 and string.find(sMsg, "1 copy with a known error corrected", 1, true), "updated and corrected at once: " .. sMsg);
ok(row("Gravity Wave", "Fixed") and row("(S) Gravity Wave", "Updated"), "both lines say so");
only(row("Gravity Wave", "Fixed")); sMsg = press("undo"); ok(state() == s0, "Undo of the correction takes back both: " .. sMsg);
only(row("(S) Gravity Wave")); press("apply"); only(row("(S) Gravity Wave", "Updated")); press("undo"); ok(state() == s0, "Undo of the update too");
only(row("(S) Gravity Wave")); press("apply"); only(row("Gravity Wave", "Fixed"), row("(S) Gravity Wave", "Updated")); press("undo"); ok(state() == s0, "... and with both ticked");

-- Permanent effects
only(row("Stance"), row("Bands"), row("Ring")); sMsg = press("apply");
ok(effects() == "AC: 1 circumstance # AC: 2 item # ATK: 1 # SAVE: 2 item", "effects replaced, only worn items, others kept: " .. effects());
ok(V("inventorylist.id-00001.bulk") == "1" and V("inventorylist.id-00001.level") == 12, "level and Bulk of the item stay");
ok(DB.getValue(DB.getChildList(A, "activityset.id-00001.sections.id-00001.activities.id-00001.actions")[1], "label") == "Stance", "the copy on the Actions tab too");
only(row("Stance"), row("Bands"), row("Ring")); press("undo"); ok(state() == s0, "Undo: old effects back, switched off as before");
for _, e in ipairs(DB.getChildList(A, "effects")) do if DB.getValue(e, "name", "") == "Stance" then DB.setValue(e, "effectsourcelink", "windowreference", "referencefeat", "....featlist.id-00001") end end
only(row("Stance")); press("apply"); ok(effects() == "AC: 1 circumstance # ATK: 1", "an imported character's effect is found: " .. effects()); only(row("Stance")); press("undo"); ok(state() == s0, "... and comes back");
only(row("Bands")); press("apply"); DB.setValue(A, "inventorylist.id-00001.carried", "number", 1); only(row("Bands")); press("undo"); DB.setValue(A, "inventorylist.id-00001.carried", "number", 2);
ok(state() == s0, "taken off in between: Undo works too");

-- Changed since
only(row("Ray")); press("apply"); DB.setValue(DB.getChildList(A, W1 .. "id-00002.actions")[1], "label", "string", "mine");
open(); only(row("Ray")); sMsg = press("undo"); ok(string.find(sMsg, "You changed Ray", 1, true) and state() ~= s0, "changed since: asks first"); sMsg = press("undo"); ok(state() == s0, "second press: " .. sMsg);

-- The module changes again
only(row("Ray")); press("apply"); DB.findNode("reference.spells.id-00002@Core").k.actions.k["id-00001"].k.damagelist.k["id-00001"].k.type.v = "fire";
open(); ok(row("Ray").state.getValue() == "Differs", "a further module update is listed again"); only(row("Ray")); press("apply"); ok(row("Ray").state.getValue() == "Updated", "... and applied");
only(row("Ray")); press("undo"); ok(state() == s0, "Undo leads back to the first state");
only(row("Ray")); press("apply"); loadModules({}); open(); ok(row("Ray").state.getValue() == "Updated", "modules closed: can still be undone"); only(row("Ray")); press("undo"); ok(state() == s0, "... and is");

-- Rights and opt-in
reset({ enabled = n(0) }); ok(not open() and string.find(aChat[#aChat], "^Character Fixes: off for Alice"), "switched off: no window");
reset(); open(); bOwner = false; Session.IsHost = false; nBefore = writes(); ok(string.find(press("apply"), "not your character", 1, true) and writes() == nBefore, "somebody else's character: refused");
print(nFail == 0 and "ALL OK" or nFail .. " FAILED"); os.exit(nFail == 0 and 0 or 1);
