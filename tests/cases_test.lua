-- Cases found in the review of 2026-12-29, through the window; and Apply and Undo of the permanent effects from every state a
-- sheet can be in. Usage: lua tests/cases_test.lua <unpacked extension> <file from windows.py>
SIM = { ext = arg[1], windows = arg[2] };
dofile("tests/fg_sim.lua");
local nFail = 0;
local function ok(b, s) if b then print("ok   " .. s) else nFail = nFail + 1; print("FAIL " .. s) end end
local function s(v) return { t = "string", v = v } end
local function n(v) return { t = "number", v = v } end
local function f(v) return { t = "formattedtext", v = v } end
local function rec(sName, t) t = t or {}; t.name = s(sName); t.source = t.source or s("Player Core"); return t end
local function list(...) local t = {}; for i, v in ipairs({ ... }) do t[string.format("id-%05d", i)] = v end return t end
local function eff(sLabel, nMod, sUnit) return { type = s("effect"), label = s(sLabel), durmod = n(nMod or 0), durunit = s(sUnit or "") } end
local function dmg(sDie, nDice, sType) local a = {}; for _ = 1, nDice do a[#a + 1] = sDie end
	return { type = s("damage"), damagelist = list({ dice = { t = "dice", v = a }, dicestat = s("sl"), statmult = n(1), type = s(sType) }) } end
local A = "charsheet.id-00001";
local function sheet(t) t.name, t.level, t.sf_enabled = s("Alice"), n(17), n(1); loadSheets({ ["id-00001"] = t }) end
local function V(p, d) return DB.getValue(DB.findNode(A), p, d) end
local function effects() local a = {}; for _, e in ipairs(DB.getChildList(A, "effects")) do local _, r = DB.getValue(e, "effectsourcelink", "", ""); a[#a + 1] = DB.getValue(e, "label", "") .. "/" .. DB.getValue(e, "isactive", 0) .. "/" .. (r or "") end table.sort(a); return table.concat(a, " # ") end
local function state() return dump(DB.findNode(A), { effects = true, sf_enabled = true, automation_applied = true }) .. effects() end
local function open() wOpen = nil; tSlash.fix(nil, Session.IsHost and "alice" or ""); return wOpen end
local function row(sName, sState) for _, w in ipairs(wOpen.list.getWindows()) do if w.name.getValue() == sName and (not sState or w.state.getValue() == sState) then return w end end end
local function only(...) for _, w in ipairs(wOpen.list.getWindows()) do w.setTicked(false) end for _, w in ipairs({ ... }) do w.setTicked(true) end end
local function press(b) wOpen["button_" .. b].onButtonPress(); return wOpen.status.getValue() end
-- An endless loop is a failure, not a hanging test.
local function limited(fn) local i = 0; debug.sethook(function() i = i + 1; if i > 500 then debug.sethook(); error("endless loop") end end, "", 100000); local b, e = pcall(fn); debug.sethook(); return b, e end
local function link(sList, sClass) return { t = "windowreference", v = sClass, v2 = A .. "." .. sList .. ".id-00001" } end

-- Permanent effects, every start state: text old, new (a corrected module) or somebody's own; effect there or not, on or off; bonus by hand or not
loadModules({});
local nStates, nBad, nApplied = 0, 0, 0;
for _, rFix in ipairs(FixesData.FIXES) do if rFix.kind == "char" then
	local aLabels = {}; if rFix.add then aLabels[1] = rFix.add end for _, r in ipairs(rFix.effects or {}) do for j = 1, 2 do if r[j] then aLabels[#aLabels + 1] = r[j] end end end
	for _, sText in ipairs({ rFix.automation[1], rFix.automation[2], "[HP 1]", "none" }) do for nMask = 0, 3 ^ #aLabels - 1 do for nMisc = 0, rFix.skills and 1 or 0 do
		nStates = nStates + 1;
		local aEffects, m = {}, nMask;
		for _, sLabel in ipairs(aLabels) do if m % 3 > 0 then aEffects[#aEffects + 1] = { name = s(rFix.name), label = s(sLabel), isactive = n(m % 3 - 1), effectsourcelink = link(rFix.list, "item") } end m = math.floor(m / 3) end
		local tSkills = {}; for i, r in ipairs(rFix.skills or {}) do tSkills["id-0000" .. i] = { label = s(r[1]), misc = n(nMisc * r[2]), total = n(20) } end
		local t = { skilllist = tSkills, effects = list((table.unpack or unpack)(aEffects)) };
		t[rFix.list] = list(rec(rFix.source[1], { carried = n(2) }));
		if sText ~= "none" then t[rFix.list]["id-00001"].automation = s(sText) end
		if rFix.bloodline then t.specialabilitylist = list(rec("Imperial (Bloodline)")) end
		sheet(t); local s0 = state(); open(); local w, sWhy = row(rFix.name), nil;
		if w and w.state.getValue() == "To fix" then
			nApplied = nApplied + 1; only(w); local b, e = limited(function() press("apply") end);
			if not b then sWhy = "Apply: " .. e else
				open(); w = row(rFix.name);
				local nHave, nWrong = 0, 0; for _, x in ipairs(DB.getChildList(A, "effects")) do local sL = DB.getValue(x, "label", ""); local bNew = sL == rFix.add; for _, r in ipairs(rFix.effects or {}) do bNew = bNew or sL == r[2] end nHave = nHave + (bNew and 1 or 0); nWrong = nWrong + (bNew and 0 or 1) end
				if not w or w.state.getValue() ~= "Fixed" then sWhy = "not Fixed afterwards" elseif nHave ~= 1 or nWrong ~= 0 then sWhy = "after Apply: " .. effects() end
				for _, r in ipairs(rFix.skills or {}) do for _, x in ipairs(DB.getChildList(A, "skilllist")) do if DB.getValue(x, "misc", 0) ~= 0 then sWhy = "bonus by hand still there" end end end
				if not sWhy then only(w); b, e = limited(function() press("undo") end); if not b then sWhy = "Undo: " .. e elseif state() ~= s0 then sWhy = "Undo differs:\n  " .. s0 .. "\n  " .. state() end end
			end
		elseif state() ~= s0 then sWhy = "changed without Apply" end
		if sWhy then nBad = nBad + 1; if nBad <= 3 then print(string.format("  %s, text %q, effects %d, by hand %d: %s", rFix.name, sText, nMask, nMisc, sWhy)) end end
	end end end
end end
ok(nBad == 0 and nApplied > 50, string.format("permanent effects: %d start states, %d applied and undone, %d wrong", nStates, nApplied, nBad));

-- Text already right (corrected module), bonus still entered by hand
sheet({ inventorylist = list(rec("Diplomat's Badge", { carried = n(2), automation = s("[EFFECT equip SKILL: +1 item, diplomacy]") })), skilllist = list({ label = s("Diplomacy"), misc = n(1), total = n(20) }),
	effects = list({ name = s("Diplomat's Badge"), label = s("SKILL: +1 item, diplomacy"), isactive = n(1), effectsourcelink = link("inventorylist", "item") }) });
open(); ok(row("Diplomat's Badge").state.getValue() == "To fix" and not row("Diplomat's Badge").isTicked(), "right text, but the bonus counts twice: To fix, optional");
press("all"); ok(not row("Diplomat's Badge").isTicked(), "Tick all leaves out optional fixes");
only(row("Diplomat's Badge")); press("apply"); ok(V("skilllist.id-00001.misc") == 0 and DB.getChildCount(A, "effects") == 1, "the bonus by hand goes, one effect stays");

-- Unidentified items
loadModules({ GM = { ["reference.magicitems"] = list(rec("Secret Ring", { level = n(3), actions = list(eff("Secret")) })) } });
local function secret() sheet({ inventorylist = list(rec("Secret Ring", { level = n(3), carried = n(2), isidentified = n(0) }), rec("Diplomat's Badge", { carried = n(2), isidentified = n(0) })), skilllist = list({ label = s("Diplomacy"), misc = n(1), total = n(20) }) }) end
secret(); open(); ok(row("Secret Ring") and row("Diplomat's Badge"), "the GM sees unidentified items");
Session.IsHost = false; sIdentity = "id-00001"; open(); press("more"); press("unchecked");
ok(not row("Secret Ring") and not row("Diplomat's Badge") and not string.find(wOpen.detail.getValue(), "Ring", 1, true), "a player doesn't");
Session.IsHost = true; sIdentity = nil;

-- Heightened Cast's hidden copy is named after its rank and shares the line
local BOLT = "spellset.id-00001.";
local function bolt() return { label = s("Wizard"), levels = { level1 = { spells = list(rec("Bolt", { actions = list(dmg("d4", 1, "fire")) })) } },
	hc_levels = { level3 = { spells = list(rec("Bolt (Rank 3)", { actions = list(dmg("d4", 1, "fire")) })) } } } end
loadModules({ Core = { ["reference.spells"] = list(rec("Bolt", { actions = list(dmg("d8", 1, "fire")) }), rec("Quiet", { actions = list(eff("Quiet")) })) } });
local function die(sPath) return DB.getValue(A, BOLT .. sPath .. ".spells.id-00001.actions.id-00001.damagelist.id-00001.dice")[1] end
sheet({ spellset = list(bolt()) }); local s0 = state(); open(); ok(row("Bolt", "Differs") and not row("Bolt (Rank 3)"), "one line for the spell and its copy");
only(row("Bolt")); press("apply"); ok(die("levels.level1") == "d8" and die("hc_levels.level3") == "d8", "both updated"); only(row("Bolt")); press("undo"); ok(state() == s0, "both undone");

-- Updated and corrected, then the text edited: Undo on either line asks
loadModules({ Core = { ["reference.spells"] = list(rec("Gravity Wave", { actions = list({ type = s("cast"), savetype = s("fortitude") }, dmg("d4", 6, "bludgeoning")), effects = f("<p>New</p>") })) } });
sheet({ spellset = list({ label = s("Wizard"), levels = { level4 = { spells = list(rec("(S) Gravity Wave", { effects = f("<p>Old</p>") })) } } }) }); s0 = state();
open(); only(row("(S) Gravity Wave")); press("apply"); DB.setValue(A, BOLT .. "levels.level4.spells.id-00001.effects", "formattedtext", "<p>New, and my note</p>");
only(row("Gravity Wave", "Fixed")); local sMsg = press("undo"); ok(string.find(sMsg, "You changed", 1, true) and string.find(V(BOLT .. "levels.level4.spells.id-00001.effects"), "my note", 1, true), "Undo of the correction asks before it drops a note");
press("undo"); ok(state() == s0, "... and then restores");

-- A script error in the ruleset halfway through
loadModules({ Core = { ["reference.feats"] = list(rec("Stance", { automation = s("[EFFECT char AC: 1 circumstance]") })) } });
local function stance(t) sheet({ featlist = list(rec("Stance", { automation = s("[EFFECT char AC: 2 circumstance]") })), effects = list(t or { name = s("Stance"), label = s("AC: 2 circumstance"), isactive = n(1), effectsourcelink = link("featlist", "item") }) }) end
stance(); s0 = state(); local fOld = AutomationManager.processAutomation; AutomationManager.processAutomation = function() error("ruleset") end
open(); only(row("Stance")); local b = pcall(press, "apply"); AutomationManager.processAutomation = fOld;
open(); ok(not b and row("Stance", "Updated") ~= nil or row("Stance").canTick(), "error halfway: the line stays"); only(row("Stance")); sMsg = press("undo"); if string.find(sMsg, "You changed", 1, true) then press("undo") end ok(state() == s0, "... and Undo restores the sheet: " .. sMsg);

-- The new effect switched off by the player; an old one that was set to "skip"
stance(); open(); only(row("Stance")); press("apply"); DB.setValue(DB.getChildList(A, "effects")[1], "isactive", "number", 0);
only(row("Stance")); ok(string.find(press("undo"), "You changed", 1, true), "effect switched off since: Undo asks");
stance({ name = s("Stance"), label = s("AC: 2 circumstance"), isactive = n(2), effectsourcelink = link("featlist", "item") }); s0 = state(); open(); only(row("Stance")); press("apply"); only(row("Stance")); press("undo"); ok(state() == s0, "\"skip\" comes back as \"skip\"");
-- The same effect made by hand
stance({ name = s("Mine"), label = s("AC: 1 circumstance"), isactive = n(1) }); open(); ok(string.find(row("Stance").getData().detail(), "not linked to this entry: AC: 1 circumstance", 1, true), "the same effect made by hand is named");

-- The GM's own correction differs from the known fix: nothing ticked, both offered, still mentioned afterwards
loadModules({ GM = { ["reference.spells"] = list(rec("Gravity Wave", { actions = list({ type = s("cast"), savetype = s("fortitude") }, dmg("d10", 5, "force")) })) } });
sheet({ spellset = list({ label = s("Wizard"), levels = { level4 = { spells = list(rec("Gravity Wave", { actions = list({ type = s("cast"), savetype = s("fortitude") }, dmg("d4", 6, "bludgeoning")) })) } } }) }); open();
ok(row("Gravity Wave", "To fix") and row("Gravity Wave", "Differs") and not row("Gravity Wave", "To fix").isTicked() and not row("Gravity Wave", "Differs").isTicked(), "module with other values than the fix: neither ticked");
only(row("Gravity Wave", "To fix")); press("apply"); ok(string.find(row("Gravity Wave", "Fixed").getData().detail(), "other values than this fix", 1, true), "Fixed: the details still say so");
print(nFail == 0 and "ALL OK" or nFail .. " FAILED"); os.exit(nFail == 0 and 0 or 1);
