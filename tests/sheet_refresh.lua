-- Comparing with the modules, with made-up data. The stub database raises an error for anything that would write.
dofile("tests/fg_stub.lua"); dofile("extension/scripts/sheet_refresh.lua");
local nFail = 0;
local function ok(b, s) if b then print("ok   " .. s) else nFail = nFail + 1; print("FAIL " .. s) end end
local function s(v) return { t = "string", v = v } end
local function n(v) return { t = "number", v = v } end
local function f(v) return { t = "formattedtext", v = v } end
local function d(...) return { t = "dice", v = { ... } } end
local function rec(sName, sSource, t) t = t or {}; t.name = s(sName); t.source = s(sSource); return t end
local function list(...) local t = {}; for i, v in ipairs({ ... }) do t[string.format("id-%05d", i)] = v end return t end
local function dmg(...) local t = {}; for i, v in ipairs({ ... }) do t["id-0000" .. i] = { dice = v[1], type = s(v[2]) } end return { type = s("damage"), damagelist = t, order = n(1) } end
local function eff(sLabel) return { type = s("effect"), label = s(sLabel) } end
local PC, ORC = "Player Core", "Player Core - Pathfinder 2 ORC";

local function run(tChar, M)
	tChar.name = s("Alice");
	loadDatabase({ ["id-00001"] = tChar }, M);
	local r = check(DB.findNode("charsheet.id-00001"));
	local t = {};
	for _, row in ipairs(r.rows) do t[row.name] = row end
	return t, r;
end
local function state(t, sName) return t[sName] and t[sName].state end

-- Feats: automation, actions, text
local M = { Free = { ["reference.feats"] = list(
	rec("Tough", ORC, { automation = s("[HP 1]") }), rec("Quick", ORC, { automation = s("[SPEED 5]") }), rec("Same", ORC, { automation = s("[X  1]"), effectsbenefits = f("<p>Good &#38; old</p>") }),
	rec("Stance", ORC, { actions = list(eff("A"), eff("B")) }), rec("Plain", ORC), rec("Words", ORC, { effectsbenefits = f("<p>New words</p>") }), rec("Fixed", ORC, { automation = s("[Y]") })) } };
local t, r = run({ featlist = list(rec("Tough", PC), rec("*(S) [W] Quick (Fire)", "Player Core pg. 12", { automation = s("[SPEED 10]") }),
	rec("Same", PC, { automation = s("[X 1]"), effectsbenefits = f("<p>Good  old</p>\n") }), rec("Stance", PC, { actions = list(eff("B"), eff("A")) }),
	rec("Plain", PC, { automation = s("[MINE]") }), rec("Words", PC, { effectsbenefits = f("<p>Old words</p>") }), rec("Fixed", PC, { automation = s("[Z]"), sf_sig = s("2|x") }),
	rec("Alone", PC), rec("Elsewhere", "Rare Book")) }, M);
ok(state(t, "Tough") == "missing" and t["Tough"].important, "automation the module has and the copy lacks");
ok(state(t, "*(S) [W] Quick (Fire)") == "differs", "other automation; tags, page and ORC suffix don't matter");
ok(not t["Same"] and not t["Stance"], "spaces, markup and the order of actions don't count");
ok(state(t, "Plain") == "own" and not t["Plain"].important, "the player's own automation is no reason to worry");
ok(state(t, "Words") == "text" and not t["Words"].important, "only the text differs");
ok(state(t, "Fixed") == "fixed", "entries of Character Fixes are recognised");
ok(#r.notfound == 1 and r.notfound[1] == "Alone" and r.unchecked["Rare Book"] == 1, "unknown name and unloaded book are told apart");
ok(summary(r) == "9 entries: 2 to look at, 3 minor, 2 current, 2 not checked.", "summary: " .. summary(r));
ok(string.find(uncheckedText(r), "isn't loaded: Rare Book 1", 1, true) and string.find(uncheckedText(r), "Alone", 1, true), "what was not checked is named");
ok(string.find(rowDetail(t["Tough"]), "Sheet, automation: none\nModule, automation: [HP 1]", 1, true), "detail shows both values");
ok(r.rows[1].state == "missing", "the important ones come first");

-- The same book as free and full module: one match is enough, something missing always counts
M = { Free = { ["reference.feats"] = list(rec("One", ORC), rec("Two", ORC)) }, Full = { feat = list(rec("One", PC, { automation = s("[N]") }), rec("Two", PC)) } };
t = run({ featlist = list(rec("One", PC), rec("Two", PC, { automation = s("[N]") })) }, M);
ok(state(t, "One") == "missing", "the full module has automation the free one lacks");
t = run({ featlist = list(rec("One", PC, { automation = s("[N]") })) }, M);
ok(not t["One"], "a copy that matches one of them is current");

-- Items
M = { Free = { ["reference.magicitems"] = list(rec("Potion - Greater", ORC, { level = n(6) }), rec("Potion", ORC, { level = n(1), actions = list(eff("X")) }), rec("Ring", ORC, { level = n(4) }),
	rec("Sack", ORC, { level = n(0) }), rec("Lamp", ORC, { level = n(0), automation = s("[L]") })) } };
t, r = run({ inventorylist = list(rec("Potion, greater", PC, { level = n(6), count = n(3) }), rec("Ring", "Old Rules", { level = n(4) }), rec("Sack", "Old Rules"), rec("Lamp", "Old Rules")) }, M);
ok(not t["Potion, greater"] and r.current == 1, "'Potion, greater' is 'Potion - Greater', not 'Potion'");
ok(state(t, "Ring") == "otherbook" and t["Ring"].important and rowShort(t["Ring"]) == "now in Player Core", "copy from a book that isn't loaded, now in another one");
ok(t["Sack"] and not t["Sack"].important, "ordinary gear from an old book is minor");
ok(t["Lamp"].important and string.find(rowShort(t["Lamp"]), "Automation missing", 1, true), "... unless the new one has automation");

-- Spells
M = { Free = { ["reference.spells"] = list(rec("Bolt", ORC, { actions = list(dmg({ d("d6", "d6"), "fire" }, { d("d8"), "cold" })) }), rec("Quiet", ORC)) } };
local function sheet(a, b) return { spellset = list({ label = s("Wizard"), levels = { level1 = { spells = list(rec("Bolt", PC, { actions = list(a), prepared = n(2) }), rec("Quiet", PC, { actions = list({ type = s("cast") }) })) },
	level3 = { spells = list(rec("Bolt", PC, { actions = list(b) })) } } }) } end
local same = dmg({ d("d8"), "cold" }, { d("d6", "d6"), "fire" });
t, r = run(sheet(same, same), M);
ok(#r.rows == 0 and r.current == 3, "lines in another order are equal; FG's own cast for a spell without actions is fine");
local function swapped() return dmg({ d("d8"), "fire" }, { d("d6", "d6"), "cold" }) end
t, r = run(sheet(swapped(), swapped()), M);
ok(state(t, "Bolt") == "differs" and #r.rows == 1 and #t["Bolt"].places == 2, "dice and type belong together; equal copies share a line");
ok(string.find(rowDetail(t["Bolt"]), "Wizard, rank 1; Wizard, rank 3", 1, true), "... with all places");

-- Class features, ancestry, Actions tab
M = { Free = { ["reference.classes"] = list(rec("Monk", ORC, { classfeatures = list(rec("Strike", "", { automation = s("[M]") })) }), rec("Bard", ORC, { classfeatures = list(rec("Strike", "")) })),
	["reference.lookupdata"] = list(rec("Deep Gnome", ORC, { automation = s("[SENSES]") })), ["reference.feats"] = list(rec("Kick", ORC, { actions = list(eff("K")) })) } };
t, r = run({ specialabilitylist = list(rec("Strike", "Bard")), traitlist = list(rec("Heritage - Deep Gnome", "Gnome")), featlist = list(rec("Kick", PC, { actions = list(eff("K")) })),
	activityset = list({ sections = list({ activities = list(rec("Kick", PC, { recordtype = s("feat") }), rec("Stride", "", { recordtype = s("activity") }), rec("Gone", PC, { recordtype = s("feat") })) }) }) }, M);
ok(not t["Strike"], "a feature is compared with its own class");
ok(state(t, "Heritage - Deep Gnome") == "missing", "heritages are found");
ok(state(t, "Kick") == "missing" and t["Kick"].places[1] == "Actions tab", "the copy on the Actions tab is checked too");
ok(#r.notfound == 0, "an activity without a record isn't listed a second time");

-- Campaign records and no modules
loadDatabase({ ["id-00001"] = { name = s("Alice"), featlist = list(rec("Tough", PC)) } }, {});
r = check(DB.findNode("charsheet.id-00001"));
ok(string.find(summary(r), "^No module") ~= nil and #r.rows == 0, "no module loaded: says so");

os.exit(nFail == 0 and 0 or 1);
