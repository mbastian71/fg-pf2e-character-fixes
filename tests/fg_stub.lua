-- A read-only Fantasy Grounds database for the tests. Any attempt to write is an error.
-- Node: { t = type, v = value } or a table of children. load(C, M): characters and modules.
local tInfo = setmetatable({}, { __mode = "k" });
local function register(node, sPath, sName, sModule, parent)
	tInfo[node] = { path = sPath, name = sName, module = sModule, parent = parent };
	if not node.t then
		for k, c in pairs(node) do
			register(c, sPath .. "." .. k, k, sModule, node);
		end
	end
	return node;
end
local tRoot, tModules = {}, {};
function loadDatabase(C, M)
	tRoot = register({ charsheet = C }, "", "", nil);
	tInfo[C].path = "charsheet";
	for k, c in pairs(C) do
		register(c, "charsheet." .. k, k, nil, C);
	end
	tModules = {};
	for sModule, tLists in pairs(M) do
		tModules[sModule] = {};
		for sList, t in pairs(tLists) do
			tModules[sModule][sList] = register(t, sList, sList, sModule);
		end
	end
end
local function find(node, sPath)
	if type(node) == "string" then
		node, sPath = tRoot, node .. (sPath and ("." .. sPath) or "");
	end
	for s in string.gmatch(sPath or "", "[^%.]+") do
		node = node and not node.t and node[s] or nil;
	end
	return node;
end
local function children(node, sPath)
	node = find(node, sPath);
	local t = {};
	if node and not node.t then
		for k, c in pairs(node) do
			t[k] = c;
		end
	end
	return t;
end
DB = {
	findNode = function(s) return find(s) end,
	getChildren = children,
	getChildList = function(node, sPath)
		local t, aKeys = {}, {};
		local tAll = children(node, sPath);
		for k in pairs(tAll) do table.insert(aKeys, k) end
		table.sort(aKeys);
		for _, k in ipairs(aKeys) do table.insert(t, tAll[k]) end
		return t;
	end,
	getValue = function(node, sPath, vDefault)
		local n = find(node, sPath);
		if n and n.t then return n.v end
		return vDefault;
	end,
	getType = function(node) return node.t or "node" end,
	getPath = function(node) return tInfo[node].path end,
	getName = function(node) return tInfo[node].name end,
	getParent = function(node) return tInfo[node].parent end,
	getModule = function(node) return tInfo[node].module end,
	isOwner = function() return true end,
	getChildrenGlobal = function(sPath)
		local t = {};
		for sModule, tLists in pairs(tModules) do
			for k, c in pairs(tLists[sPath] or {}) do t[k .. "@" .. sModule] = c end
		end
		return t;
	end,
};
setmetatable(DB, { __index = function(_, k) error("DB." .. k .. " is not allowed: this extension only reads", 2) end });
aChat, tSlash, tWindow = {}, {}, nil;
ChatManager = { SystemMessage = function(s) table.insert(aChat, s) end };
Comm = { registerSlashHandler = function(s, f) tSlash[s] = f end };
Session = { IsHost = true };
User = { getCurrentIdentity = function() return "id-00001" end };
CombatManager = { getActiveCT = function() return nil end };
Interface = { openWindow = function(sClass) tWindow = { class = sClass, setCharacter = function(s) tWindow.char = s end }; return tWindow end };
