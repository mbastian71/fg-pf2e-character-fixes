-- Character Fixes: corrects known wrong spells, items, feats and effects on a character sheet, chosen by its
-- player. The fixes are in fixes_data.lua, written by build.py; FIXES.md describes them.
--
-- Adding a spell to a character copies the module record, wrong values included. This works on
-- those copies only, never on modules. A fix is a list of small edits: a damage or heal line with
-- exactly the known wrong values, a word in an effect label, a missing save. Lines that don't
-- match (already right, or changed by the player) are never touched.
--
-- Before the first change an entry's actions are copied to sf_undo on the entry; sf_sig holds the
-- signature of the actions after the fix, to notice later edits. Undo puts the copy back. Character fixes
-- (permanent effects, skill bonuses) keep what Undo needs under sf_char on the character.
--
-- Opt-in, off by default: sf_enabled = 1 on the character (/fix on, or opening the window on
-- one's own character that never chose); /fix off (0) is final until /fix on. Nothing is written
-- on characters that never used it, and nothing happens without a button press.

local SLASH = "fix";
local LISTS = { "damagelist", "heallist" };
local STAT_NAMES = { cl = "CL", halfcl = "Even CLs", oddcl = "Odd CLs", sl = "Spell Level",
	evensl = "Even SLs", oddsl = "Odd SLs" };

--
-- Helpers
--

local function trim(s)
	return (string.gsub(tostring(s or ""), "^%s*(.-)%s*$", "%1"));
end

local function say(s)
	ChatManager.SystemMessage("Character Fixes: " .. s);
end

local function charAbove(node)
	while node do
		if string.match(DB.getPath(node), "^charsheet%.[^%.]+$") then
			return node;
		end
		node = DB.getParent(node);
	end
	return nil;
end

local function canEdit(nodeChar)
	return Session.IsHost or DB.isOwner(nodeChar);
end

local function charName(nodeChar)
	return DB.getValue(nodeChar, "name", "?");
end

function isEnabled(nodeChar)
	return nodeChar ~= nil and DB.getValue(nodeChar, "sf_enabled", 0) == 1;
end

function setEnabled(nodeChar, bOn)
	if not canEdit(nodeChar) then
		return "you can only switch it on or off for your own character.";
	end
	DB.setValue(nodeChar, "sf_enabled", "number", bOn and 1 or 0);
	if bOn then
		return "on for " .. charName(nodeChar) .. ". /" .. SLASH .. " shows the fixes; nothing changes until you press Apply.";
	end
	return "off for " .. charName(nodeChar) .. ". Fixes already applied stay; to take them back, use Undo in the window before switching off (or /" .. SLASH .. " on again).";
end

-- Player tags and suffixes: "*(S) (B) Gravity Wave", "Fireball (Rank 6)", "Heal (AE)".
local function plainName(s)
	s = string.gsub(tostring(s or ""), "^[%s%*]*", "");
	local n;
	repeat
		s, n = string.gsub(s, "^%([^()][^()]?[^()]?%)%s*", "");
	until n == 0;
	s = string.gsub(s, "%s*%*+%s*$", "");
	repeat
		s, n = string.gsub(s, "%s*%([^()]*%)%s*$", "");
	until n == 0;
	return trim(s);
end

function cleanName(s)
	return string.lower(plainName(s));
end

-- { "d6", "d6", "d10" } (or "2d6+1d10") -> "1d10+2d6", the form used in the fix data.
local function diceText(v)
	local tCount, aTypes = {}, {};
	local function add(sDie, n)
		if not tCount[sDie] then
			tCount[sDie] = 0;
			table.insert(aTypes, sDie);
		end
		tCount[sDie] = tCount[sDie] + n;
	end
	if type(v) == "table" then
		for _, d in ipairs(v) do
			local s = (type(d) == "table") and d.type or d;
			if type(s) == "string" and s ~= "" then
				add(s, 1);
			end
		end
	else
		for sCount, sDie in string.gmatch(tostring(v or ""), "(%d*)(d%d+)") do
			add(sDie, tonumber(sCount) or 1);
		end
	end
	table.sort(aTypes);
	for i, sDie in ipairs(aTypes) do
		aTypes[i] = tCount[sDie] .. sDie;
	end
	return table.concat(aTypes, "+");
end

local function diceTable(s)
	local a = {};
	for sCount, sDie in string.gmatch(s, "(%d*)(d%d+)") do
		for _ = 1, tonumber(sCount) or 1 do
			table.insert(a, sDie);
		end
	end
	return a;
end

--
-- Damage and heal lines
--

local function readLine(node)
	local sStat = DB.getValue(node, "stat", "");
	return {
		dice = diceText(DB.getValue(node, "dice")),
		dicestat = DB.getValue(node, "dicestat", ""),
		dicemod = DB.getValue(node, "dicemod", 0),
		bonus = DB.getValue(node, "bonus", 0),
		stat = sStat,
		statmult = (sStat ~= "") and DB.getValue(node, "statmult", 1) or 1,
		type = string.lower(trim(DB.getValue(node, "type", ""))),
		-- Caps are never part of a fix: a line with one was changed by the player.
		capped = DB.getValue(node, "dicestatmax", 0) ~= 0 or DB.getValue(node, "statmax", 0) ~= 0,
	};
end

local FIELDS = { "dice", "dicestat", "dicemod", "bonus", "stat", "statmult", "type" };
local FIELD_TYPES = { dice = "dice", dicestat = "string", dicemod = "number", bonus = "number", stat = "string",
	statmult = "number", type = "string" };

local function sameLine(a, b)
	for _, k in ipairs(FIELDS) do
		if a[k] ~= b[k] then
			return false;
		end
	end
	return not a.capped;
end

-- Writes tNew; tOld: the line's present values (only differences are written), or nil.
local function writeLine(node, tNew, tOld)
	for _, k in ipairs(FIELDS) do
		-- Without a stat, statmult reads as 1 whatever the field holds: write it when a stat comes in.
		if not tOld or tOld[k] ~= tNew[k] or (k == "statmult" and tNew.stat ~= "" and tOld.stat == "") then
			local v = tNew[k];
			if k == "dice" then
				v = diceTable(v);
			end
			DB.setValue(node, k, FIELD_TYPES[k], v);
		end
	end
end

-- "( 1d6 x Spell Level - 2 ) + 10 x Spell Level - 15 fire", the way FG's editor shows it.
function lineText(t)
	if not t then
		return "(line removed)";
	end
	local s = t.dice;
	if t.dicestat ~= "" then
		s = s .. " x " .. (STAT_NAMES[t.dicestat] or t.dicestat);
	end
	if t.dicemod ~= 0 then
		s = "(" .. s .. ") " .. (t.dicemod > 0 and "+ " or "- ") .. math.abs(t.dicemod) .. " dice";
	end
	if t.stat ~= "" then
		s = s .. (s ~= "" and " + " or "") .. string.format("%g", t.statmult) .. " x " .. (STAT_NAMES[t.stat] or t.stat);
	end
	if t.bonus ~= 0 then
		if s == "" then
			s = tostring(t.bonus);
		else
			s = s .. (t.bonus > 0 and " + " or " - ") .. math.abs(t.bonus);
		end
	end
	return trim(s .. " " .. t.type);
end

--
-- One spell entry
--

local function forEachLine(nodeSpell, fn)
	for _, nodeAction in pairs(DB.getChildList(nodeSpell, "actions")) do
		for _, sList in ipairs(LISTS) do
			for _, nodeLine in pairs(DB.getChildList(nodeAction, sList)) do
				fn(sList, nodeLine, readLine(nodeLine), nodeAction);
			end
		end
	end
end

-- What identifies an entry's actions for "changed since the fix". Versions up to 0.3.1 compared fewer fields;
-- bOld gives their form, so that entries fixed then are still recognised.
local MORE_FIELDS = { "atktype", "onmissdamage", "resultstate", "savedcmod", "savedctype", "skilltype", "skilldcmod", "skilldctype", "healtype", "apply" };
local NEW_FORM = "2|";
local function signature(nodeSpell, bOld)
	local a = {};
	for _, nodeAction in pairs(DB.getChildList(nodeSpell, "actions")) do
		local aParts = { "a" };
		for _, k in ipairs({ "type", "label", "savetype", "durmod", "durunit", "targeting" }) do
			local v = DB.getValue(nodeAction, k, "");
			table.insert(aParts, tonumber(v) and string.format("%g", v) or tostring(v));
		end
		for _, k in ipairs(bOld and {} or MORE_FIELDS) do
			local v = tostring(DB.getValue(nodeAction, k, ""));
			table.insert(aParts, (tonumber(v) == 0) and "" or v); -- an open sheet may fill in empty defaults
		end
		table.insert(a, table.concat(aParts, ":"));
	end
	forEachLine(nodeSpell, function(sList, _, t)
		local aParts = { sList, t.capped and "capped" or "" };
		for _, k in ipairs(FIELDS) do
			table.insert(aParts, tostring(k == "dice" and t[k] or (tonumber(t[k]) and string.format("%g", t[k]) or t[k])));
		end
		table.insert(a, table.concat(aParts, ","));
	end);
	table.sort(a);
	return (bOld and "" or NEW_FORM) .. table.concat(a, "|");
end

local function isEditedSince(nodeSpell)
	local sSig = DB.getValue(nodeSpell, "sf_sig", "");
	return sSig ~= signature(nodeSpell, string.sub(sSig, 1, #NEW_FORM) ~= NEW_FORM);
end

local function castAction(nodeSpell)
	local nodeCast, bSave = nil, false;
	for _, nodeAction in pairs(DB.getChildList(nodeSpell, "actions")) do
		if DB.getValue(nodeAction, "type", "") == "cast" then
			nodeCast = nodeCast or nodeAction;
			if DB.getValue(nodeAction, "savetype", "") ~= "" then
				bSave = true;
			end
		end
	end
	return nodeCast, bSave;
end

-- Casts with the save of a basic-save fix.
local function halfCasts(rFix, nodeSpell)
	local a = {};
	for _, nodeAction in pairs(DB.getChildList(nodeSpell, "actions")) do
		if DB.getValue(nodeAction, "type", "") == "cast" and DB.getValue(nodeAction, "savetype", "") == rFix.half then
			table.insert(a, nodeAction);
		end
	end
	return a;
end

local function replacePlain(s, sOld, sNew)
	local i, j = string.find(s, sOld, 1, true);
	local sResult = "";
	while i do
		sResult = sResult .. string.sub(s, 1, i - 1) .. sNew;
		s = string.sub(s, j + 1);
		i, j = string.find(s, sOld, 1, true);
	end
	return sResult .. s;
end

local function rightRank(rFix, nodeAction)
	return not rFix.rank or DB.getValue(nodeAction, "spellrank", 0) == rFix.rank;
end

-- Does a field edit concern this effect? Then its present value, else nil.
local function fieldValue(r, nodeAction)
	if r.unit and DB.getValue(nodeAction, "durunit", "") ~= r.unit then
		return nil;
	end
	if r.result and DB.getValue(nodeAction, "resultstate", "") == "" then
		return nil;
	end
	return DB.getValue(nodeAction, r[1], (r[2] == "number") and 0 or "");
end

-- Does the effect last one of these times? a = { { number, unit }, ... }
local function hasDuration(a, nodeAction)
	for _, t in ipairs(a) do
		if DB.getValue(nodeAction, "durmod", 0) == t[1] and DB.getValue(nodeAction, "durunit", "") == t[2] then
			return true;
		end
	end
	return false;
end

-- State of one entry for a fix:
--   "wrong"   has a known wrong value (can be fixed)
--   "fixed"   fixed by this extension (can be undone)
--   "right"   already right, not by this extension
--   "custom"  neither the known wrong nor the right values: left alone
--   "empty"   no actions at all where the fix needs some
function entryState(rFix, nodeSpell)
	local bWrong, bRight = false, false;
	forEachLine(nodeSpell, function(sList, _, t)
		for _, r in ipairs(rFix.lines or {}) do
			if r.list == sList and sameLine(t, r.old) then
				bWrong = true;
			elseif r.list == sList and r.new and sameLine(t, r.new) then
				bRight = true;
			end
		end
		if rFix.heal then
			if sList == "damagelist" and sameLine(t, rFix.heal.old) then
				bWrong = true;
			elseif sList == "heallist" then
				bRight = true;
			end
		end
	end);
	local nActions = 0;
	for _, nodeAction in pairs(DB.getChildList(nodeSpell, "actions")) do
		nActions = nActions + 1;
		if DB.getValue(nodeAction, "type", "") == "effect" and rightRank(rFix, nodeAction) then
			local sLabel = DB.getValue(nodeAction, "label", "");
			for _, r in ipairs(rFix.fields or {}) do
				local v = fieldValue(r, nodeAction);
				if v == r[3] then
					bWrong = true;
				elseif v == r[4] then
					bRight = true;
				end
			end
			if rFix.duration and hasDuration(rFix.duration.old, nodeAction) then
				bWrong = true;
			elseif rFix.duration and hasDuration({ rFix.duration.new }, nodeAction) then
				bRight = true;
			end
			for _, r in ipairs(rFix.labels or {}) do
				if string.find(sLabel, r[1], 1, true) then
					bWrong = true;
				elseif string.find(sLabel, r[2], 1, true) then
					bRight = true;
				end
			end
		end
	end
	if rFix.save then
		local _, bSave = castAction(nodeSpell);
		if bSave then
			bRight = true;
		else
			bWrong = true;
		end
	end
	if rFix.half then
		for _, nodeCast in ipairs(halfCasts(rFix, nodeSpell)) do
			if DB.getValue(nodeCast, "onmissdamage", "") == "" then
				bWrong = true;
			else
				bRight = true;
			end
		end
	end
	if rFix.actions then
		if nActions == 0 then
			bWrong = true;
		else
			bRight = true;
		end
	end
	if bWrong then
		return "wrong";
	elseif DB.getValue(nodeSpell, "sf_sig", "") ~= "" then
		return "fixed";
	elseif bRight then
		return "right";
	elseif nActions == 0 then
		return "empty";
	end
	return "custom";
end

local function applyToEntry(rFix, nodeSpell)
	if entryState(rFix, nodeSpell) ~= "wrong" then
		return false;
	end
	local sOldSig = DB.getValue(nodeSpell, "sf_sig", "");
	local bEdited = sOldSig ~= "" and isEditedSince(nodeSpell);
	if sOldSig == "" then
		if DB.getChild(nodeSpell, "sf_undo") then
			DB.deleteChild(nodeSpell, "sf_undo");
		end
		if DB.getChild(nodeSpell, "actions") then
			DB.copyNode(DB.getChild(nodeSpell, "actions"), DB.createChild(nodeSpell, "sf_undo"));
		end
		-- The mark comes first: should a script error stop the correction halfway, Undo is still offered.
		DB.setValue(nodeSpell, "sf_sig", "string", "edited|");
	end
	-- Collect first, then write: no list changes while it is walked.
	local aEdits, aHeals = {}, {};
	forEachLine(nodeSpell, function(sList, nodeLine, t, nodeAction)
		if rFix.heal and sList == "damagelist" and sameLine(t, rFix.heal.old) then
			table.insert(aHeals, nodeAction);
		end
		for _, r in ipairs(rFix.lines or {}) do
			if r.list == sList and sameLine(t, r.old) then
				table.insert(aEdits, { r = r, node = nodeLine, old = t, action = nodeAction });
				break;
			end
		end
	end);
	for _, e in ipairs(aEdits) do
		if e.r.add then
			writeLine(DB.createChild(DB.getChild(e.action, e.r.list)), e.r.add);
		end
		if e.r.new then
			writeLine(e.node, e.r.new, e.old);
		else
			DB.deleteNode(e.node);
		end
	end
	for _, nodeAction in ipairs(aHeals) do
		DB.deleteChild(nodeAction, "damagelist");
		local nodeList = DB.createChild(nodeAction, "heallist");
		writeLine(DB.createChild(nodeList), rFix.heal.new);
		if rFix.heal.add then
			writeLine(DB.createChild(nodeList), rFix.heal.add);
		end
		DB.setValue(nodeAction, "type", "string", "heal");
	end
	for _, tAction in ipairs(rFix.actions or {}) do
		local nodeNew = DB.createChild(DB.createChild(nodeSpell, "actions"));
		for k, v in pairs(tAction) do
			DB.setValue(nodeNew, k, type(v), v);
		end
	end
	for _, nodeAction in pairs(DB.getChildList(nodeSpell, "actions")) do
		if DB.getValue(nodeAction, "type", "") == "effect" and rightRank(rFix, nodeAction) then
			for _, r in ipairs(rFix.fields or {}) do
				if fieldValue(r, nodeAction) == r[3] then
					DB.setValue(nodeAction, r[1], r[2], r[4]);
				end
			end
			local sLabel = DB.getValue(nodeAction, "label", "");
			if rFix.duration and hasDuration(rFix.duration.old, nodeAction) then
				DB.setValue(nodeAction, "durmod", "number", rFix.duration.new[1]);
				DB.setValue(nodeAction, "durunit", "string", rFix.duration.new[2]);
			end
			local sNew = sLabel;
			for _, r in ipairs(rFix.labels or {}) do
				sNew = replacePlain(sNew, r[1], r[2]);
			end
			if sNew ~= sLabel then
				DB.setValue(nodeAction, "label", "string", sNew);
			end
		end
	end
	if rFix.save then
		local nodeCast, bSave = castAction(nodeSpell);
		if not bSave then
			if not nodeCast then
				nodeCast = DB.createChild(DB.createChild(nodeSpell, "actions"));
				DB.setValue(nodeCast, "type", "string", "cast");
				DB.setValue(nodeCast, "includeinminlist", "number", 1);
				DB.setValue(nodeCast, "order", "number", 1);
			end
			DB.setValue(nodeCast, "savetype", "string", rFix.save);
		end
	end
	if rFix.half then
		for _, nodeCast in ipairs(halfCasts(rFix, nodeSpell)) do
			if DB.getValue(nodeCast, "onmissdamage", "") == "" then
				DB.setValue(nodeCast, "onmissdamage", "string", "half");
			end
		end
	end
	-- Applied again after the player's own changes: keep a signature that never matches, so Undo still asks.
	DB.setValue(nodeSpell, "sf_sig", "string", (bEdited and "edited|" or "") .. signature(nodeSpell));
	return true;
end

local function undoEntry(nodeSpell)
	DB.deleteChildren(nodeSpell, "actions");
	local nodeUndo = DB.getChild(nodeSpell, "sf_undo");
	if nodeUndo then
		DB.copyNode(nodeUndo, DB.createChild(nodeSpell, "actions"));
		DB.deleteChild(nodeSpell, "sf_undo");
	else
		-- It had no action list at all.
		DB.deleteChild(nodeSpell, "actions");
	end
	DB.deleteChild(nodeSpell, "sf_sig");
end

--
-- Character fixes: permanent effects, the automation text they come from, hand-entered skill bonuses.
-- The ruleset copies a character's effect to its combat tracker entry when the label changes, and removes
-- it there when the effect is deleted; so only the character's own effects are written here.
--

local function charKey(rFix)
	return "sf_char." .. string.gsub(string.lower(rFix.name), "[^%a]", "");
end

-- A player must not learn from the list what an item is that the GM left unidentified. Always true for the GM.
function isIdentified(node)
	return not LibraryData or LibraryData.getIDState("item", node);
end

-- bAny: also when no longer equipped (for Undo). sAutomation: only those with this automation text.
local function findSources(rFix, nodeChar, bAny, sAutomation)
	local a = {};
	for _, node in pairs(DB.getChildList(nodeChar, rFix.list)) do
		local sName = string.lower(trim(DB.getValue(node, "name", "")));
		for _, s in ipairs(rFix.source) do
			if sName == s and (bAny or not rFix.equipped or DB.getValue(node, "carried", 0) == 2)
				and (bAny or rFix.list ~= "inventorylist" or isIdentified(node))
				and (not sAutomation or DB.getValue(node, "automation", "") == sAutomation) then
				table.insert(a, node);
				break;
			end
		end
	end
	return a;
end

local function findSource(rFix, nodeChar, bAny)
	return findSources(rFix, nodeChar, bAny)[1];
end

local function findEffect(nodeChar, sLabel)
	for _, node in pairs(DB.getChildList(nodeChar, "effects")) do
		if DB.getValue(node, "label", "") == sLabel then
			return node;
		end
	end
	return nil;
end

local function findSkill(nodeChar, sSkill)
	for _, node in pairs(DB.getChildList(nodeChar, "skilllist")) do
		if DB.getValue(node, "label", "") == sSkill then
			return node;
		end
	end
	return nil;
end

local function isImperial(nodeChar)
	for _, node in pairs(DB.getChildList(nodeChar, "specialabilitylist")) do
		if string.find(string.lower(DB.getValue(node, "name", "")), "^imperial") then
			return true;
		end
	end
	return false;
end

-- Returns state, source record, fixed before. State nil: doesn't concern this character.
local function charState(rFix, nodeChar)
	local nodeSource = findSource(rFix, nodeChar);
	local bFixed = DB.getChild(nodeChar, charKey(rFix)) ~= nil;
	if bFixed then
		-- Deleted and added again: the new record has the old automation text and needs the fix again.
		if nodeSource and DB.getValue(nodeSource, "automation", "") == rFix.automation[1] then
			return "wrong", nodeSource, true;
		end
		return "fixed", nodeSource, true;
	end
	if not nodeSource or (rFix.bloodline and not isImperial(nodeChar)) then
		return nil;
	end
	if rFix.effects then
		for _, r in ipairs(rFix.effects) do
			if findEffect(nodeChar, r[1]) then
				return "wrong", nodeSource;
			end
		end
	end
	local sAutomation = DB.getValue(nodeSource, "automation", "");
	if sAutomation == rFix.automation[2] then
		-- The text can come from a corrected module. Right only if its effects are there and the bonus entered by hand is gone.
		local bByHand = #(rFix.skills or {}) > 0;
		for _, r in ipairs(rFix.skills or {}) do
			local nodeSkill = findSkill(nodeChar, r[1]);
			bByHand = bByHand and nodeSkill ~= nil and DB.getValue(nodeSkill, "misc", 0) == r[2];
		end
		local bNoEffect = rFix.add and not findEffect(nodeChar, rFix.add);
		for _, r in ipairs(rFix.effects or {}) do
			bNoEffect = bNoEffect or (r[2] and not findEffect(nodeChar, r[2]));
		end
		return (bByHand or bNoEffect) and "wrong" or "right", nodeSource;
	end
	if sAutomation ~= rFix.automation[1] or (rFix.speed and DB.getValue(nodeChar, "speed.misc", 0) ~= 0) then
		return "custom", nodeSource;
	end
	for _, r in ipairs(rFix.skills or {}) do
		local nodeSkill = findSkill(nodeChar, r[1]);
		if not nodeSkill or DB.getValue(nodeSkill, "misc", 0) ~= r[2] then
			return "custom", nodeSource;
		end
	end
	return "wrong", nodeSource;
end

local function setSkillMisc(nodeSkill, nMisc)
	local nTotal = DB.getValue(nodeSkill, "total", 0) + nMisc - DB.getValue(nodeSkill, "misc", 0);
	DB.setValue(nodeSkill, "misc", "number", nMisc);
	-- An open sheet recalculates this itself, to the same value.
	DB.setValue(nodeSkill, "total", "number", nTotal);
end

local function addEffect(nodeChar, nodeSource, sLabel)
	CharManager.addPermanentEffect(nodeChar, nodeSource, sLabel, true, "", true);
end

local function applyChar(rFix, nodeChar)
	local sState, nodeSource, bFixed = charState(rFix, nodeChar);
	if sState ~= "wrong" then
		return false;
	end
	local sKey = charKey(rFix);
	-- applied marks the fix; automation stays absent when the source had none.
	DB.setValue(nodeChar, sKey .. ".applied", "number", 1);
	if not bFixed and DB.getChild(nodeSource, "automation") then
		DB.setValue(nodeChar, sKey .. ".automation", "string", DB.getValue(nodeSource, "automation", ""));
	end
	DB.setValue(nodeSource, "automation", "string", rFix.automation[2]);
	for i, r in ipairs(rFix.effects or {}) do
		local nodeEffect = findEffect(nodeChar, r[1]);
		local bHasNew = r[2] and findEffect(nodeChar, r[2]) ~= nil;
		if nodeEffect then
			if DB.getValue(nodeEffect, "isactive", 1) ~= 1 then
				DB.setValue(nodeChar, sKey .. ".active" .. i, "number", DB.getValue(nodeEffect, "isactive", 1));
			end
			-- 1 = changed or removed here; 3 = the right one was there as well, so only the wrong one was removed.
			DB.setValue(nodeChar, sKey .. ".effect" .. i, "number", (bHasNew and not bFixed) and 3 or 1);
			if r[2] and not bHasNew then
				DB.setValue(nodeEffect, "label", "string", r[2]);
			else
				DB.deleteNode(nodeEffect);
			end
		elseif r[2] and not bHasNew then
			-- The player had already deleted the wrong one: 2 = added here, Undo only removes it.
			if not bFixed then
				DB.setValue(nodeChar, sKey .. ".effect" .. i, "number", 2);
			end
			addEffect(nodeChar, nodeSource, r[2]);
		end
	end
	if rFix.add then
		if not findEffect(nodeChar, rFix.add) then
			addEffect(nodeChar, nodeSource, rFix.add);
		elseif not bFixed then
			DB.setValue(nodeChar, sKey .. ".kept", "number", 1); -- the player's own: Undo leaves it
		end
	end
	for i, r in ipairs(rFix.skills or {}) do
		local nodeSkill = findSkill(nodeChar, r[1]);
		if nodeSkill and DB.getValue(nodeSkill, "misc", 0) == r[2] then
			DB.setValue(nodeChar, sKey .. ".skill" .. i, "number", 1);
			setSkillMisc(nodeSkill, 0);
		elseif not bFixed then
			DB.setValue(nodeChar, sKey .. ".skill" .. i, "number", 2); -- it had no bonus by hand: Undo leaves it
		end
	end
	return true;
end

-- Returns a remark for the player, or nil.
local function undoChar(rFix, nodeChar)
	local sKey = charKey(rFix);
	local nodeSource = findSource(rFix, nodeChar, true);
	-- More than one if the item was added again.
	for _, nodeDone in ipairs(findSources(rFix, nodeChar, true, rFix.automation[2])) do
		if DB.getChild(nodeChar, sKey .. ".automation") then
			DB.setValue(nodeDone, "automation", "string", DB.getValue(nodeChar, sKey .. ".automation", ""));
		else
			DB.deleteChild(nodeDone, "automation");
		end
	end
	-- An effect that was switched off comes back switched off.
	local function addBack(i, sLabel)
		addEffect(nodeChar, nodeSource, sLabel);
		local nActive = DB.getValue(nodeChar, sKey .. ".active" .. i, 1);
		local nodeEffect = nActive ~= 1 and findEffect(nodeChar, sLabel);
		if nodeEffect then
			DB.setValue(nodeEffect, "isactive", "number", nActive);
		end
	end
	for i, r in ipairs(rFix.effects or {}) do
		if DB.getValue(nodeChar, sKey .. ".effect" .. i, 0) == 1 then
			local nodeEffect = r[2] and findEffect(nodeChar, r[2]);
			if nodeEffect then
				DB.setValue(nodeEffect, "label", "string", r[1]);
			elseif not r[2] and nodeSource then
				addBack(i, r[1]);
			end
		elseif DB.getValue(nodeChar, sKey .. ".effect" .. i, 0) == 2 then
			local nodeEffect = findEffect(nodeChar, r[2]);
			if nodeEffect then
				DB.deleteNode(nodeEffect);
			end
		elseif DB.getValue(nodeChar, sKey .. ".effect" .. i, 0) == 3 and nodeSource and not findEffect(nodeChar, r[1]) then
			addBack(i, r[1]);
		end
	end
	local nodeAdded = rFix.add and DB.getValue(nodeChar, sKey .. ".kept", 0) ~= 1 and findEffect(nodeChar, rFix.add);
	if nodeAdded then
		DB.deleteNode(nodeAdded);
	end
	local sRemark = nil;
	if rFix.skills and not nodeSource then
		sRemark = rFix.name .. " is no longer on the sheet, so its skill bonus wasn't put back.";
	end
	for i, r in ipairs(nodeSource and rFix.skills or {}) do
		local nodeSkill = findSkill(nodeChar, r[1]);
		if nodeSkill and DB.getValue(nodeSkill, "misc", 0) == 0 and DB.getValue(nodeChar, sKey .. ".skill" .. i, 1) == 1 then
			setSkillMisc(nodeSkill, r[2]);
		end
	end
	DB.deleteNode(DB.getChild(nodeChar, sKey));
	if DB.getChildCount(nodeChar, "sf_char") == 0 then
		DB.deleteChild(nodeChar, "sf_char");
	end
	return sRemark;
end

--
-- A character's fixes
--

-- Every spell entry, Heightened Cast's hidden copies (hc_levels) included: they would otherwise
-- keep the wrong values until the next rest. fn(node, place, hidden, rank)
local function forEachEntry(nodeChar, fn)
	for _, nodeClass in pairs(DB.getChildList(nodeChar, "spellset")) do
		for _, sRoot in ipairs({ "levels", "hc_levels" }) do
			for _, nodeLevel in pairs(DB.getChildList(nodeClass, sRoot)) do
				for _, nodeSpell in pairs(DB.getChildList(nodeLevel, "spells")) do
					local sRank = string.match(DB.getName(nodeLevel) or "", "%d+");
					fn(nodeSpell, string.format("%s, rank %s", DB.getValue(nodeClass, "label", ""), sRank or "?"),
						sRoot == "hc_levels", tonumber(sRank));
				end
			end
		end
	end
end

-- Items, feats, and the copies FG makes of them on the Actions tab.
local function forEachRecord(nodeChar, fn)
	for _, node in pairs(DB.getChildList(nodeChar, "inventorylist")) do
		if isIdentified(node) then
			fn(node, "Inventory", true);
		end
	end
	for _, node in pairs(DB.getChildList(nodeChar, "featlist")) do
		fn(node, "Feats");
	end
	for _, nodeSet in pairs(DB.getChildList(nodeChar, "activityset")) do
		for _, nodeSection in pairs(DB.getChildList(nodeSet, "sections")) do
			for _, node in pairs(DB.getChildList(nodeSection, "activities")) do
				fn(node, "Actions tab");
			end
		end
	end
end

-- One row per fix name with at least one entry on the sheet:
-- { fixes, name, optional, state, wrong, fixed, entries = { { fix, node, place, hidden, state } } }
-- A name can have several fixes for different ranks or levels. An entry gets only one of them: it has
-- one sf_undo and sf_sig. Entries fixed by a version whose fix is gone keep a row, for Undo.
function getRows(nodeChar)
	local aRows, tRows = {}, {};
	if not nodeChar then
		return aRows;
	end
	local tFixes, aCharFixes, tGone = {}, {}, {};
	local function addName(sName, rFix)
		local sKey = cleanName(sName);
		tFixes[sKey] = tFixes[sKey] or {};
		for _, r in ipairs(tFixes[sKey]) do
			if r == rFix then
				return;
			end
		end
		table.insert(tFixes[sKey], rFix);
	end
	for _, aFixes in ipairs({ FixesData.FIXES }) do
		for _, rFix in ipairs(aFixes) do
			if rFix.kind == "char" then
				table.insert(aCharFixes, rFix);
			else
				addName(rFix.name, rFix);
				for _, s in ipairs(rFix.names or {}) do
					addName(s, rFix);
				end
			end
		end
	end
	local function addEntry(rFix, node, sPlace, bHidden, sState, bFixed)
		local row = tRows[rFix.name];
		if not row then
			row = { fixes = {}, name = rFix.name, optional = rFix.optional, wrong = 0, fixed = 0, shown = 0, entries = {}, states = {} };
			tRows[rFix.name] = row;
			table.insert(aRows, row);
		end
		if not row.fixes[rFix] then
			row.fixes[rFix] = true;
			table.insert(row.fixes, rFix);
		end
		table.insert(row.entries, { fix = rFix, node = node, place = sPlace, hidden = bHidden, state = sState });
		row.states[sState] = true;
		row.shown = row.shown + (bHidden and 0 or 1);
		row.wrong = row.wrong + (sState == "wrong" and 1 or 0);
		row.fixed = row.fixed + (bFixed and 1 or 0);
	end
	local nCharLevel = DB.getValue(nodeChar, "level", 0);
	local function concerns(rFix, node, nRank)
		if rFix.minlevel and nCharLevel < rFix.minlevel then
			return false;
		end
		if rFix.maxlevel and nCharLevel > rFix.maxlevel then
			return false;
		end
		if rFix.minrank and (nRank or 0) < rFix.minrank then
			return false;
		end
		if rFix.maxrank and (nRank or 0) > rFix.maxrank then
			return false;
		end
		if rFix.exact then
			local sName = string.lower(trim(DB.getValue(node, "name", "")));
			for _, s in ipairs(rFix.names) do
				if sName == string.lower(s) then
					return true;
				end
			end
			return false;
		end
		return true;
	end
	local function check(node, sPlace, bHidden, bRecord, bItem, nRank)
		local bFixed = DB.getValue(node, "sf_sig", "") ~= "";
		for _, rFix in ipairs(tFixes[cleanName(DB.getValue(node, "name", ""))] or {}) do
			-- Not if it is another strength of the item, or if the character's level or the spell's rank doesn't fit.
			-- An item, feat or activity without actions has nothing to correct, unless the fix brings them.
			if concerns(rFix, node, nRank) and (not bRecord
					or (rFix.records and (bFixed or (rFix.actions and bItem) or (not rFix.actions and #DB.getChildList(node, "actions") > 0)))) then
				local sState = entryState(rFix, node);
				if bFixed or not (bRecord and rFix.rank and sState == "custom") then
					addEntry(rFix, node, sPlace, bHidden, sState, bFixed);
					return;
				end
			end
		end
		if bFixed then
			local sName = plainName(DB.getValue(node, "name", ""));
			tGone[sName] = tGone[sName] or { name = sName, note = "Fixed by an earlier version. The fix isn't part of this one any more; Undo still works." };
			addEntry(tGone[sName], node, sPlace, bHidden, "fixed", true);
		end
	end
	forEachEntry(nodeChar, function(node, sPlace, bHidden, nRank)
		check(node, sPlace, bHidden, nil, nil, nRank);
	end);
	forEachRecord(nodeChar, function(node, sPlace, bItem)
		check(node, sPlace, false, true, bItem);
	end);
	for _, rFix in ipairs(aCharFixes) do
		local sState, _, bFixed = charState(rFix, nodeChar);
		if sState then
			addEntry(rFix, nil, (rFix.list == "inventorylist") and "Equipped item" or "Class feature", false, sState, bFixed);
		end
	end
	for _, row in ipairs(aRows) do
		for _, s in ipairs({ "wrong", "fixed", "custom", "right", "empty" }) do
			if row.states[s] then
				row.state = s;
				break;
			end
		end
		table.sort(row.entries, function(a, b)
			return a.place < b.place;
		end);
	end
	local tOrder = { wrong = 1, fixed = 2, custom = 3, right = 4, empty = 5 };
	table.sort(aRows, function(a, b)
		if a.state ~= b.state then
			return tOrder[a.state] < tOrder[b.state];
		end
		return a.name < b.name;
	end);
	return aRows;
end

-- What the known fixes say about a sheet's entries: { [path] = { state, char } }. char: a permanent effect.
function knownNodes(nodeChar)
	local t = {};
	for _, row in ipairs(getRows(nodeChar)) do
		for _, e in ipairs(row.entries) do
			if e.node then
				t[DB.getPath(e.node)] = { state = e.state };
			end
		end
	end
	for _, rFix in ipairs(FixesData.FIXES) do
		if rFix.kind == "char" then
			local sState, nodeSource = charState(rFix, nodeChar);
			if sState and nodeSource then
				t[DB.getPath(nodeSource)] = { state = sState, char = true };
			end
		end
	end
	return t;
end

-- Does the module record this entry was copied from hold other values than the fix (the GM's own correction, or a
-- newer module)? Then the player should choose.
function moduleHasOther(rFix, nodeRecord)
	return rFix.kind ~= "char" and entryState(rFix, nodeRecord) == "custom";
end

STATE_TEXT = { wrong = "To fix", fixed = "Fixed", right = "Already right", custom = "Customised", empty = "No actions" };
local STATE_DETAIL = {
	wrong = "wrong values, can be fixed",
	fixed = "fixed here, can be undone",
	right = "already right",
	custom = "has other values (changed by hand?), left alone",
	empty = "has no actions; add the spell again from the module to get them",
};

local function plural(n, s)
	return n .. " " .. s .. (n == 1 and "" or "s");
end

local function durationText(t)
	return (t[1] == 0) and "no limit" or plural(t[1], (t[2] == "") and "round" or t[2]);
end

-- The changes of a fix, one text per change.
function changeTexts(rFix)
	local a = {};
	for _, r in ipairs(rFix.lines or {}) do
		local s = lineText(r.old) .. "  ->  " .. lineText(r.new);
		if r.add then
			s = s .. ", plus a line " .. lineText(r.add);
		end
		table.insert(a, s);
	end
	if rFix.heal then
		table.insert(a, "damage " .. lineText(rFix.heal.old) .. "  ->  healing " .. lineText(rFix.heal.new)
			.. (rFix.heal.add and (" + " .. lineText(rFix.heal.add)) or ""));
	end
	for _, r in ipairs(rFix.fields or {}) do
		if r[1] == "targeting" then
			table.insert(a, "effects on: self  ->  target");
		else
			table.insert(a, (r[1] == "durmod" and "duration: " or "duration unit: ") .. (r[3] == "" and "round" or r[3]) .. "  ->  " .. r[4]
				.. (r.unit and (" " .. r.unit .. "s") or ""));
		end
	end
	if rFix.duration then
		local aOld = {};
		for _, t in ipairs(rFix.duration.old) do
			table.insert(aOld, durationText(t));
		end
		table.insert(a, "duration: " .. table.concat(aOld, " or ") .. "  ->  " .. durationText(rFix.duration.new));
	end
	for _, tAction in ipairs(rFix.actions or {}) do
		table.insert(a, "adds the effect " .. tAction.label);
	end
	for _, r in ipairs(rFix.effects or {}) do
		table.insert(a, "effect: " .. r[1] .. "  ->  " .. (r[2] or "(removed)"));
	end
	if rFix.add then
		table.insert(a, "adds the effect " .. rFix.add);
	end
	for _, r in ipairs(rFix.skills or {}) do
		table.insert(a, r[1] .. ": misc +" .. r[2] .. "  ->  0 (the effect replaces it)");
	end
	for _, r in ipairs(rFix.labels or {}) do
		table.insert(a, "effect: " .. r[1] .. "  ->  " .. r[2]);
	end
	if rFix.half then
		table.insert(a, "save: no damage on a success  ->  basic save, half damage on a success");
	end
	if rFix.save then
		table.insert(a, "adds the missing " .. string.upper(string.sub(rFix.save, 1, 1)) .. string.sub(rFix.save, 2) .. " save");
	end
	return a;
end

function rowDetail(row)
	local a = { row.name };
	for _, rFix in ipairs(row.fixes) do
		for _, s in ipairs(changeTexts(rFix)) do
			table.insert(a, "   " .. s);
		end
		if rFix.note then
			table.insert(a, "   " .. rFix.note);
		end
	end
	table.insert(a, "On your sheet:");
	for _, e in ipairs(row.entries) do
		table.insert(a, "   " .. e.place .. (e.hidden and " (Heightened Cast copy)" or "") .. ": " .. STATE_DETAIL[e.state]
			.. ((e.node and e.state == "fixed" and isEditedSince(e.node)) and "; you changed it since" or ""));
	end
	return table.concat(a, "\n");
end

function checkChar(nodeChar)
	if not nodeChar then
		return "The character is no longer there.";
	end
	if not canEdit(nodeChar) then
		return "This is not your character; nothing changed.";
	end
	if not isEnabled(nodeChar) then
		return "Off for " .. charName(nodeChar) .. "; /" .. SLASH .. " on switches it on.";
	end
	return nil;
end

-- Corrects one entry; if it was updated from the module before, that update stays known as unchanged.
local function correctEntry(rFix, node)
	local bSign = DB.getValue(node, "sr_sig", "") ~= "" and not SheetRefresh.isEditedSince(node);
	local bDone = applyToEntry(rFix, node);
	if bDone and bSign then
		SheetRefresh.sign(node);
	end
	return bDone;
end

-- After an update from the module: corrects the known errors in these entries (set of paths). Returns how many.
function correctNodes(nodeChar, tPaths)
	local n = 0;
	for _, row in ipairs(getRows(nodeChar)) do
		for _, e in ipairs(row.entries) do
			if e.node and tPaths[DB.getPath(e.node)] and not e.fix.optional and correctEntry(e.fix, e.node) then
				n = n + (e.hidden and 0 or 1);
			end
		end
	end
	return n;
end

function editedText(aNames)
	return "You changed " .. table.concat(aNames, ", ") .. " after the fix. Undo would lose that. Press Undo again to do it anyway.";
end

-- tNames: set of spell names (row.name). Both return a message and the number of lines; undo returns in
-- between whether it wants a confirmation (entries changed after the fix), unless bForce.
function applyFixes(nodeChar, tNames)
	local sErr = checkChar(nodeChar);
	if sErr then
		return sErr, 0;
	end
	local nSpells, nCopies = 0, 0;
	for _, row in ipairs(getRows(nodeChar)) do
		if tNames[row.name] and row.wrong > 0 then
			nSpells = nSpells + 1;
			for _, e in ipairs(row.entries) do
				local bDone;
				if e.node then
					bDone = correctEntry(e.fix, e.node);
				else
					bDone = applyChar(e.fix, nodeChar);
				end
				if bDone and not e.hidden then
					nCopies = nCopies + 1;
				end
			end
		end
	end
	if nSpells == 0 then
		return "Nothing to apply: tick a line marked \"To fix\".", 0;
	end
	return "Fixed " .. plural(nSpells, "thing") .. " (" .. nCopies .. (nCopies == 1 and " place" or " places") .. " on the sheet). Undo takes it back.", nSpells;
end

function undoFixes(nodeChar, tNames, bForce)
	local sErr = checkChar(nodeChar);
	if sErr then
		return sErr, false, 0;
	end
	local aNodes, aChar, aEdited, nSpells = {}, {}, {}, 0;
	for _, row in ipairs(getRows(nodeChar)) do
		if tNames[row.name] and row.fixed > 0 then
			nSpells = nSpells + 1;
			local bEdited = false;
			for _, e in ipairs(row.entries) do
				if not e.node then
					table.insert(aChar, e.fix);
				elseif DB.getValue(e.node, "sf_sig", "") ~= "" then
					table.insert(aNodes, e.node);
					-- With an update from the module before it, Undo also puts back text and effects.
					bEdited = bEdited or isEditedSince(e.node) or (SheetRefresh ~= nil and SheetRefresh.isEditedSince(e.node));
				end
			end
			if bEdited then
				table.insert(aEdited, row.name);
			end
		end
	end
	if nSpells == 0 then
		return "Nothing to undo: tick a line marked \"Fixed\".", false, 0;
	end
	if #aEdited > 0 and not bForce then
		return editedText(aEdited), true, 0;
	end
	for _, node in ipairs(aNodes) do
		if DB.getChild(node, "sr_undo") then
			SheetRefresh.undoEntry(nodeChar, node); -- updated from the module before: back to the very first state
		else
			undoEntry(node);
		end
	end
	local sRemarks = "";
	for _, rFix in ipairs(aChar) do
		local sRemark = undoChar(rFix, nodeChar);
		if sRemark then
			sRemarks = sRemarks .. " " .. sRemark;
		end
	end
	return "Undone: " .. plural(nSpells, "thing") .. " back to the original values." .. sRemarks, false, nSpells;
end

--
-- Window and commands
--

function openWindow(nodeChar)
	local w = Interface.openWindow("spell_fixes", "");
	if w and w.setCharacter then
		w.setCharacter(DB.getPath(nodeChar));
	end
	return w;
end

local function getCharacter(sName)
	if not Session.IsHost then
		local sId = User.getCurrentIdentity();
		local nodeChar = (sId or "") ~= "" and DB.findNode("charsheet." .. sId) or nil;
		if nodeChar then
			return nodeChar;
		end
		return nil, "select your character (chat identity) first.";
	end
	if sName ~= "" then
		local aFound = {};
		for _, nodeChar in pairs(DB.getChildList("charsheet")) do
			local s = string.lower(DB.getValue(nodeChar, "name", ""));
			if s == sName then
				return nodeChar;
			end
			if string.find(s, sName, 1, true) then
				table.insert(aFound, nodeChar);
			end
		end
		if #aFound == 1 then
			return aFound[1];
		end
		return nil, (#aFound == 0 and "no" or "more than one") .. " character matches \"" .. sName .. "\". /" .. SLASH .. " help lists the commands.";
	end
	local nodeCT = CombatManager.getActiveCT();
	if nodeCT then
		local rActor = ActorManager.resolveActor(nodeCT);
		local nodeActive = rActor and ActorManager.isPC(rActor) and ActorManager.getCreatureNode(rActor) or nil;
		-- A combat tracker entry can outlive its character (deleted and imported again): skip it then.
		if nodeActive and DB.findNode(DB.getPath(nodeActive)) then
			return nodeActive;
		end
	end
	local aFound = {};
	for _, nodeChar in pairs(DB.getChildList("charsheet")) do
		if #getRows(nodeChar) > 0 then
			table.insert(aFound, nodeChar);
		end
	end
	if #aFound == 1 then
		return aFound[1];
	end
	return nil, "GM: which character? Type /" .. SLASH .. " and the name, or make the PC the active combatant.";
end

local HELP = {
	"Character Fixes: corrects spells, items, feats and effects on your sheet that are known to be wrong in the modules, and updates copies that are older than the loaded modules. Off by default. Commands:",
	"/" .. SLASH .. "  open the window: tick lines, then Apply or Undo; switches Character Fixes on for your character. Entries you changed yourself are left alone",
	"/" .. SLASH .. " on | off  switch it on or off for your character (other characters are never changed); off keeps the fixes you applied",
	"/" .. SLASH .. " and a name  GM: for this character, also /" .. SLASH .. " on Alice",
};

function onSlashCommand(_, sParams)
	local sCmd = string.lower(trim(sParams));
	-- "/fix alice", "/fix on alice"
	local sName = "";
	local sFirst, sRest = string.match(sCmd, "^(%S+)%s*(.*)$");
	if sFirst == "on" or sFirst == "off" then
		sCmd, sName = sFirst, sRest;
	elseif sCmd ~= "help" and sCmd ~= "?" and Session.IsHost then
		sCmd, sName = "", sCmd;
	end
	if sCmd ~= "" and sCmd ~= "on" and sCmd ~= "off" then
		for _, s in ipairs(HELP) do
			say(s);
		end
		return;
	end
	local nodeChar, sErr = getCharacter(sName);
	if not nodeChar then
		say(sErr);
		return;
	end
	if sCmd ~= "" then
		say(setEnabled(nodeChar, sCmd == "on"));
		return;
	end
	if not isEnabled(nodeChar) then
		if DB.getValue(nodeChar, "sf_enabled", -1) ~= -1 then
			say("off for " .. charName(nodeChar) .. "; /" .. SLASH .. " on switches it on again.");
			return;
		end
		say(setEnabled(nodeChar, true));
		if not isEnabled(nodeChar) then
			return;
		end
	end
	openWindow(nodeChar);
end

function onInit()
	Comm.registerSlashHandler(SLASH, onSlashCommand, "[on | off | help]");
end
