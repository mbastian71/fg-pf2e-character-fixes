-- Outdated entries: compares the entries of a character sheet with the same entries in the loaded modules,
-- and brings the ones the player ticks up to date.
--
-- Adding a feat, item or spell copies the module record to the sheet; a later module update doesn't reach
-- that copy. This script contains no module content; it can only compare with what is loaded.
--
-- FG doesn't record who changed a copy, so a difference is either a module update or somebody's own edit.
-- Only entries that lack nothing but their actions are ticked for the player.
--
-- An update writes into the existing entry (name, notes, count, prepared spells stay): actions, rules text, and
-- automation if it only consists of permanent effects. Other automation (feats, choices, proficiencies...) can't be
-- taken back reliably, so it is only reported. sr_undo on the entry holds the old values, sr_sig what it looked like
-- afterwards.

-- Where modules keep the records. A pair is { list of parents, list inside each parent }.
local SOURCES = {
	feat = { "feat", "reference.feats" },
	item = { "item", "reference.equipment", "reference.weapon", "reference.armor", "reference.magicitems", "reference.newitems" },
	spell = { "spell", "reference.spells", "spelldesc" },
	feature = { { "class", "classfeatures" }, { "reference.classes", "classfeatures" }, "lookupdata", "reference.lookupdata",
		{ "lookupdata", "lookupdata_features" }, { "reference.lookupdata", "lookupdata_features" } },
	trait = { { "race", "racialtraits" }, { "reference.races", "racialtraits" }, { "ancestries", "racialtraits" }, { "reference.ancestries", "racialtraits" },
		"lookupdata", "reference.lookupdata", { "lookupdata", "lookupdata_features" }, { "reference.lookupdata", "lookupdata_features" } },
};

-- Rules values that are compared besides automation and actions. Everything else (count, notes, prepared
-- spells...) belongs to the character.
local TEXTS = {
	feat = { "level", "traits", "prerequisites", "frequency", "trigger", "requirements", "effectsbenefits", "special" },
	item = { "level", "traits", "bulk", "activation", "frequency", "trigger", "description", "howtouse", "effect", "damage", "ac" },
	spell = { "traits", "traditions", "cast", "casting", "range", "targets", "area", "duration", "savingthrow", "trigger", "requirements",
		"effects", "critsuccess", "success", "failure", "critfailure", "heightened" },
	feature = { "text" },
	trait = { "text" },
};
-- What the character may have changed for good reasons (runes, own Bulk): compared, but never written.
local KEEP = { item = { level = true, traits = true, bulk = true, damage = true, ac = true } };
-- Fields of an action that say nothing about what it does.
local IGNORE = { order = true, includeinminlist = true, applyusage = true, dataversion = true, name = true, locked = true };

-- Order in the list. The first ones are always shown, the rest only with "Show all".
local ORDER = { missing = 1, differs = 2, otherbook = 3, own = 4, text = 5, fixed = 6, updated = 7 };
local IMPORTANT = { missing = true, differs = true, otherbook = true };
STATE_TEXT = { missing = "Outdated", differs = "Differs", otherbook = "Other book", own = "Own values", text = "Text only", fixed = "Fixed", updated = "Updated" };

--
-- Helpers
--

local function trim(s)
	return (string.gsub(tostring(s or ""), "^%s*(.-)%s*$", "%1"));
end

-- Text without markup, for comparing.
local function plain(v)
	local s = tostring(v or "");
	s = string.gsub(s, "<[^>]*>", " ");
	s = string.gsub(s, "&#%d+;", " ");
	s = string.gsub(s, "&%a+;", " ");
	return trim((string.gsub(s, "%s+", " ")));
end

-- For rules text: letters and digits only, so that quotes, dashes and line breaks don't count.
local function letters(v)
	return string.lower((string.gsub(plain(v), "[^%w%+%-]", "")));
end

local GRADES = { minor = true, lesser = true, moderate = true, greater = true, major = true, ["true"] = true };

-- Name with the usual additions of players and of FG removed, most exact form first.
local function nameForms(s)
	local aForms, tSeen = {}, {};
	local function add(x)
		x = string.lower(trim(string.gsub(x, "%s+", " ")));
		if x ~= "" and not tSeen[x] then
			tSeen[x] = true;
			table.insert(aForms, x);
		end
	end
	s = tostring(s or "");
	add(s);
	local n;
	-- "*(S) [W] Name", "Name [Master at 17]"
	s = string.gsub(s, "^[%s%*]*", "");
	repeat
		s, n = string.gsub(s, "^%([^()][^()]?[^()]?%)%s*", "");
		if n == 0 then
			s, n = string.gsub(s, "^%[[^%[%]]*%]%s*", "");
		end
	until n == 0;
	s = string.gsub(s, "%s*%[[^%[%]]*%]%s*$", "");
	s = string.gsub(s, "%s*%*+%s*$", "");
	add(s);
	add((string.gsub(s, "^[Hh]eritage%s*[%-:]%s*", "")));
	-- "Healing Potion, greater", "Healing Potion (Greater)": modules write "Healing Potion - Greater".
	local sBase, sGrade = string.match(s, "^(.-)%s*[,%(]%s*(%a+)%)?%s*$");
	if sGrade and GRADES[string.lower(sGrade)] then
		add(sBase .. " - " .. sGrade);
		return aForms; -- never compared with another grade
	end
	repeat
		s, n = string.gsub(s, "%s*%([^()]*%)%s*$", "");
	until n == 0;
	add(s);
	return aForms;
end

-- "Player Core - Pathfinder 2 ORC", "Player Core pg. 70" and "Player Core" are the same book.
function bookKey(s)
	s = " " .. string.lower(tostring(s or "")) .. " ";
	s = string.gsub(s, "%s+pgs?%.?%s*%d.*$", " ");
	s = string.gsub(s, "%-%s*pathfinder 2 orc", " ");
	s = string.gsub(s, "^%s*pathfinder 2e? rpg%s*%-", " ");
	s = string.gsub(s, "^%s*pathfinder 2e?%s*%-", " ");
	s = string.gsub(s, "lost omens:", " ");
	s = string.gsub(s, "&", " and ");
	s = string.gsub(s, "[^%w%s]", " ");
	return trim((string.gsub(s, "%s+", " ")));
end

function bookName(s)
	return trim((string.gsub(s, "%s*%-%s*Pathfinder 2 ORC", "")));
end

local function automation(node)
	return plain(DB.getValue(node, "automation", ""));
end

local function isEmpty(v)
	return v == nil or v == "" or v == 0;
end

-- All values below an action as sorted texts. Empty and zero values count as not set.
local function signature(node, sPrefix, aOut)
	for sName, nodeChild in pairs(DB.getChildren(node) or {}) do
		local sType = DB.getType(nodeChild);
		if not IGNORE[sName] then
			if sType == "node" then
				if string.match(sName, "^id%-") then
					-- One line of damage or healing: keep its values together.
					local a = signature(nodeChild, "", {});
					table.sort(a);
					if #a > 0 then
						table.insert(aOut, "[" .. table.concat(a, ", ") .. "]");
					end
				else
					signature(nodeChild, sPrefix, aOut);
				end
			else
				local v = DB.getValue(nodeChild);
				if type(v) == "table" then
					local a = {};
					for _, x in ipairs(v) do
						-- "2d6" is the same as "d6", "d6"
						local sCount, sDie = string.match(tostring(x), "^(%d*)(d%d+)$");
						for _ = 1, tonumber(sCount) or 1 do
							table.insert(a, sDie or tostring(x));
						end
					end
					table.sort(a);
					v = table.concat(a, "+");
				end
				if type(v) == "number" and v == math.floor(v) then
					v = string.format("%d", v);
				end
				if not isEmpty(v) and v ~= "0" and not (sName == "statmult" and v == "1") then -- 1 is the default
					table.insert(aOut, sPrefix .. sName .. "=" .. plain(v));
				end
			end
		end
	end
	return aOut;
end

-- { signature of each action }, sorted.
local function actions(node)
	local aResult = {};
	for _, nodeAction in pairs(DB.getChildList(node, "actions")) do
		local a = signature(nodeAction, "", {});
		if #a > 0 then
			table.sort(a);
			-- "effect: Slowed: 1; durmod=1; ..."
			local sLabel, aRest = "", {};
			for _, s in ipairs(a) do
				if string.match(s, "^label=") then
					sLabel = string.sub(s, 7);
				elseif not string.match(s, "^type=") then
					table.insert(aRest, s);
				end
			end
			local s = DB.getValue(nodeAction, "type", "?") .. ": " .. sLabel;
			table.insert(aResult, trim(s .. ((sLabel ~= "" and #aRest > 0) and "; " or "") .. table.concat(aRest, "; ")));
		end
	end
	table.sort(aResult);
	return aResult;
end

--
-- The sheet
--

local function forEachEntry(nodeChar, fn)
	for _, node in pairs(DB.getChildList(nodeChar, "featlist")) do
		fn(node, "feat", "Feats");
	end
	for _, node in pairs(DB.getChildList(nodeChar, "specialabilitylist")) do
		fn(node, "feature", "Features");
	end
	for _, node in pairs(DB.getChildList(nodeChar, "traitlist")) do
		fn(node, "trait", "Ancestry");
	end
	for _, node in pairs(DB.getChildList(nodeChar, "inventorylist")) do
		if not LibraryData or LibraryData.getIDState("item", node) then -- not what the GM left unidentified
			fn(node, "item", "Inventory");
		end
	end
	for _, nodeSet in pairs(DB.getChildList(nodeChar, "activityset")) do
		for _, nodeSection in pairs(DB.getChildList(nodeSet, "sections")) do
			for _, node in pairs(DB.getChildList(nodeSection, "activities")) do
				local sType = DB.getValue(node, "recordtype", "");
				if sType == "feat" or sType == "item" then
					fn(node, sType, "Actions tab", true);
				end
			end
		end
	end
	for _, nodeClass in pairs(DB.getChildList(nodeChar, "spellset")) do
		-- hc_levels: Heightened Cast's hidden copies, which would bring the old values back at the next rest.
		for _, sRoot in ipairs({ "levels", "hc_levels" }) do
			for _, nodeLevel in pairs(DB.getChildList(nodeClass, sRoot)) do
				for _, node in pairs(DB.getChildList(nodeLevel, "spells")) do
					fn(node, "spell", string.format("%s, rank %s", DB.getValue(nodeClass, "label", "Spells"),
						string.match(DB.getName(nodeLevel) or "", "%d+") or "?"), false, sRoot == "hc_levels");
				end
			end
		end
	end
end

--
-- The modules
--

-- { [type] = { [name] = { { node, book, parent, module } } } } for the names in tWanted[type].
local function findRecords(tWanted)
	local tFound, tModules, tBooks = {}, {}, {};
	for sType, tNames in pairs(tWanted) do
		tFound[sType] = {};
		local function look(node, sParent, sParentBook)
			local sModule = DB.getModule(node) or "";
			if sModule == "" then
				return; -- the campaign's own records are no reference
			end
			tModules[sModule] = true;
			local sName = string.lower(trim(string.gsub(DB.getValue(node, "name", ""), "%s+", " ")));
			local sSource = DB.getValue(node, "source", "");
			if sSource ~= "" and not tBooks[sSource] then
				tBooks[sSource] = true;
				tBooks["key " .. bookKey(sSource)] = true;
			end
			if tNames[sName] then
				tFound[sType][sName] = tFound[sType][sName] or {};
				table.insert(tFound[sType][sName], { node = node, path = DB.getPath(node), parent = sParent, module = sModule,
					book = sSource ~= "" and sSource or sParentBook or "" });
			end
		end
		for _, vSource in ipairs(SOURCES[sType]) do
			local bNested = type(vSource) == "table";
			for _, node in pairs(DB.getChildrenGlobal(bNested and vSource[1] or vSource) or {}) do
				if bNested then
					for _, nodeSub in pairs(DB.getChildList(node, vSource[2])) do
						look(nodeSub, DB.getValue(node, "name", ""), DB.getValue(node, "source", ""));
					end
				else
					look(node);
				end
			end
		end
	end
	return tFound, tModules, tBooks;
end

-- How a copy differs from one module record: { state, diffs = { { what, sheet, module } }, weight }
local function compare(rEntry, rRecord)
	local aDiffs = {};
	local bMissing, bDiffers, bOwn = false, false, false;
	local function look(sWhat, vOld, vNew, sOld, sNew)
		if vOld == vNew then
			return;
		end
		if vOld == "" then
			bMissing = true;
		elseif vNew == "" then
			bOwn = true;
		else
			bDiffers = true;
		end
		table.insert(aDiffs, { what = sWhat, sheet = sOld, module = sNew });
	end
	if not rEntry.activity and not rEntry.skipautomation then
		local sOld, sNew = automation(rEntry.node), automation(rRecord.node);
		look("Automation", sOld, sNew, sOld, sNew);
	end
	local aOld, aNew = actions(rEntry.node), actions(rRecord.node);
	if #aNew == 0 and rEntry.type == "spell" then
		-- FG itself writes a cast (and what it can read from the text) for a spell without actions.
		aOld = {};
	end
	look("Actions", table.concat(aOld, "\n"), table.concat(aNew, "\n"), aOld, aNew);
	local aText = {};
	if not rEntry.activity then
		for _, sField in ipairs(TEXTS[rEntry.type]) do
			local vNew = letters(DB.getValue(rRecord.node, sField, ""));
			if vNew ~= "" and vNew ~= "0" and vNew ~= letters(DB.getValue(rEntry.node, sField, "")) then
				table.insert(aText, sField);
			end
		end
	end
	local sState = (bMissing and "missing") or (bDiffers and "differs") or (bOwn and "own") or (#aText > 0 and "text") or nil;
	return { state = sState, diffs = aDiffs, texts = aText, record = rRecord, weight = sState and ORDER[sState] or 99 };
end

-- The verdict for one entry: a result of compare(), { state = "otherbook" }, or nil and "current" or "unchecked".
local function judge(rEntry, tFound)
	local aAll = nil;
	for _, sName in ipairs(rEntry.names) do
		aAll = tFound[rEntry.type][sName];
		if aAll then
			break;
		end
	end
	if not aAll then
		return nil, "unchecked";
	end
	local sBook, sParent = bookKey(rEntry.source), string.lower(rEntry.parent);
	local aSame, tOther = {}, {};
	for _, r in ipairs(aAll) do
		local bSame;
		if r.parent and sParent ~= "" then
			-- Class features and ancestry traits name their class or ancestry instead of a book.
			bSame = string.lower(trim(r.parent)) == sParent;
		elseif rEntry.type == "trait" or rEntry.lookup then
			bSame = true; -- heritages, bloodlines...: the sheet names the ancestry or class, the module a book
		else
			bSame = sBook == "" or bookKey(r.book) == sBook;
		end
		if bSame then
			table.insert(aSame, r);
		elseif bookKey(r.book) ~= "" then
			tOther[bookKey(r.book)] = r;
		end
	end
	if #aSame == 0 then
		if rEntry.type == "feature" or rEntry.type == "trait" or rEntry.activity then
			return nil, "unchecked";
		end
		local aBooks, rBest = {}, nil;
		for _, r in pairs(tOther) do
			table.insert(aBooks, bookName(r.book));
			local rResult = compare(rEntry, r);
			if not rBest or rResult.weight < rBest.weight or (rResult.weight == rBest.weight and r.book < rBest.record.book) then
				rBest = rResult;
			end
		end
		table.sort(aBooks);
		if #aBooks == 0 then
			return nil, "unchecked";
		end
		-- A backpack is a backpack: ordinary gear counts only if the other book's has automation or actions.
		local bMinor = rEntry.type == "item" and DB.getValue(rEntry.node, "level", 0) == 0 and #rBest.diffs == 0;
		return { state = "otherbook", diffs = rBest.diffs, texts = {}, books = aBooks, record = rBest.record, minor = bMinor };
	end
	-- A book can be loaded twice (the free ORC module and the full one). Something missing counts in any
	-- case; otherwise one match is enough.
	local rBest, bCurrent = nil, false;
	for _, r in ipairs(aSame) do
		local rResult = compare(rEntry, r);
		if not rResult.state then
			bCurrent = true;
		elseif not rBest or rResult.weight < rBest.weight then
			rBest = rResult;
		end
	end
	if bCurrent and not (rBest and rBest.state == "missing") then
		return nil, "current";
	end
	return rBest;
end

local EFFECT_TYPES = { feat = { char = true }, feature = { char = true }, trait = { char = true }, item = { equip = true, equipped = true, item = true, carry = true, carried = true } };

-- Does an automation text consist of permanent effects only? Those can be removed and added again.
local function onlyEffects(sAutomation, sType)
	local bOnly = true;
	local sRest = string.gsub(sAutomation, "%[([^%[%]]*)%]", function(s)
		local sKind = string.match(s, "^%s*[Ee][Ff][Ff][Ee][Cc][Tt]%s+(%w+)%s+%S");
		if not (sKind and EFFECT_TYPES[sType] and EFFECT_TYPES[sType][string.lower(sKind)]) then
			bOnly = false;
		end
		return "";
	end);
	return bOnly and trim(sRest) == "";
end

-- What an update would write: { actions, automation, texts, any, blocked, safe }
local function plan(rEntry, rResult)
	local rPlan = { texts = {}, safe = true };
	if rResult.state == "missing" or rResult.state == "differs" or rResult.state == "text" then
		for _, d in ipairs(rResult.diffs) do
			if #d.module > 0 then -- what only the sheet has is the player's own
				if d.what == "Actions" then
					rPlan.actions = true;
					rPlan.safe = rPlan.safe and #d.sheet == 0;
				elseif onlyEffects(d.sheet, rEntry.type) and onlyEffects(d.module, rEntry.type) then
					rPlan.automation = true;
					rPlan.safe = false;
				else
					rPlan.blocked = true;
				end
			end
		end
		for _, sField in ipairs(rResult.texts) do
			if not (KEEP[rEntry.type] and KEEP[rEntry.type][sField]) then
				table.insert(rPlan.texts, sField);
				-- The player may have written notes into it, or it is just the older text: nobody can tell.
				rPlan.safe = false;
			end
		end
	end
	rPlan.any = rPlan.actions or rPlan.automation or #rPlan.texts > 0;
	return rPlan;
end

-- Labels of effects in a module's automation that the character already has without a link to the entry: made by hand.
local function unlinked(nodeChar, rResult)
	local a = {};
	local tNew = {};
	for _, d in ipairs(rResult.diffs) do
		if d.what == "Automation" then
			for sLabel in string.gmatch(d.module, "%[%s*[Ee][Ff][Ff][Ee][Cc][Tt]%s+%w+%s+([^%[%]]*)%]") do
				tNew[trim(sLabel)] = true;
			end
		end
	end
	for _, nodeEffect in pairs(DB.getChildList(nodeChar, "effects")) do
		local sLabel = trim(DB.getValue(nodeEffect, "label", ""));
		local _, sRecord = DB.getValue(nodeEffect, "effectsourcelink", "", "");
		local sShort = string.match(sRecord or "", "^%.%.%.%.(.+)$");
		local bLinked = (sRecord or "") ~= "" and (sShort and DB.getChild(nodeChar, sShort) or (not sShort and DB.findNode(sRecord)));
		if tNew[sLabel] and not bLinked then
			table.insert(a, sLabel);
		end
	end
	return a;
end

local function canUpdate(rEntry, rResult)
	local rPlan = plan(rEntry, rResult);
	return rPlan.actions or rPlan.automation;
end

-- The last search. A module can be closed in the meantime; then its records are gone.
local _tLast = nil;
local function stillThere(tFound)
	for _, tNames in pairs(tFound) do
		for _, aRecords in pairs(tNames) do
			for _, r in ipairs(aRecords) do
				if not DB.findNode(r.path) then
					return false;
				end
			end
		end
	end
	return true;
end

-- { rows, total, current, unchecked = { [book] = n }, notfound = { names }, modules = n }
-- unchecked: the book isn't loaded. notfound: it is, but has no entry of this name.
-- row: { name, type, state, results, places }. Equal copies (a spell at several ranks) share a row.
-- bReuse: right after an update or Undo, without searching all modules again.
function check(nodeChar, bReuse)
	local rReport = { rows = {}, total = 0, current = 0, unchecked = {}, notfound = {}, modules = 0 };
	if not nodeChar then
		return rReport;
	end
	local aEntries, tWanted = {}, {};
	local tKnown = SpellFixes and SpellFixes.knownNodes(nodeChar) or {};
	forEachEntry(nodeChar, function(node, sType, sPlace, bActivity, bHidden)
		local sName = trim(DB.getValue(node, "name", ""));
		if sName == "" then
			return;
		end
		local sSource = DB.getValue(node, "source", "");
		local sParent = "";
		if sType == "feature" then
			sParent = DB.getValue(node, "classname", "");
			sParent = sParent ~= "" and sParent or sSource;
		elseif sType == "trait" then
			sParent = sSource;
		end
		local r = { node = node, type = sType, place = sPlace, name = sName, names = nameForms(sName), activity = bActivity, hidden = bHidden,
			source = sSource, parent = trim(sParent), lookup = DB.getValue(node, "lookupdatatype", "") ~= "" };
		-- Its automation is the business of a known fix, which also removes bonuses entered by hand.
		local rKnown = tKnown[DB.getPath(node)];
		r.skipautomation = rKnown and rKnown.char;
		r.right = rKnown and rKnown.state == "right" and not rKnown.char;
		table.insert(aEntries, r);
		tWanted[sType] = tWanted[sType] or {};
		for _, s in ipairs(r.names) do
			tWanted[sType][s] = true;
		end
	end);
	local tFound, tModules, tBooks;
	if bReuse and _tLast and _tLast.path == DB.getPath(nodeChar) and stillThere(_tLast.found) then
		tFound, tModules, tBooks = _tLast.found, _tLast.modules, _tLast.books;
	else
		tFound, tModules, tBooks = findRecords(tWanted);
		_tLast = { path = DB.getPath(nodeChar), found = tFound, modules = tModules, books = tBooks };
	end
	for _ in pairs(tModules) do
		rReport.modules = rReport.modules + 1;
	end
	local tRows = {};
	for _, rEntry in ipairs(aEntries) do
		local bExtra = rEntry.activity or rEntry.hidden; -- a copy of something that has been counted already
		rReport.total = rReport.total + (bExtra and 0 or 1);
		local rResult, sWhy = judge(rEntry, tFound);
		if DB.getValue(rEntry.node, "sr_sig", "") ~= "" then
			-- Updated here. Listed again only if the module has changed once more.
			if not rResult or DB.getValue(rEntry.node, "sf_sig", "") ~= "" or (rResult.state ~= "missing" and rResult.state ~= "differs")
				or not canUpdate(rEntry, rResult) then
				rResult = { state = "updated", diffs = {}, texts = {} };
			end
		elseif rResult and rResult.state ~= "otherbook" and DB.getValue(rEntry.node, "sf_sig", "") ~= "" then
			rResult.state = "fixed";
		end
		if rResult then
			local rPlan = plan(rEntry, rResult);
			-- Heightened Cast's hidden copies are called "Bolt (Rank 3)" and belong to the line of "Bolt".
			local sRowName = string.lower(rEntry.hidden and (string.gsub(rEntry.name, "%s*%(Rank %d+%)$", "")) or rEntry.name);
			local aKey = { rEntry.type, sRowName, rResult.state };
			if not rEntry.activity then
				table.insert(aKey, table.concat(rResult.texts, ","));
				for _, d in ipairs(rResult.diffs) do
					table.insert(aKey, d.what .. (type(d.sheet) == "table" and table.concat(d.sheet, "\n") or d.sheet));
				end
			end
			local sKey = table.concat(aKey, "|");
			-- The copy on the Actions tab joins the line of its feat or item.
			local sShort = rEntry.type .. "|" .. sRowName .. "|" .. rResult.state;
			local row = tRows[sKey] or (rEntry.activity and tRows[sShort]) or nil;
			if not row then
				row = { key = "refresh|" .. sKey, name = rEntry.name, type = rEntry.type, state = rResult.state, result = rResult, source = rEntry.source,
					places = {}, count = 0, entries = {}, canupdate = false, canundo = false, ticked = rResult.state == "missing",
					important = (IMPORTANT[rResult.state] and not rResult.minor and not rEntry.right) or false };
				tRows[sKey] = row;
				tRows[sShort] = tRows[sShort] or row;
				table.insert(rReport.rows, row);
			end
			table.insert(row.places, rEntry.place .. (rEntry.hidden and " (Heightened Cast copy)" or ""));
			row.count = row.count + (bExtra and 0 or 1);
			table.insert(row.entries, { node = rEntry.node, type = rEntry.type, plan = rPlan, record = rResult.record, hidden = rEntry.hidden });
			row.canupdate = row.canupdate or rPlan.any;
			row.canundo = row.canundo or DB.getValue(rEntry.node, "sr_sig", "") ~= "";
			row.effects = row.effects or rPlan.automation;
			if rPlan.automation then
				row.unlinked = row.unlinked or unlinked(nodeChar, rResult);
			end
			row.replacestext = row.replacestext or ((rPlan.actions or rPlan.automation) and #rPlan.texts > 0);
			row.blocked = row.blocked or rPlan.blocked;
			-- Ticked for the player only if nothing of theirs can be lost or counted twice.
			row.ticked = row.ticked and rPlan.safe;
		elseif sWhy == "current" then
			rReport.current = rReport.current + (bExtra and 0 or 1);
		elseif bExtra then
			-- Nothing to report: its feat, item or spell has been counted already.
		elseif rEntry.source == "" or rEntry.type == "feature" or rEntry.type == "trait" or tBooks["key " .. bookKey(rEntry.source)] then
			table.insert(rReport.notfound, rEntry.name);
		else
			local s = rEntry.source;
			rReport.unchecked[s] = (rReport.unchecked[s] or 0) + 1;
		end
	end
	table.sort(rReport.rows, function(a, b)
		if a.state ~= b.state then
			return ORDER[a.state] < ORDER[b.state];
		end
		if a.name ~= b.name then
			return a.name < b.name;
		end
		return a.places[1] < b.places[1];
	end);
	return rReport;
end

--
-- Texts for the window
--

function rowShort(row)
	local a = {};
	if row.state == "otherbook" then
		table.insert(a, "now in " .. table.concat(row.result.books, ", "));
	end
	for _, d in ipairs(row.result.diffs) do
		local bNone = #d.sheet == 0;
		table.insert(a, d.what .. ((bNone and " missing") or (#d.module == 0 and " only on the sheet") or " differs"));
	end
	if #row.result.texts > 0 then
		table.insert(a, "rules text: " .. table.concat(row.result.texts, ", "));
	end
	return table.concat(a, "; ");
end

-- Of two action lists, only what isn't in both.
local function onlyIn(aThis, aOther)
	local tCount, aResult = {}, {};
	for _, s in ipairs(aOther) do
		tCount[s] = (tCount[s] or 0) + 1;
	end
	for _, s in ipairs(aThis) do
		if (tCount[s] or 0) > 0 then
			tCount[s] = tCount[s] - 1;
		else
			table.insert(aResult, s);
		end
	end
	return aResult;
end

local ADVICE = {
	missing = "The module has this, your copy doesn't: probably an older copy.",
	differs = "Either the module was updated, or somebody corrected this copy by hand. Compare before you tick it.",
	otherbook = "Not in the book it names, or that book isn't loaded, but another loaded book has it. It can be a newer version. Only reported.",
	own = "The copy has something the module lacks: usually added by hand. Nothing to do.",
	text = "Only the rules text differs; the automation is the same. Notes you wrote into it would be replaced.",
	fixed = "Corrected here as a known error. Leave it as it is.",
	updated = "Brought up to date here. Undo puts back everything as it was before, known errors corrected since included.",
};

function rowDetail(row)
	local a = { row.name .. "  (" .. (row.source ~= "" and row.source or "no book given") .. ")", ADVICE[row.state], "On the sheet: " .. table.concat(row.places, "; ") };
	if row.state == "otherbook" then
		table.insert(a, "Found in: " .. table.concat(row.result.books, ", "));
	end
	if row.effects then
		table.insert(a, "Adds a permanent effect. If you entered this bonus by hand (Misc of a skill, save, AC...), remove it there, or it counts twice.");
	end
	if row.unlinked and #row.unlinked > 0 then
		table.insert(a, "The character already has this effect, not linked to this entry: " .. table.concat(row.unlinked, "; ")
			.. ". Delete one of the two after the update, or it counts twice.");
	end
	if row.replacestext then
		table.insert(a, "The update also replaces the rules text (" .. table.concat(row.result.texts, ", ") .. "). Notes you wrote into it would be lost until Undo.");
	end
	if row.blocked then
		table.insert(a, "Its automation can't be updated here: remove the entry from the sheet and add it again from the module.");
	end
	if not row.result.record then
		return table.concat(a, "\n");
	end
	table.insert(a, "Compared with: " .. (row.result.record.book ~= "" and row.result.record.book or row.result.record.module));
	for _, d in ipairs(row.result.diffs) do
		if type(d.sheet) == "table" then
			for _, s in ipairs(onlyIn(d.sheet, d.module)) do
				table.insert(a, "Sheet, action: " .. s);
			end
			for _, s in ipairs(onlyIn(d.module, d.sheet)) do
				table.insert(a, "Module, action: " .. s);
			end
		else
			table.insert(a, "Sheet, automation: " .. (d.sheet ~= "" and d.sheet or "none"));
			table.insert(a, "Module, automation: " .. (d.module ~= "" and d.module or "none"));
		end
	end
	if #row.result.texts > 0 then
		table.insert(a, "Different rules text: " .. table.concat(row.result.texts, ", "));
	end
	return table.concat(a, "\n");
end

function summary(rReport)
	if rReport.modules == 0 then
		return "No module with feats, items or spells is loaded. Open the modules first (Library > Modules).";
	end
	local nImportant, nOther, nUnchecked = 0, 0, 0;
	for _, row in ipairs(rReport.rows) do
		if row.important then
			nImportant = nImportant + row.count;
		else
			nOther = nOther + row.count;
		end
	end
	for _, n in pairs(rReport.unchecked) do
		nUnchecked = nUnchecked + n;
	end
	return string.format("%d entries: %d to look at, %d minor, %d current, %d not checked.", rReport.total, nImportant, nOther, rReport.current,
		nUnchecked + #rReport.notfound);
end

function uncheckedText(rReport)
	local a = {};
	for s, n in pairs(rReport.unchecked) do
		table.insert(a, { s = s, n = n });
	end
	table.sort(a, function(x, y)
		if x.n ~= y.n then
			return x.n > y.n;
		end
		return x.s < y.s;
	end);
	local aText = {};
	for _, r in ipairs(a) do
		table.insert(aText, r.s .. " " .. r.n);
	end
	local aResult = {};
	if #aText > 0 then
		table.insert(aResult, "Not checked, because the book isn't loaded: " .. table.concat(aText, ", "));
	end
	if #rReport.notfound > 0 then
		table.sort(rReport.notfound);
		table.insert(aResult, "Not checked, because no loaded module has the name (renamed, or your own): " .. table.concat(rReport.notfound, "; "));
	end
	return table.concat(aResult, "\n");
end

--
-- Update and Undo
--

local function hash(s)
	local n = 7;
	for i = 1, #s do
		n = (n * 31 + string.byte(s, i)) % 2147483647;
	end
	return string.format("%d", n);
end

-- What an entry looks like, to notice later changes.
local function entrySignature(node, sType)
	local a = { automation(node), table.concat(actions(node), "\n") };
	for _, sField in ipairs(TEXTS[sType] or {}) do
		table.insert(a, letters(DB.getValue(node, sField, "")));
	end
	return sType .. "|" .. hash(table.concat(a, "\n"));
end

local linkedEffects;

local function effectText(nodeEffect)
	return DB.getValue(nodeEffect, "label", "") .. "/" .. DB.getValue(nodeEffect, "isactive", 0) .. "/" .. DB.getValue(nodeEffect, "apply", "");
end

-- Has one of the effects the update made been changed or switched off since? Missing ones don't count: taking an item off removes them.
local function areEffectsEdited(node)
	local sKnown = DB.getValue(node, "sr_undo.neweffects", "");
	local nodeChar = sKnown ~= "" and DB.findNode(string.match(DB.getPath(node), "^charsheet%.[^%.]+") or "");
	for _, nodeEffect in ipairs(nodeChar and linkedEffects(nodeChar, node) or {}) do
		if not string.find(sKnown, "\n" .. effectText(nodeEffect) .. "\n", 1, true) then
			return true;
		end
	end
	return false;
end

function isEditedSince(node)
	local sSig = DB.getValue(node, "sr_sig", "");
	return sSig ~= "" and (sSig ~= entrySignature(node, string.match(sSig, "^(%a+)|") or "") or areEffectsEdited(node));
end

-- After a known error was corrected in an updated entry. An entry the player had changed keeps asking.
function sign(node)
	local sType = string.match(DB.getValue(node, "sr_sig", ""), "^(%a+)|");
	if sType then
		DB.setValue(node, "sr_sig", "string", entrySignature(node, sType));
	end
end

local function copyList(nodeFrom, nodeTo)
	DB.deleteChildren(nodeTo, "actions");
	if DB.getChild(nodeFrom, "actions") then
		DB.copyNode(DB.getChild(nodeFrom, "actions"), DB.createChild(nodeTo, "actions"));
	else
		DB.deleteChild(nodeTo, "actions");
	end
end

-- Copies one value; without one in nodeFrom it is removed.
local function copyValue(nodeFrom, nodeTo, sField)
	local nodeOld, nodeNew = DB.getChild(nodeTo, sField), DB.getChild(nodeFrom, sField);
	if nodeOld and (not nodeNew or DB.getType(nodeOld) ~= DB.getType(nodeNew)) then
		DB.deleteChild(nodeTo, sField);
	end
	if nodeNew then
		DB.setValue(nodeTo, sField, DB.getType(nodeNew), DB.getValue(nodeNew));
	end
end

-- The permanent effects that came from an entry.
function linkedEffects(nodeChar, node)
	local a = {};
	local sPath = DB.getPath(node);
	-- Exported characters have the link in a short form: "....featlist.id-00001".
	local sShort = "...." .. string.sub(sPath, #DB.getPath(nodeChar) + 2);
	for _, nodeEffect in pairs(DB.getChildList(nodeChar, "effects")) do
		local _, sRecord = DB.getValue(nodeEffect, "effectsourcelink", "", "");
		if sRecord == sPath or sRecord == sShort then
			table.insert(a, nodeEffect);
		end
	end
	return a;
end

local function applyAutomation(nodeChar, node, sType)
	if sType ~= "item" then
		AutomationManager.processAutomation(nodeChar, node);
	else
		local nCarried = DB.getValue(node, "carried", 0);
		if nCarried > 0 then
			AutomationManager.processAutomation(nodeChar, node, nCarried == 2 and "item_equipped" or "item_carried");
		end
	end
end

local function updateEntry(nodeChar, rEntry)
	local node, nodeRecord, rPlan = rEntry.node, rEntry.record.node, rEntry.plan;
	local bEdited = isEditedSince(node);
	local nodeUndo = DB.createChild(node, "sr_undo");
	-- The mark comes first: should a script error stop the update halfway, Undo is still offered.
	DB.setValue(node, "sr_sig", "string", rEntry.type .. "|edited");
	-- Each part is saved once: with a second update, Undo still leads back to the first state.
	local function first(sPart)
		if DB.getValue(nodeUndo, "saved." .. sPart, 0) == 1 then
			return false;
		end
		DB.setValue(nodeUndo, "saved." .. sPart, "number", 1);
		return true;
	end
	-- Actions are always saved: a known error may be corrected in them afterwards.
	if first("actions") then
		copyList(node, nodeUndo);
	end
	if rPlan.actions then
		copyList(nodeRecord, node);
	end
	for _, sField in ipairs(rPlan.texts) do
		if first("text_" .. sField) then
			copyValue(node, DB.createChild(nodeUndo, "text"), sField);
		end
		copyValue(nodeRecord, node, sField);
	end
	if rPlan.automation then
		local aEffects = linkedEffects(nodeChar, node);
		if first("automation") then
			copyValue(node, nodeUndo, "automation");
			copyValue(node, nodeUndo, "automation_applied");
			DB.setValue(nodeUndo, "carried", "number", DB.getValue(node, "carried", 0));
			for _, nodeEffect in ipairs(aEffects) do
				local nodeSaved = DB.createChild(DB.createChild(nodeUndo, "effects"));
				for _, sField in ipairs({ "label", "isactive", "apply" }) do
					copyValue(nodeEffect, nodeSaved, sField);
				end
			end
		end
		for _, nodeEffect in ipairs(aEffects) do
			DB.deleteNode(nodeEffect);
		end
		copyValue(nodeRecord, node, "automation");
		applyAutomation(nodeChar, node, rEntry.type);
		local s = "\n";
		for _, nodeEffect in ipairs(linkedEffects(nodeChar, node)) do
			s = s .. effectText(nodeEffect) .. "\n";
		end
		DB.setValue(nodeUndo, "neweffects", "string", s);
	end
	if not bEdited then
		sign(node);
	end
end

-- Back to the state before the first update, corrections of known errors since then included.
function undoEntry(nodeChar, node)
	local nodeUndo = DB.getChild(node, "sr_undo");
	if not nodeUndo then
		return;
	end
	local sType = string.match(DB.getValue(node, "sr_sig", ""), "^(%a+)|") or "";
	local function saved(sPart)
		return DB.getValue(nodeUndo, "saved." .. sPart, 0) == 1;
	end
	if saved("actions") then
		copyList(nodeUndo, node);
	end
	for _, sField in ipairs(TEXTS[sType] or {}) do
		if saved("text_" .. sField) then
			copyValue(DB.getChild(nodeUndo, "text"), node, sField);
		end
	end
	if saved("automation") then
		for _, nodeEffect in ipairs(linkedEffects(nodeChar, node)) do
			DB.deleteNode(nodeEffect);
		end
		copyValue(nodeUndo, node, "automation");
		if DB.getValue(nodeUndo, "carried", 0) == DB.getValue(node, "carried", 0) then
			for _, nodeSaved in pairs(DB.getChildList(nodeUndo, "effects")) do
				local sLabel, nActive = DB.getValue(nodeSaved, "label", ""), DB.getValue(nodeSaved, "isactive", 0);
				CharManager.addPermanentEffect(nodeChar, node, sLabel, nActive == 1, DB.getValue(nodeSaved, "apply", ""), true);
				if nActive ~= 0 and nActive ~= 1 then -- "skip"
					for _, nodeEffect in ipairs(linkedEffects(nodeChar, node)) do
						if DB.getValue(nodeEffect, "label", "") == sLabel then
							DB.setValue(nodeEffect, "isactive", "number", nActive);
						end
					end
				end
			end
		else
			-- Put on or taken off since: as the old automation has it now.
			applyAutomation(nodeChar, node, sType);
		end
		copyValue(nodeUndo, node, "automation_applied");
	end
	for _, s in ipairs({ "sr_undo", "sr_sig", "sf_undo", "sf_sig" }) do
		if DB.getChild(node, s) then
			DB.deleteChild(node, s);
		end
	end
end

-- tKeys: set of row.key. Returns the number of lines and the paths of the updated entries.
function applyRows(nodeChar, tKeys)
	local nRows, tDone = 0, {};
	for _, row in ipairs(check(nodeChar, true).rows) do
		if tKeys[row.key] and row.canupdate then
			nRows = nRows + 1;
			for _, rEntry in ipairs(row.entries) do
				if rEntry.plan.any then
					updateEntry(nodeChar, rEntry);
					tDone[DB.getPath(rEntry.node)] = true;
				end
			end
		end
	end
	return nRows, tDone;
end

-- The nodes that Undo would change, and the names of lines changed by the player since.
function undoNodes(nodeChar, tKeys)
	local aNodes, aEdited, nRows = {}, {}, 0;
	for _, row in ipairs(check(nodeChar, true).rows) do
		if tKeys[row.key] and row.canundo then
			nRows = nRows + 1;
			local bEdited = false;
			for _, rEntry in ipairs(row.entries) do
				if DB.getValue(rEntry.node, "sr_sig", "") ~= "" then
					table.insert(aNodes, rEntry.node);
					bEdited = bEdited or isEditedSince(rEntry.node);
				end
			end
			if bEdited then
				table.insert(aEdited, row.name);
			end
		end
	end
	return aNodes, aEdited, nRows;
end
