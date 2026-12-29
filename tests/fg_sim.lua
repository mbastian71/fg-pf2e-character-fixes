-- A stand-in for Fantasy Grounds: a typed database with modules and handlers, and the windows from the XML with
-- their scripts. Stricter than FG: wrong types, deleted nodes and writes to modules are errors.
-- SIM = { ext = folder of the unpacked extension, windows = file from tests/windows.py, ruleset = own ruleset functions or nil }
local sType = type;
local N = {}; N.__index = N;
type = function(v) if sType(v) == "table" and getmetatable(v) == N then return "databasenode" end return sType(v) end
local root;
local tModules = {};
local nId, nWrites = 90000, 0;
local function build(t, name, parent) local n = setmetatable({ name = name, parent = parent, t = t.t, v = t.v, v2 = t.v2, k = (not t.t) and {} or nil }, N);
	for s, c in pairs(t.k or {}) do n.k[s] = build(c, s, n) end return n end
local function top(n) while n.parent do n = n.parent end return n end
local function path(n) local s, m = nil, top(n).module; while n.parent do s = s and (n.name .. "." .. s) or n.name; n = n.parent end return (s or "") .. (m and ("@" .. m) or "") end
local function alive(n) if top(n).module then error("write to module " .. path(n), 3) end while n.parent do if n.parent.k[n.name] ~= n then return false end n = n.parent end return n == root end
local function node(n) if sType(n) == "string" then return n end if type(n) ~= "databasenode" then error("not a database node: " .. tostring(n), 3) end return n end
local function steps(p) -- "..x" = one up; "...x" = two up
	local up = string.match(p, "^%.+") or ""; return math.max(#up - 1, 0), string.sub(p, #up + 1) end
local function walk(n, p, sCreateType)
	node(n);
	if sType(n) == "string" then
		local sPath, sModule = string.match(n, "^(.-)@(.*)$");
		p = (sPath or n) .. (p and ("." .. p) or ""); n = root;
		if sModule then n = tModules[sModule]; if not n then return nil end end
	end
	if not p or p == "" or p == "." then return n end
	local up, rest = steps(p); for _ = 1, up do n = n and n.parent end
	local a = {}; for s in string.gmatch(rest, "[^%.]+") do a[#a + 1] = s end
	for i, s in ipairs(a) do
		if not n or not n.k then return nil end
		if not n.k[s] then if not sCreateType then return nil end
			n.k[s] = setmetatable({ name = s, parent = n }, N); if i == #a and sCreateType ~= "node" then n.k[s].t = sCreateType else n.k[s].k = {} end end
		n = n.k[s];
	end
	return n;
end
local aHandlers = {};
local function fire(sEvent, n) local p = path(n); for _, h in ipairs(aHandlers) do if h[2] == sEvent and string.match(p, h[1]) then h[3](n) end end end
local DEFAULT = { string = "", number = 0, formattedtext = "" };
DB = {
	findNode = function(p) return walk(p) end, getChild = function(n, p) return walk(n, p) end, getParent = function(n) return node(n).parent end,
	getName = function(n) return node(n).name end, getPath = function(n, s) if sType(n) == "string" then return n end return path(n) .. (s and ("." .. s) or "") end,
	getType = function(n) return node(n).t or "node" end,
	getValue = function(n, p, d) if n == nil then error("getValue(nil)", 2) end local c = walk(n, p); if c and c.t then if c.t == "windowreference" then return c.v, c.v2 end return c.v end return d end,
	getChildren = function(n, p) local t = {}; local c = walk(n, p); for k, x in pairs(c and c.k or {}) do t[k] = x end return t end,
	getChildList = function(n, p) local a = {}; if n == nil then return a end local c = walk(n, p); for _, x in pairs(c and c.k or {}) do a[#a + 1] = x end table.sort(a, function(x, y) return x.name < y.name end); return a end,
	getChildCount = function(n, p) local i, c = 0, walk(n, p); for _ in pairs(c and c.k or {}) do i = i + 1 end return i end,
	setValue = function(n, p, t, v, v2)
		if n == nil then error("setValue(nil)", 2) end
		assert(({ string = 1, number = 1, dice = 1, windowreference = 1, formattedtext = 1 })[t], "bad type " .. tostring(t));
		if t == "number" then v = tonumber(v); assert(v, "not a number: " .. p) elseif t == "string" then assert(sType(v) == "string", "not a string: " .. p .. " " .. tostring(v)) end
		assert(sType(n) == "string" or alive(n), "write to a deleted node: " .. p);
		local c = walk(n, p, t); assert(c and c.t, "is a list, not a value: " .. path(c or root) .. " / " .. p);
		assert(c.t == t, "type changed at " .. path(c) .. ": " .. c.t .. " -> " .. t);
		nWrites = nWrites + 1; local bNew = c.v ~= v or c.v2 ~= v2; c.v, c.v2 = v, v2; if bNew then fire("onUpdate", c) end end,
	createNode = function(p) return walk(p, nil, "node") end,
	createChild = function(n, s, t) if n == nil then error("createChild(nil)", 2) end assert(alive(n), "child of a deleted node"); nWrites = nWrites + 1; if not s then nId = nId + 1; s = "id-" .. nId end local c = walk(n, s, t or "node"); if c.t and c.v == nil then c.v = DEFAULT[c.t] or "" end return c end,
	deleteNode = function(n) if sType(n) == "string" then n = walk(n) end if not n then return end nWrites = nWrites + 1; fire("onDelete", n); n.parent.k[n.name] = nil end,
	deleteChild = function(n, s) local c = walk(n, s); if c then DB.deleteNode(c) end end,
	deleteChildren = function(n, s) for _, c in pairs(DB.getChildren(n, s)) do DB.deleteNode(c) end end,
	copyNode = function(a, b) nWrites = nWrites + 1; local function cp(x, y) if x.t then y.t, y.v, y.v2, y.k = x.t, x.v, x.v2, nil end for s, c in pairs(x.k or {}) do y.k = y.k or {}; if not y.k[s] then y.k[s] = setmetatable({ name = s, parent = y, k = (not c.t) and {} or nil }, N) end cp(c, y.k[s]) end end cp(a, b) end,
	addHandler = function(p, e, f) aHandlers[#aHandlers + 1] = { "^" .. p:gsub("[%.%-]", "%%%0"):gsub("%*", "[^%%.]+") .. "$", e, f } end,
	isOwner = function() return bOwner ~= false end, getModule = function(n) return top(n).module or "" end,
	getChildrenGlobal = function(p) local t = {}; for m, r in pairs(tModules) do local c = r.lists[p]; for s, x in pairs(c and c.k or {}) do t[s .. "@" .. m] = x end end return t end,
};
function writes() return nWrites end
function loadDb(f) root = setmetatable({ name = "", k = {} }, N); for s, c in pairs(dofile(f).k) do root.k[s] = build(c, s, root) end end
-- Tables as in the tests: a leaf has t = type and v = value, everything else is a list.
local function buildFlat(t, name, parent) if sType(t.t) == "string" then return setmetatable({ name = name, parent = parent, t = t.t, v = t.v, v2 = t.v2 }, N) end
	local n = setmetatable({ name = name, parent = parent, k = {} }, N); for s, c in pairs(t) do n.k[s] = buildFlat(c, s, n) end return n end
function loadSheets(C) root = setmetatable({ name = "", k = {} }, N); root.k.charsheet = buildFlat(C, "charsheet", root) end
function loadModules(M) tModules = {}; for m, tLists in pairs(M) do local r = setmetatable({ name = "", k = {}, module = m, lists = {} }, N); tModules[m] = r;
	for sList, t in pairs(tLists) do local p = r; for s in string.gmatch(sList, "[^%.]+") do p.k[s] = p.k[s] or setmetatable({ name = s, parent = p, k = {} }, N); p = p.k[s] end
		for s, c in pairs(t) do p.k[s] = buildFlat(c, s, p) end r.lists[sList] = p end end end
function dump(n, tSkip) if n.t then local v = n.v; if sType(v) == "table" then v = table.concat(v, "+") end return n.t .. ":" .. tostring(v) .. "|" .. tostring(n.v2) end
	local a = {}; for s in pairs(n.k) do if not (tSkip and tSkip[s]) then a[#a + 1] = s end end table.sort(a); for i, s in ipairs(a) do a[i] = s .. "=" .. dump(n.k[s]) end return "{" .. table.concat(a, ",") .. "}" end
-- Ruleset
local nop = setmetatable({}, { __index = function() return function() end end });
GlobalDebug = nop;
EffectVarManager = { getEffectVarFromNode = function(n, _, d) return DB.getValue(n, "label", d) end };
AutomationManagerPFRPG2 = { getEffectStringWithVariables = function(_, s) return s end };
ActorManager = { isPC = function(r) if type(r) == "databasenode" then r = ActorManager.resolveActor(r) end return r.pc end, getCreatureNode = function(r) return r.node end, getCreatureNodeName = function(c) local _, r = DB.getValue(c, "link", "", ""); return r or "" end,
	getCTNode = function(n) if not n then return nil end if string.match(path(n), "^combattracker%.list%.[^%.]+$") then return n end for _, c in ipairs(DB.getChildList("combattracker.list")) do local _, r = DB.getValue(c, "link", "", ""); if r == path(n) then return c end end end,
	getCTNodeName = function(n) local c = ActorManager.getCTNode(n); return c and path(c) or "" end,
	resolveActor = function(c) local _, r = DB.getValue(c, "link", "", ""); return { pc = string.match(r or "", "^charsheet") ~= nil, node = DB.findNode(r ~= "" and r or "none") } end };
CombatManager = { onAddCombatantEffectEvent = function() end, getActiveCT = function() for _, c in ipairs(DB.getChildList("combattracker.list")) do if DB.getValue(c, "active", 0) == 1 then return c end end end };
if SIM.ruleset then
	SIM.ruleset(nop);
else
	-- What the ruleset does with an effect, in short: one per entry and label, linked to the entry.
	CharManager = { addPermanentEffect = function(nodeChar, nodeEntry, sEffect, bActive, sApply)
		for _, e in ipairs(DB.getChildList(nodeChar, "effects")) do local _, r = DB.getValue(e, "effectsourcelink", "", ""); if DB.getValue(e, "label", "") == sEffect and r == DB.getPath(nodeEntry) then return "duplicate" end end
		local e = DB.createChild(DB.createChild(nodeChar, "effects"));
		DB.setValue(e, "name", "string", DB.getValue(nodeEntry, "name", "")); DB.setValue(e, "isactive", "number", bActive and 1 or 0); DB.setValue(e, "label", "string", sEffect);
		if (sApply or "") ~= "" then DB.setValue(e, "apply", "string", sApply) end
		DB.setValue(e, "effectsourcelink", "windowreference", "item", DB.getPath(nodeEntry)); return "yes";
	end };
	AutomationManager = { processAutomation = function(nodeChar, nodeEntry, sReason)
		for sKind, sEffect in string.gmatch(DB.getValue(nodeEntry, "automation", ""), "%[EFFECT (%w+) ([^%]]*)%]") do
			if sKind == "char" or sReason == "item_equipped" then CharManager.addPermanentEffect(nodeChar, nodeEntry, sEffect, true); DB.setValue(nodeEntry, "automation_applied", "string", "=") end
		end
	end };
end
-- As in the ruleset: the GM sees every item, a player not what the GM left unidentified.
LibraryData = { getIDState = function(_, n) return Session.IsHost or DB.getValue(n, "isidentified", 1) == 1 end };
Session = { IsHost = true }; User = { getCurrentIdentity = function() return sIdentity end };
aChat, tSlash = {}, {}; ChatManager = { SystemMessage = function(s) aChat[#aChat + 1] = s end }; Comm = { registerSlashHandler = function(s, f) tSlash[s] = f end };
-- Windows
local tClasses, tStrings = dofile(SIM.windows);
local METHODS = { setValue = 1, getValue = 1, setColor = 1, setVisible = 1, createWindow = 1, closeAll = 1, getWindows = 1 };
local makeWindow;
local function run(sCode, sName, env) if sCode ~= "" then assert(load(sCode, sName, "t", env))() end end
local function makeControl(c, w, sClass)
	local env = { window = w }; local v = "";
	local o = setmetatable({}, { __index = function(_, k) return env[k] ~= nil and env[k] or error("control " .. c.name .. " has no " .. tostring(k), 2) end });
	for _, r in ipairs(sType(c.res) == "table" and c.res or {}) do assert(tStrings[r], "missing text " .. r) end
	local isList = c.tag == "windowlist";
	if isList then local a = {};
		env.createWindow = function() local x = makeWindow(c.class, o); a[#a + 1] = x; return x end; env.closeAll = function() a = {} end; env.getWindows = function() return a end;
	else
		v = c.tag == "buttonc_checkbox" and 0 or "";
		env.getValue = function() return v end; env.setColor = function(s) assert(string.match(s, "^%x%x%x%x%x%x%x%x$"), "bad color") end; env.setVisible = function(b) env.visible = b ~= false end; env.visible = true;
		env.setValue = function(x) if sType(v) == "number" then assert(sType(x) == "number") else assert(sType(x) == "string", c.name .. ".setValue(" .. tostring(x) .. ")") end local bNew = v ~= x; v = x; if bNew and rawget(env, "onValueChanged") then env.onValueChanged() end end;
	end
	run(c.script, sClass .. "." .. c.name, setmetatable(env, { __index = _G }));
	return o;
end
makeWindow = function(sClass, list)
	local t = assert(tClasses[sClass], "no window class " .. sClass); local tControls, env = {}, { windowlist = list };
	setmetatable(env, { __index = function(_, k) if tControls[k] then return tControls[k] end return _G[k] end });
	local w = setmetatable({}, { __index = function(_, k) local x = rawget(env, k); if x == nil then x = tControls[k] end return x end });
	for _, c in ipairs(t.controls) do assert(not tControls[c.name], "two controls named " .. c.name); tControls[c.name] = makeControl(c, w, sClass) end
	run(t.script, sClass, env); if rawget(env, "onInit") then env.onInit() end
	return w;
end
Interface = { getString = function(s) return assert(tStrings[s], "missing text " .. s) end, openWindow = function(s) wOpen = makeWindow(s); return wOpen end };
-- Extensions, each in its own package; FG scripts have no metatables or require
local function package(sName, sFile) local env = setmetatable({}, { __index = function(_, k) if ({ setmetatable = 1, getmetatable = 1, rawset = 1, rawget = 1, require = 1, io = 1, os = 1 })[k] then return nil end return _G[k] end }); _G[sName] = env; assert(loadfile(sFile, "t", env))(); return env end
for _, p in ipairs({ { "FixesData", "fixes_data" }, { "SpellFixes", "spell_fixes" }, { "SheetRefresh", "sheet_refresh" }, { "CharacterFixes", "character_fixes" } }) do
	local env = package(p[1], SIM.ext .. "/scripts/" .. p[2] .. ".lua"); if rawget(env, "onInit") then env.onInit() end
end
