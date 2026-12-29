-- Plain-Lua check of the extension with a stub database.
-- Usage: lua tests/runtime_test.lua <scripts dir>/ [sheet.lua]
-- With sheet.lua (from check.py): lists what would be fixed on that sheet and checks Apply and Undo on it.
local DIR = arg[1];
local nFail = 0;
local function check(b, s) if b then print("ok   " .. s) else nFail = nFail + 1; print("FAIL " .. s) end end

-- Stub DB: { name, parent, kids = {}, value }
local root = { name = "", kids = {} };
local nWrites, nId = 0, 0;
local function child(n, s) local c = { name = s, kids = {}, parent = n }; n.kids[s] = c; return c end
local function walk(n, p, bCreate)
	if type(n) == "string" then n, p = root, n .. (p and ("." .. p) or "") end
	for s in string.gmatch(p or "", "[^%.]+") do
		if not n then return nil end
		n = n.kids[s] or (bCreate and child(n, s)) or nil;
	end
	return n;
end
local function clone(a, b) b.value = a.value; for k, c in pairs(a.kids) do clone(c, b.kids[k] or child(b, k)) end end
DB = {
	findNode = function(p) return walk(p) end,
	getChild = function(n, p) return walk(n, p) end,
	getParent = function(n) return n.parent end,
	getName = function(n) return n.name end,
	getPath = function(n) local s = n.name; n = n.parent; while n and n.name ~= "" do s = n.name .. "." .. s; n = n.parent end return s end,
	getValue = function(n, p, d) local c = walk(n, p); if c and c.value ~= nil then return c.value end return d end,
	getChildList = function(n, p) n = walk(n, p); local a = {}; for _, c in pairs(n and n.kids or {}) do table.insert(a, c) end
		table.sort(a, function(x, y) return x.name < y.name end); return a end,
	setValue = function(n, p, t, v) nWrites = nWrites + 1; walk(n, p, true).value = v end,
	createChild = function(n, s) nWrites = nWrites + 1; if not s then nId = nId + 1; s = "id-n" .. nId end return n.kids[s] or child(n, s) end,
	deleteChild = function(n, s) nWrites = nWrites + 1; n.kids[s] = nil end,
	deleteChildren = function(n, s) nWrites = nWrites + 1; local c = walk(n, s); if c then c.kids = {} end end,
	deleteNode = function(n) nWrites = nWrites + 1; n.parent.kids[n.name] = nil end,
	copyNode = function(a, b) nWrites = nWrites + 1; clone(a, b) end,
	getChildCount = function(n, p) local i = 0; for _ in pairs((walk(n, p) or { kids = {} }).kids) do i = i + 1 end return i end,
	isOwner = function() return true end,
};
-- As CharManager.addPermanentEffect: name, label and link; no duplicates.
CharManager = { addPermanentEffect = function(c, src, s)
	local n = DB.createChild(DB.createChild(c, "effects"));
	DB.setValue(n, "name", "string", DB.getValue(src, "name", "")); DB.setValue(n, "label", "string", s);
end };
local aSys = {};
ChatManager = { SystemMessage = function(s) table.insert(aSys, s) end };
Session = { IsHost = false };
local sIdentity = "a";
User = { getCurrentIdentity = function() return sIdentity end };
CombatManager = { getActiveCT = function() return nil end };
ActorManager = {};
local sOpened = nil;
Interface = { openWindow = function() return { setCharacter = function(s) sOpened = s end } end };
local fSlash;
Comm = { registerSlashHandler = function(_, f) fSlash = f end };

setmetatable, getmetatable, rawset, rawget, require, io_, debug = nil, nil, nil, nil, nil, nil, nil; -- FG scripts lack these
dofile(DIR .. "fixes_data.lua");
FixesData = { FIXES = FIXES };
dofile(DIR .. "spell_fixes.lua");
onInit();

local function dump(n, s) s = s or ""; local a = {}; for k in pairs(n.kids) do table.insert(a, k) end table.sort(a);
	local v = n.value; if type(v) == "table" then v = table.concat(v, "+") end
	s = n.name .. "=" .. tostring(v) .. "{"; for _, k in ipairs(a) do s = s .. dump(n.kids[k]) end return s .. "}" end
local function rowOf(nodeChar, sName) for _, r in ipairs(getRows(nodeChar)) do if r.name == sName then return r end end end

if arg[2] then
	local tSheet = dofile(arg[2]);
	local function load(n, t) for k, v in pairs(t) do local c = child(n, k); if type(v) == "table" and not v._dice then load(c, v) else c.value = (type(v) == "table") and v._dice or v end end end
	load(child(child(root, "charsheet"), "a"), tSheet);
	local nodeChar = walk("charsheet.a");
	nodeChar.kids.sf_enabled = nil;
	setEnabled(nodeChar, true);
	-- Fixes applied before the export: shown as they are, then taken back, so that the check starts from the original values.
	local tDone = {};
	for _, r in ipairs(getRows(nodeChar)) do if r.fixed > 0 then tDone[r.name] = true; print("\n[" .. STATE_TEXT[r.state] .. "] " .. rowDetail(r)); end end
	if next(tDone) then print("\nFixed before the export: " .. undoFixes(nodeChar, tDone, true)) end
	-- A deleted effect comes back as a new node, so effects are compared as a set of labels.
	local function effects() local a = {}; for _, e in ipairs(DB.getChildList(nodeChar, "effects")) do table.insert(a, DB.getValue(e, "label", "")) end table.sort(a); return table.concat(a, "|") end
	local function dumpAll() local e = nodeChar.kids.effects; nodeChar.kids.effects = nil; local r = dump(nodeChar); nodeChar.kids.effects = e; return r .. effects() end
	local sBefore, tAll = dumpAll(), {};
	for _, r in ipairs(getRows(nodeChar)) do tAll[r.name] = true; print("\n[" .. STATE_TEXT[r.state] .. "] " .. rowDetail(r)); end
	print("\n" .. applyFixes(nodeChar, tAll));
	print("effects: " .. effects());
	for _, k in ipairs(DB.getChildList(nodeChar, "skilllist")) do if DB.getValue(k, "misc", 0) ~= 0 then print("skill misc: " .. DB.getValue(k, "label", "") .. " " .. DB.getValue(k, "misc", 0) .. " total " .. DB.getValue(k, "total", 0)) end end
	for _, r in ipairs(getRows(nodeChar)) do check(r.wrong == 0, r.name .. " after apply: " .. r.state) end
	print(undoFixes(nodeChar, tAll));
	check(dumpAll() == sBefore, "undo restores the sheet exactly");
	print(nFail == 0 and "ALL OK" or (nFail .. " FAILED"));
	return;
end

local A = "charsheet.a";
local function set(p, v) walk(p, nil, true).value = v end
local function spell(sPath, sName, aActions)
	set(sPath .. ".name", sName);
	for i, t in ipairs(aActions) do
		local p = sPath .. ".actions.id-" .. i;
		for k, v in pairs(t) do
			if k == "damagelist" or k == "heallist" then
				for j, l in ipairs(v) do for f, x in pairs(l) do set(p .. "." .. k .. ".id-" .. j .. "." .. f, x) end end
			else set(p .. "." .. k, v) end
		end
	end
end
local function d(n, s) local a = {}; for _ = 1, n do table.insert(a, s) end return a end
local function lines(p) local a = {}; for _, x in ipairs(DB.getChildList(p, "actions")) do for _, k in ipairs({ "damagelist", "heallist" }) do
	for _, l in ipairs(DB.getChildList(x, k)) do table.insert(a, table.concat(DB.getValue(l, "dice", {}), "") .. "/" .. DB.getValue(l, "dicestat", "") .. "/" .. DB.getValue(l, "dicemod", 0)
		.. "/" .. DB.getValue(l, "bonus", 0) .. "/" .. DB.getValue(l, "stat", "") .. "/" .. DB.getValue(l, "statmult", 1)) end end end return table.concat(a, " ") end

set(A .. ".name", "Ann");
local S, W = A .. ".spellset.id-1", A .. ".spellset.id-2";
set(S .. ".label", "Sorcerer"); set(W .. ".label", "Wizard");
local function wave() return { { type = "cast", savetype = "fortitude" }, { type = "damage", damagelist = { { dice = d(6, "d4"), dicestat = "sl", statmult = 1, type = "bludgeoning" } } },
	{ type = "effect", label = "Gravity Wave; Prone" } } end
local G1, G2, G3 = S .. ".levels.level4.spells.id-1", W .. ".levels.level3.spells.id-1", S .. ".hc_levels.level6.spells.id-1";
spell(G1, "*(S) (B) Gravity Wave *", wave()); spell(G2, " Gravity Wave", wave()); spell(G3, "Gravity Wave (Rank 6)", wave());
local MF = S .. ".levels.level5.spells.id-1";
spell(MF, "Instant Minefield", { { type = "damage", damagelist = { { dice = d(1, "d6"), dicestat = "sl", dicemod = -2, type = "fire" }, { dice = d(1, "d6"), dicestat = "sl", dicemod = -2, type = "piercing" } } } });
local BE, BW = S .. ".levels.level1.spells.id-1", W .. ".levels.level1.spells.id-1";
spell(BE, "Befuddle", { { type = "cast", savetype = "will" }, { type = "effect", label = "Clumsy: 1; Stupified: 1" }, { type = "effect", label = "Clumsy: 3; Stupified: 3; Confused" } });
spell(BW, "Befuddle", {});
local IC = W .. ".levels.level2.spells.id-1";
spell(IC, "Illusory Creature", { { type = "damage", damagelist = { { dice = d(2, "d4"), type = "mental, nonlethal" }, { dice = d(1, "d4"), type = "mental, nonlethal" } } } });
local BL = S .. ".levels.level5.spells.id-2";
spell(BL, "Breath of Life", { { type = "heal", heallist = { { dice = d(5, "d8") } } } });
local IM = S .. ".levels.level9.spells.id-1";
spell(IM, "Implosion", { { type = "damage", damagelist = { { bonus = 75 } } } });
local RM = S .. ".levels.level4.spells.id-2"; spell(RM, "Rewrite Memory", {});
local WI = W .. ".levels.level5.spells.id-1";
spell(WI, "Wall of Ice", { { type = "damage", damagelist = { { dice = d(4, "d6"), type = "cold" } } } });
spell(S .. ".levels.level3.spells.id-1", "Fireball", { { type = "damage", damagelist = { { dice = d(2, "d6"), dicestat = "sl", type = "fire" } } } });
local nodeChar = walk(A);

-- opt-in
nWrites = 0;
check(#getRows(nodeChar) == 8 and nWrites == 0, "8 spells listed, nothing written by listing");
check(string.find(applyFixes(nodeChar, { ["Gravity Wave"] = true }), "^Off for Ann") and nWrites == 0, "not switched on: apply refused");
fSlash("fix", "off"); fSlash("fix", "");
check(sOpened == nil and DB.getValue(nodeChar, "sf_enabled") == 0, "after /fix off: /fix opens nothing: " .. aSys[#aSys]);
nodeChar.kids.sf_enabled = nil;
fSlash("fix", "");
check(sOpened == A and DB.getValue(nodeChar, "sf_enabled") == 1, "/fix on a character that never chose: on, window open");
sIdentity = ""; fSlash("fix", "on"); check(string.find(aSys[#aSys], "select your character") ~= nil, "no identity: " .. aSys[#aSys]); sIdentity = "a";

-- states
local sBefore = dump(nodeChar);
local r = rowOf(nodeChar, "Gravity Wave");
check(r.state == "wrong" and r.wrong == 3 and r.shown == 2, "Gravity Wave: 3 entries, 2 on the sheet, tags and (Rank 6) ignored");
check(rowOf(nodeChar, "Instant Minefield").state == "right", "Instant Minefield fixed by hand: already right");
check(rowOf(nodeChar, "Wall of Ice").state == "custom", "Wall of Ice with own dice: customised");
check(rowOf(nodeChar, "Befuddle").state == "wrong" and rowOf(nodeChar, "Befuddle").wrong == 1, "Befuddle: the copy without actions is not fixable");
print(rowDetail(rowOf(nodeChar, "Befuddle"))); print(rowDetail(rowOf(nodeChar, "Implosion"))); print(rowDetail(rowOf(nodeChar, "Breath of Life")));

-- apply
local sMine, sWall = dump(walk(MF)), dump(walk(WI));
local tAll = {}; for _, x in ipairs(getRows(nodeChar)) do tAll[x.name] = true end
DB.isOwner = function() return false end;
nWrites = 0; check(string.find(applyFixes(nodeChar, tAll), "not your character") and nWrites == 0, "someone else's character: refused");
DB.isOwner = function() return true end;
print(applyFixes(nodeChar, { ["Gravity Wave"] = true }));
check(lines(G1) == "d4d4/sl/0/0//1" and lines(G2) == lines(G1) and lines(G3) == lines(G1), "all three Gravity Waves 2d4 x SL");
check(string.find(DB.getValue(walk(BE), "actions.id-2.label"), "Stupified") ~= nil, "unticked spells untouched");
print(applyFixes(nodeChar, tAll));
check(dump(walk(MF)) == sMine and dump(walk(WI)) == sWall, "already right and customised spells untouched");
check(DB.getValue(walk(BE), "actions.id-3.label") == "Clumsy: 3; Stupefied: 3; Confused", "Befuddle labels");
check(lines(IC) == "d4/sl/1/0//1", "Illusory Creature: one line: " .. lines(IC));
check(lines(BL) == "d8d8//0/0//1 d8/oddsl/0/0//1", "Breath of Life: two lines: " .. lines(BL));
check(lines(IM) == "//0/-15/sl/10", "Implosion 10 x SL - 15: " .. lines(IM));
check(DB.getValue(DB.getChildList(walk(RM), "actions")[1], "savetype") == "will", "Rewrite Memory gets a Will save");
nWrites = 0; check(string.find(applyFixes(nodeChar, tAll), "^Nothing to apply") and nWrites == 0, "second apply does nothing");
for _, x in ipairs(getRows(nodeChar)) do check(x.state ~= "wrong", x.name .. ": " .. x.state) end

-- undo
walk(G1 .. ".actions.id-2.damagelist.id-1.bonus", nil, true).value = 5;
local s, bAsk = undoFixes(nodeChar, tAll, false);
check(bAsk and string.find(s, "Gravity Wave") and lines(G2) == "d4d4/sl/0/0//1", "edited after the fix: asks first, nothing undone: " .. s);
fSlash("fix", "off"); check(lines(G2) == "d4d4/sl/0/0//1", "/fix off keeps the fixes"); check(string.find(undoFixes(nodeChar, tAll, true), "^Off"), "off: no undo"); fSlash("fix", "on");
s, bAsk = undoFixes(nodeChar, tAll, true);
check(not bAsk and dump(nodeChar) == sBefore, "forced undo restores everything exactly: " .. s);
check(string.find((undoFixes(nodeChar, tAll, false)), "^Nothing to undo") ~= nil, "second undo does nothing");

-- items, feats, permanent effects
local B = "charsheet.b"; set(B .. ".name", "Bob"); set(B .. ".sf_enabled", 1); local nodeB = walk(B);
local function rec(p, sName, t) set(p .. ".name", sName); for k, v in pairs(t) do set(p .. "." .. k, v) end end
local function act(p) return DB.getValue(walk(p), "actions.id-1.label") end
local SC, SC5, ACT = B .. ".inventorylist.id-1", B .. ".inventorylist.id-2", B .. ".activityset.id-1.sections.id-1.activities.id-1";
local MARCH = "ATK: 1 status; SAVE: 1 status, fortitude; +1 Will vs. mental effects";
for p, n in pairs({ [SC] = 7, [SC5] = 5, [ACT] = 7 }) do rec(p, "Scroll of Girzanje's March (" .. n .. "th Rank)", { ["actions.id-1.type"] = "effect", ["actions.id-1.spellrank"] = n, ["actions.id-1.label"] = MARCH }) end
rec(B .. ".inventorylist.id-3", "Wand of Tailwind (2nd Rank)", { ["actions.id-1.type"] = "effect", ["actions.id-1.spellrank"] = 2, ["actions.id-1.durmod"] = 1, ["actions.id-1.durunit"] = "hour", ["actions.id-1.label"] = "x" });
rec(B .. ".inventorylist.id-4", "Boots of Bounding - greater boots of bounding", { carried = 1 });
rec(B .. ".inventorylist.id-5", "Bloodline Robe", { carried = 2 });
rec(B .. ".inventorylist.id-6", "Caltrops", { carried = 0 });
rec(B .. ".featlist.id-1", "Bon Mot", {});
rec(B .. ".specialabilitylist.id-1", "Majestic Will", { automation = "[will legendary][EFFECT char SAVERESULT: +1 will, critical-failure][EFFECT char SAVEDAMAGEPER: 50 will, failure]" });
set(B .. ".effects.id-1.label", "SAVERESULT: +1 will, critical-failure"); set(B .. ".effects.id-2.label", "SAVEDAMAGEPER: 50 will, failure");
for i, k in ipairs({ "Arcana", "Society" }) do rec(B .. ".skilllist.id-" .. i, "", { label = k, misc = 2, total = 30 }) end
spell(B .. ".spellset.id-1.levels.level0.spells.id-1", "Shield", { { type = "effect", label = "RESIST: 5 all" } });
spell(B .. ".spellset.id-1.levels.level3.spells.id-1", "Roaring Applause", { { type = "effect", label = "d", targeting = "self" }, { type = "effect", label = "s", targeting = "self", resultstate = "success" } });
spell(B .. ".spellset.id-1.levels.level4.spells.id-1", "Soothing Spring", { { type = "cast" }, { type = "damage", damagelist = { { dice = d(10, "d8"), bonus = 0 } } } });
check(rowOf(nodeB, "Boots of Bounding (Greater)") == nil, "boots not worn: not listed");
check(rowOf(nodeB, "Bon Mot") == nil, "feat without actions: not listed");
check(rowOf(nodeB, "Bloodline Robe (Imperial)") == nil, "robe of another bloodline: not listed");
set(B .. ".specialabilitylist.id-2.name", "Imperial (Bloodline)"); set(B .. ".inventorylist.id-4.carried", 2);
local tB = {}; for _, x in ipairs(getRows(nodeB)) do tB[x.name] = true; check(x.state == "wrong", x.name .. ": " .. x.state) end
local sB = dump(nodeB);
print(applyFixes(nodeB, tB));
check(act(SC) == "ATK: 2 status; SAVE: 2 status, fortitude; SAVE: 2 status, will, mental" and act(ACT) == act(SC), "March 7th: item and Actions tab");
check(act(SC5) == MARCH, "March 5th untouched");
check(DB.getValue(nodeB, "inventorylist.id-3.actions.id-1.durmod") == 8, "wand 8 hours");
check(DB.getValue(nodeB, "effects.id-1.label") == "SAVERESULT: +1 will, success" and walk(B .. ".effects.id-2") == nil, "Majestic Will effects");
check(DB.getValue(nodeB, "skilllist.id-1.misc") == 0 and DB.getValue(nodeB, "skilllist.id-1.total") == 28, "Arcana misc moved to the effect");
check(DB.getChildCount(nodeB, "effects") == 3, "boots and robe effects added");
check(DB.getValue(nodeB, "spellset.id-1.levels.level3.spells.id-1.actions.id-1.targeting") == "self" and DB.getValue(nodeB, "spellset.id-1.levels.level3.spells.id-1.actions.id-2.targeting") == "", "Roaring Applause: only result effects retargeted");
check(DB.getValue(nodeB, "spellset.id-1.levels.level4.spells.id-1.actions.id-2.type") == "heal" and lines(B .. ".spellset.id-1.levels.level4.spells.id-1") == "d8d8/sl/0/0//1 d8d8//0/0//1", "Soothing Spring heals 2d8 x SL + 2d8");
for _, x in ipairs(getRows(nodeB)) do check(x.state == "fixed", x.name .. ": " .. x.state) end
nWrites = 0; applyFixes(nodeB, tB); check(nWrites == 0, "second apply does nothing");
set(B .. ".inventorylist.id-5.carried", 1);
undoFixes(nodeB, tB, false);
set(B .. ".inventorylist.id-5.carried", 2);
nodeB.kids.effects.kids["id-2"] = nodeB.kids.effects.kids["id-2"] or (function() for k, e in pairs(nodeB.kids.effects.kids) do if e.kids.label.value == "SAVEDAMAGEPER: 50 will, failure" then nodeB.kids.effects.kids[k] = nil; e.name = "id-2"; e.kids.name = nil; return e end end end)();
check(dump(nodeB) == sB, "undo restores items, effects and skills");
nodeB.parent.kids.b = nil;

-- FG's getActionHeal ignores dicemod, so no heal line may use it.
for _, a in ipairs({ FixesData.FIXES }) do for _, f in ipairs(a) do
	for _, r in ipairs(f.lines or {}) do if r.list == "heallist" then check((not r.new or r.new.dicemod == 0) and (not r.add or r.add.dicemod == 0), f.name .. ": no dicemod on heal lines") end end
	if f.heal then check(f.heal.new.dicemod == 0 and (not f.heal.add or f.heal.add.dicemod == 0), f.name .. ": no dicemod on heal lines") end
end end

-- items deleted, added again or sold; effects already deleted by hand; edits before a second apply
local C = "charsheet.c"; set(C .. ".name", "Cat"); set(C .. ".sf_enabled", 1); set(C .. ".level", 17); local nodeC = walk(C);
local BOOTS, ROBE = "Boots of Bounding (Greater)", "Bloodline Robe (Imperial)";
local function count(sLabel) local n = 0; for _, e in ipairs(DB.getChildList(nodeC, "effects")) do if DB.getValue(e, "label", "") == sLabel then n = n + 1 end end return n end
local SPEED = "SPEED: +10 item; SKILL: +3 item, high jump; SKILL: +3 item, long jump";
rec(C .. ".inventorylist.id-1", "Boots of Bounding - greater boots of bounding", { carried = 2 });
rec(C .. ".inventorylist.id-2", "Bloodline Robe", { carried = 2 });
set(C .. ".specialabilitylist.id-1.name", "Imperial (Bloodline)");
for i, k in ipairs({ "Arcana", "Society" }) do rec(C .. ".skilllist.id-" .. i, "", { label = k, misc = 2, total = 30 }) end
applyFixes(nodeC, { [BOOTS] = true, [ROBE] = true });
check(count(SPEED) == 1 and DB.getValue(nodeC, "skilllist.id-1.misc") == 0, "boots and robe applied");
nodeC.kids.inventorylist.kids["id-1"] = nil; for k, e in pairs(nodeC.kids.effects.kids) do if DB.getValue(e, "label") == SPEED then nodeC.kids.effects.kids[k] = nil end end
check(rowOf(nodeC, BOOTS).state == "fixed", "boots gone: still undoable");
rec(C .. ".inventorylist.id-9", "Boots of Bounding - greater boots of bounding", { carried = 2 });
check(rowOf(nodeC, BOOTS).state == "wrong" and rowOf(nodeC, BOOTS).fixed == 1, "boots added again: to fix");
applyFixes(nodeC, { [BOOTS] = true });
check(count(SPEED) == 1 and rowOf(nodeC, BOOTS).state == "fixed", "applied to the new boots, one effect");
undoFixes(nodeC, { [BOOTS] = true });
check(count(SPEED) == 0 and DB.getValue(nodeC, "inventorylist.id-9.automation", "") == "" and rowOf(nodeC, BOOTS).state == "wrong", "undo on the new boots");
nodeC.kids.inventorylist.kids["id-2"] = nil;
local sGone = undoFixes(nodeC, { [ROBE] = true });
check(DB.getValue(nodeC, "skilllist.id-1.misc") == 0 and string.find(sGone, "no longer on the sheet"), "robe sold: +2 not put back: " .. sGone);
local BADGE = "Diplomat's Badge";
rec(C .. ".inventorylist.id-3", BADGE, { carried = 2 });
rec(C .. ".skilllist.id-3", "", { label = "Diplomacy", misc = 1, total = 31 });
applyFixes(nodeC, { [BADGE] = true });
check(count("SKILL: +1 item, diplomacy") == 1 and DB.getValue(nodeC, "skilllist.id-3.misc") == 0 and DB.getValue(nodeC, "skilllist.id-3.total") == 30, "badge: effect replaces the +1");
undoFixes(nodeC, { [BADGE] = true });
check(count("SKILL: +1 item, diplomacy") == 0 and DB.getValue(nodeC, "skilllist.id-3.misc") == 1 and DB.getValue(nodeC, "skilllist.id-3.total") == 31, "badge undone");
local MW = "[will legendary][EFFECT char SAVERESULT: +1 will, critical-failure][EFFECT char SAVEDAMAGEPER: 50 will, failure]";
rec(C .. ".specialabilitylist.id-2", "Majestic Will", { automation = MW });
applyFixes(nodeC, { ["Majestic Will"] = true });
check(count("SAVERESULT: +1 will, success") == 1, "Majestic Will without effects: the right one is added");
undoFixes(nodeC, { ["Majestic Will"] = true });
check(DB.getChildCount(nodeC, "effects") == 0 and DB.getValue(nodeC, "specialabilitylist.id-2.automation") == MW, "undo removes it, adds nothing");
local SH = C .. ".spellset.id-1.levels.level0.spells.id-1";
spell(SH, "Shield", { { type = "effect", label = "RESIST: 5 all" } });
applyFixes(nodeC, { Shield = true }); set(SH .. ".actions.id-1.label", "RESIST: 5 all; mine"); applyFixes(nodeC, { Shield = true });
check(select(2, undoFixes(nodeC, { Shield = true })) == true, "edited, then applied again: Undo asks first");
undoFixes(nodeC, { Shield = true }, true); check(act(SH) == "RESIST: 5 all", "forced undo");
local TV = C .. ".spellset.id-1.levels.level0.spells.id-2";
spell(TV, "Tangle Vine", { { type = "effect", label = "x", resultstate = "success" } });
local function vine() local a = DB.getChildList(walk(TV), "actions"); return DB.getValue(a[1], "durmod", 0) .. " " .. DB.getValue(a[1], "durunit", "") end
local function setVine(n) spell(TV, "Tangle Vine", { { type = "effect", label = "x", resultstate = "success", durmod = n, durunit = "" } }) end
setVine(1); applyFixes(nodeC, { ["Tangle Vine"] = true }); check(vine() == "1 minute", "Tangle Vine at level 17: 1 minute");
undoFixes(nodeC, { ["Tangle Vine"] = true }); check(vine() == "1 ", "Tangle Vine undone");
setVine(2); check(rowOf(nodeC, "Tangle Vine").state == "wrong", "Tangle Vine at level 17: 2 rounds are too short as well");
set(C .. ".level", 5); setVine(1); applyFixes(nodeC, { ["Tangle Vine"] = true }); check(vine() == "2 ", "Tangle Vine at level 5: 2 rounds");
undoFixes(nodeC, { ["Tangle Vine"] = true });
set(C .. ".level", 1); check(rowOf(nodeC, "Tangle Vine") == nil, "Tangle Vine at level 1: not listed");
set(C .. ".level", 5);
for n, b in pairs({ ["Darkvision Elixir, lesser"] = true, ["Darkvision Elixir (Lesser)"] = true, ["Darkvision Elixir (Greater)"] = false, ["Darkvision Elixir - moderate"] = false }) do
	rec(C .. ".inventorylist.id-3", n, {}); check((rowOf(nodeC, "Darkvision Elixir (Lesser)") ~= nil) == b, n .. (b and ": listed" or ": not listed"));
end
local HB, INV = C .. ".spellset.id-1.levels.level5.spells.id-1", C .. ".spellset.id-1.levels.level";
spell(HB, "Howling Blizzard", { { type = "cast", savetype = "reflex" }, { type = "damage" } });
for _, n in ipairs({ 2, 4 }) do spell(INV .. n .. ".spells.id-1", "Invisibility", { { type = "effect", label = "Invisible", durmod = 10, durunit = "minute" } }) end
local sPre = dump(nodeC);
check(rowOf(nodeC, "Howling Blizzard").state == "wrong" and rowOf(nodeC, "Invisibility").wrong == 1 and #rowOf(nodeC, "Invisibility").entries == 1, "Howling Blizzard and rank 4 Invisibility to fix, rank 2 not listed");
applyFixes(nodeC, { ["Howling Blizzard"] = true, Invisibility = true });
local nHalf = 0; for _, a in ipairs(DB.getChildList(walk(HB), "actions")) do if DB.getValue(a, "onmissdamage", "") == "half" then nHalf = nHalf + 1 end end
check(nHalf == 1 and rowOf(nodeC, "Howling Blizzard").state == "fixed", "Howling Blizzard: half on success, on the cast only");
check(DB.getValue(walk(INV .. "4.spells.id-1"), "actions.id-1.durmod") == 1 and DB.getValue(walk(INV .. "2.spells.id-1"), "actions.id-1.durmod") == 10, "Invisibility: 1 minute at rank 4, still 10 at rank 2");
undoFixes(nodeC, { ["Howling Blizzard"] = true, Invisibility = true });
check(dump(nodeC) == sPre, "both undone exactly");

-- Durations with their unit, and an upper rank limit
local function eff(n, u) return { { type = "effect", label = "Illusory Object", durmod = n, durunit = u } } end
for _, t in ipairs({ { 1, 10, "minute" }, { 2, 10, "minute" }, { 3, 60, "minute" }, { 5, 10, "minute" } }) do spell(INV .. t[1] .. ".spells.id-2", "Illusory Object", eff(t[2], t[3])) end
spell(INV .. "5.spells.id-3", "See the Unseen", { { type = "effect", label = "See the Unseen", durmod = 10, durunit = "minute" } });
sPre = dump(nodeC);
local rIO = rowOf(nodeC, "Illusory Object");
check(rIO.wrong == 2 and #rIO.entries == 3 and #rIO.fixes == 2, "Illusory Object: one row, ranks 2 and 5 to fix, 60 minutes left alone, rank 1 not listed");
applyFixes(nodeC, { ["Illusory Object"] = true, ["See the Unseen"] = true });
local function dur(s) return DB.getValue(walk(s), "actions.id-1.durmod") .. " " .. DB.getValue(walk(s), "actions.id-1.durunit"); end
check(dur(INV .. "2.spells.id-2") == "1 hour" and dur(INV .. "3.spells.id-2") == "60 minute" and dur(INV .. "5.spells.id-2") == "0 ", "Illusory Object: 1 hour at rank 2, no limit at rank 5");
check(dur(INV .. "5.spells.id-3") == "8 hour" and rowOf(nodeC, "See the Unseen").state == "fixed", "See the Unseen: 8 hours at rank 5");
undoFixes(nodeC, { ["Illusory Object"] = true, ["See the Unseen"] = true });
check(dump(nodeC) == sPre, "durations undone exactly");

-- A fix that a later version no longer has: Undo must stay possible
applyFixes(nodeC, { ["See the Unseen"] = true });
local aAll = FixesData.FIXES; FixesData.FIXES = {};
local rGone = rowOf(nodeC, "See the Unseen");
check(rGone ~= nil and rGone.state == "fixed" and string.find(rowDetail(rGone), "earlier version") ~= nil, "fix gone from the data: still listed as fixed");
undoFixes(nodeC, { ["See the Unseen"] = true }); FixesData.FIXES = aAll;
check(dump(nodeC) == sPre, "and undone exactly");

-- Applied by 0.3.1 or older: the signature had fewer fields, the entry doesn't count as edited
applyFixes(nodeC, { ["See the Unseen"] = true });
local nodeOld = walk(INV .. "5.spells.id-3");
local sNewSig = DB.getValue(nodeOld, "sf_sig");
set(INV .. "5.spells.id-3.actions.id-1.resultstate", "success");
check(select(2, undoFixes(nodeC, { ["See the Unseen"] = true })) == true, "changed result state after the fix: Undo asks");
nodeOld.kids.actions.kids["id-1"].kids.resultstate = nil;
check(string.sub(sNewSig, 1, 2) == "2|" and select(2, undoFixes(nodeC, { ["See the Unseen"] = true })) == false and dump(nodeC) == sPre, "changed back: Undo doesn't ask");

-- The player had the right effect already: Undo leaves it
rec(C .. ".inventorylist.id-9", "Diplomat's Badge", { carried = 2 });
DB.setValue(walk(C .. ".effects", nil, true) or DB.createChild(nodeC, "effects"), "mine.label", "string", "SKILL: +1 item, diplomacy");
set(C .. ".skilllist.id-3.misc", 1);
applyFixes(nodeC, { ["Diplomat's Badge"] = true }); undoFixes(nodeC, { ["Diplomat's Badge"] = true });
check(count("SKILL: +1 item, diplomacy") == 1, "Undo keeps the player's own effect");
nodeC.parent.kids.c = nil;

-- GM
Session.IsHost = true; sOpened = nil; fSlash("fix", "");
check(sOpened == A, "GM without combat: the one PC with known errors");
fSlash("fix", "help"); check(string.find(aSys[#aSys - 1], "on | off") ~= nil, "help");
sOpened = nil; fSlash("fix", "nobody"); check(not sOpened and string.find(aSys[#aSys], "no character matches", 1, true), "GM: unknown name");
print(nFail == 0 and "ALL OK" or (nFail .. " FAILED"));
