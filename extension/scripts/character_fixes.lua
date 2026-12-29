-- Character Fixes, the list in the window: known errors (spell_fixes.lua) and entries that differ from the loaded
-- modules (sheet_refresh.lua) together. An outdated entry is updated first; if the module's version has a known
-- error, that is corrected in the same step, and one Undo takes back both.

local _rReport = nil;

local COLORS = { wrong = "FFA00000", missing = "FFA00000", differs = "FF9C5700", otherbook = "FF1F3F7F", fixed = "FF206020", updated = "FF206020" };

local OTHER_TEXT = {
	[true] = "\nThe loaded module has other values than this fix, perhaps your GM's own correction. Tick this line for the fix, or the \"Differs\" or \"Outdated\" line of the same name for the module's values, not both.",
	[false] = "\nThe loaded module has other values than this fix, perhaps your GM's own correction. To take those instead: Undo, then tick the \"Differs\" or \"Outdated\" line of the same name.",
};

local function plural(n, s)
	return n .. " " .. s .. (n == 1 and "" or "s");
end

-- { key, name, copies, state, color, change, detail(), cantick, ticked, intickall }
-- tModule: { [path of an entry] = its line and record from SheetRefresh }
local function knownRow(row, tModule)
	local aText = {};
	-- The library holds other values than the fix: the GM's own correction, or a newer module. The player chooses.
	local bOther = false;
	for _, e in ipairs(row.entries) do
		local r = e.node and tModule[DB.getPath(e.node)];
		bOther = bOther or (r ~= nil and r.record ~= nil and (e.state == "wrong" or e.state == "fixed") and SpellFixes.moduleHasOther(e.fix, r.record.node));
	end
	for _, rFix in ipairs(row.fixes) do
		for _, s in ipairs(SpellFixes.changeTexts(rFix)) do
			table.insert(aText, s);
		end
	end
	return { key = "known|" .. row.name, name = row.name, copies = row.shown, state = SpellFixes.STATE_TEXT[row.state], color = COLORS[row.state],
		change = (aText[1] or "") .. (#aText > 1 and ("  (+" .. (#aText - 1) .. " more)") or ""), detail = function() return SpellFixes.rowDetail(row) .. (bOther and OTHER_TEXT[row.wrong > 0] or "") end,
		cantick = row.wrong > 0 or row.fixed > 0, ticked = row.wrong > 0 and not row.optional and not bOther,
		intickall = (row.wrong == 0 or not (row.optional or bOther)) };
end

local function refreshRow(row)
	local nCopies = 0;
	for _, e in ipairs(row.entries) do
		nCopies = nCopies + (e.hidden and 0 or 1);
	end
	return { key = row.key, name = row.name, copies = nCopies, state = SheetRefresh.STATE_TEXT[row.state], color = COLORS[row.state],
		change = SheetRefresh.rowShort(row), detail = function() return SheetRefresh.rowDetail(row) end,
		cantick = row.canupdate or row.canundo, ticked = row.canupdate and row.important and row.ticked, intickall = (row.canupdate and row.ticked) or row.canundo };
end

-- bAll: also what needs no action. bReuse: don't search the modules again.
function getRows(nodeChar, bAll, bReuse)
	local aRows = {};
	_rReport = SheetRefresh.check(nodeChar, bReuse);
	local tModule = {};
	for _, row in ipairs(_rReport.rows) do
		for _, e in ipairs(row.entries) do
			tModule[DB.getPath(e.node)] = { record = e.record, canupdate = row.canupdate };
		end
	end
	for _, row in ipairs(SpellFixes.getRows(nodeChar)) do
		-- "No actions" is left out if the update from the module, listed below, brings them.
		local bUpdate = row.state == "empty";
		for _, e in ipairs(row.entries) do
			bUpdate = bUpdate and e.node ~= nil and (tModule[DB.getPath(e.node)] or {}).canupdate == true;
		end
		if not bUpdate then
			table.insert(aRows, knownRow(row, tModule));
		end
	end
	for _, row in ipairs(_rReport.rows) do
		-- "fixed" has a line as a known error already.
		if row.state ~= "fixed" and (bAll or row.important or row.canundo) then
			table.insert(aRows, refreshRow(row));
		end
	end
	return aRows;
end

function summary()
	return _rReport and SheetRefresh.summary(_rReport) or "";
end

function uncheckedText()
	if not _rReport then
		return "";
	end
	return SheetRefresh.summary(_rReport) .. "\n" .. SheetRefresh.uncheckedText(_rReport)
		.. (Session.IsHost and "" or "\nPlayers may not see GM-only modules such as GM Core. The GM can check this character with /fix and its name.");
end

local function knownNames(tKeys)
	local t = {};
	for sKey in pairs(tKeys) do
		local sName = string.match(sKey, "^known|(.*)$");
		if sName then
			t[sName] = true;
		end
	end
	return t;
end

function apply(nodeChar, tKeys)
	local sErr = SpellFixes.checkChar(nodeChar);
	if sErr then
		return sErr;
	end
	local nUpdated, tPaths = SheetRefresh.applyRows(nodeChar, tKeys);
	if nUpdated == 0 then
		local s, nFixed = SpellFixes.applyFixes(nodeChar, knownNames(tKeys));
		return (nFixed == 0) and "Nothing to apply: tick a line marked \"To fix\", \"Outdated\" or \"Differs\"." or s;
	end
	local nCorrected = SpellFixes.correctNodes(nodeChar, tPaths);
	local s = "Updated " .. plural(nUpdated, "thing") .. (nCorrected > 0 and (", " .. plural(nCorrected, "copy") .. " with a known error corrected") or "") .. ". ";
	s = string.gsub(s, "copys", "copies");
	local sFixed, nFixed = SpellFixes.applyFixes(nodeChar, knownNames(tKeys));
	return s .. ((nFixed > 0) and sFixed or "Undo takes it back.");
end

-- Returns a message, and whether it wants a confirmation (changed since), unless bForce.
function undo(nodeChar, tKeys, bForce)
	local sErr = SpellFixes.checkChar(nodeChar);
	if sErr then
		return sErr, false;
	end
	local aNodes, aEdited, nRows = SheetRefresh.undoNodes(nodeChar, tKeys);
	if #aEdited > 0 and not bForce then
		return SpellFixes.editedText(aEdited), true;
	end
	local s, bAsk, nFixed = SpellFixes.undoFixes(nodeChar, knownNames(tKeys), bForce);
	if bAsk then
		return s, true;
	end
	for _, node in ipairs(aNodes) do
		SheetRefresh.undoEntry(nodeChar, node);
	end
	if nRows == 0 then
		return (nFixed == 0) and "Nothing to undo: tick a line marked \"Fixed\" or \"Updated\"." or s, false;
	end
	return "Undone: " .. plural(nRows, "update") .. ". " .. ((nFixed > 0) and s or ""), false;
end
