-- Run from addons/Highground with luajit tests/macro_imports_test.lua.
local t = dofile("../../tools/harness.lua")("macro import")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function click(b)
  assert(b and b:IsVisible() and b.enabled ~= false, "action unavailable")
  b.scripts.OnClick(b)
end

local function review(sim, list, target)
  sim:command("macros import")
  local S = sim.ns.Macros.Share
  S.window.box:SetText(S.Encode(list))
  click(S.window.actions[target or "asExported"])
  return S, S.review
end

t.test("retry a partial import without trying to recreate a completed rename", function()
  local sim = new("forever")
  local M = sim.ns.Macros
  local S, r = review(sim, {
    { name = "Skip", body = "/sit" },
    { name = "First", body = "/stand" },
    { name = "Second", body = "/sit" },
  })
  click(r.actions[1])
  r:Select(2)
  click(r.actions[3])
  S.rename.box:SetText("Changed")
  click(S.rename.actions.save)
  local calls, save = {}, M.Save
  M.Save = function(name, ...)
    calls[name] = (calls[name] or 0) + 1
    if name == "Second" and calls[name] == 1 then return false, "client declined" end
    return save(name, ...)
  end
  click(r.actions[4])
  t.equal(#sim.macros, 1, "first attempt")
  assert(r:IsShown() and r.status.text:find("Second", 1, true))
  click(r.actions[4])
  t.equal(#sim.macros, 2, "retry completes the import")
  t.equal(calls.Changed, 1, "successful rename was not repeated")
  t.equal(calls.Second, 2, "retried the failure")
  t.equal(calls.Skip, nil, "skipped macro untouched")
  t.equal(#M.Backups.All(), 2, "one backup per successful save")
  assert(not r:IsShown())
  sim:assertHealthy()
end)

t.test("review shows the chosen tab and both bodies without touching the other tab", function()
  local sim = new("retail")
  local M = sim.ns.Macros
  assert(M.Save("Kick", "/cast Kick", false))
  assert(M.Save("Kick", "/cast [@focus] Kick", true))
  local body = "/cast [@mouseover] Kick"
  local S, r = review(sim, { { name = "Kick", body = body, perCharacter = false } }, "toCharacter")
  t.equal(r.entry.summary, "Character · Skip", "the chosen tab wins")
  assert(r.entry.detail:find("/cast [@focus] Kick", 1, true) and r.entry.detail:find(body, 1, true))
  click(r.actions[2])
  t.equal(r.entry.summary, "Character · Replace", "chosen action")
  click(r.actions[4])
  t.equal(M.Find("Kick", true).body, body, "replaced the intended macro")
  t.equal(M.Find("Kick", false).body, "/cast Kick", "left General intact")
  t.equal(S.window:IsShown(), false, "successful import closes the paste box")
  sim:assertHealthy()
end)

t.test("no repeated analysis during review, filtering, paging or rename", function()
  local sim = new("cata")
  local M, count, list = sim.ns.Macros, 0, {}
  for i = 1, 120 do list[i] = { name = "Example" .. i, body = "/sit" } end
  local analyze = M.Analyze
  M.Analyze = function(...) count = count + 1; return analyze(...) end
  local S, r = review(sim, list)
  t.equal(count, #list, "one pass at paste")
  r:Select(2)
  r.search:SetText("Example8")
  r.search:SetText("")
  r:GoPage(1)
  local key = r.selected
  click(r.actions[1])
  click(r.actions[3])
  S.rename.box:SetText("Renamed")
  click(S.rename.actions.save)
  t.equal(S.decisions[key].name, "Renamed", "rename followed its row")
  t.equal(r.selected, key, "same page and selection")
  t.equal(count, #list, "all decisions reuse the checks")
  local plan = assert(S.Plan(S.reviewList, S.scope, S.decisions))
  t.equal(#plan, #list, "renamed row is selected")
  t.equal(count, #list * 2, "revalidate each body before saving")
  sim:assertHealthy()
end)

t.test("rename stays open for a duplicate or occupied name and remembers its draft", function()
  local sim = new("retail")
  local M = sim.ns.Macros
  assert(M.Save("InUse", "/stand", true))
  local S, r = review(sim, { { name = "First", body = "/sit" }, { name = "Other", body = "/sit" } }, "toCharacter")
  click(r.actions[3])
  for _, name in ipairs({ "", "  ", "12345678901234567", "a\tb", " Other  ", "InUse" }) do
    S.rename.box:SetText(name)
    click(S.rename.actions.save)
    assert(S.rename:IsVisible() and S.rename.status.text ~= "", "invalid name " .. name)
    t.equal(#sim.macros, 1, "no early write")
  end
  S.rename.box:SetText("  Free  ")
  click(S.rename.actions.save)
  t.equal(r.entry.title, "Free", "trimmed")
  click(r.actions[3])
  t.equal(S.rename:GetText(), "Free", "pending name on reopening")
  S.rename:Hide()
  assert(r:IsVisible() and S.decisions[1].name == "Free")
  click(r.actions[1])
  t.equal(r.entry.title, "First", "skip clears the proposed name")
  sim:assertHealthy()
end)

t.test("a failed entry can be retried from another page after filtering", function()
  local sim = new("forever")
  local M, list = sim.ns.Macros, {}
  for i = 1, 20 do list[i] = { name = "Example" .. i, body = "/sit" } end
  local S, r = review(sim, list)
  local create = sim.env.CreateMacro
  sim.env.CreateMacro = function(name, ...)
    if name ~= "Example19" then return create(name, ...) end
  end
  r.search:SetText("Example20")
  click(r.actions[4])
  t.equal(#sim.macros, 19, "other rows completed")
  t.equal(r.selected, 19, "first failure in view")
  t.equal(r.search:GetText(), "", "filter no longer hides the problem")
  assert(r.entry.detail:find("could not create", 1, true), r.entry.detail)
  r:Select(20)
  for i = 1, 3 do t.equal(r.actions[i]:IsEnabled(), false, "completed row locked") end
  local saved = M.Find("Example20", false)
  assert(M.Save(saved.name, "/stand", false))
  sim.env.CreateMacro = create
  click(r.actions[4])
  t.equal(#sim.macros, 20, "retry wrote the one missing row")
  t.equal(M.Find(saved.name, false).body, "/stand", "later manual edit stays")
  t.equal(M.Find("Example19", false).body, "/sit", "failed write retried")
  assert(not r:IsVisible() and not S.window:IsVisible())
  sim:assertHealthy()
end)

t.test("changing language updates review actions and keeps authored names and code", function()
  local sim = new("forever")
  local S, r = review(sim, { { name = "Rename", body = "/say Ready |cff00ff00hi|r" } })
  local L = sim.ns.Locale
  assert(sim.ns.Localization.SetPreference("frFR"))
  t.equal(r.actions[3]:GetText(), L:Get("macros.importreview.rename.d3f4cb"), "rename label")
  t.equal(r.entry.title, "Rename", "authored name")
  assert(r.detail:GetText():find("/say Ready ||cff00ff00hi||r", 1, true), r.detail:GetText())
  assert(r.entry.summary:find(L:Get("macros.importreview.add"), 1, true))
  click(r.actions[3])
  local rename = S.rename
  rename.box:SetText("Ready")
  assert(sim.ns.Localization.SetPreference("deDE"))
  t.equal(rename.actions.save:GetText(), L:Get("macros.importreview.use_name.e8e838"), "rename form")
  t.equal(rename:GetText(), "Ready", "preserved draft")
  click(rename.actions.save)
  t.equal(r.entry.title, "Ready", "authored destination")
  click(r.actions[4])
  t.equal(sim.macros[1].body, "/say Ready |cff00ff00hi|r", "stored exactly")
  sim:assertHealthy()
end)

t.test("retries keep multiple failures, names and check counts across filters", function()
  local sim = new("cata")
  local M = sim.ns.Macros
  local S, r = review(sim, { { name = "One", body = "/sit" }, { name = "Two", body = "/stand" },
    { name = "Three", body = "/kneel" }, { name = "Four", body = "/sit" } })
  local import = r.actions[4]
  local function count(n) assert(import:GetText():find("(" .. n .. ")", 1, true), import:GetText()) end
  count(4)
  click(r.actions[1])
  count(3)
  r.search:SetText("Four")
  count(3)
  local create = sim.env.CreateMacro
  sim.env.CreateMacro = function(name, ...)
    if name == "Four" then return create(name, ...) end
  end
  click(import)
  count(2)
  t.equal(r.selected, 2, "first failure")
  t.equal(S.decisions[4].action, "saved", "success locked")
  t.equal(#sim.macros, 1, "first pass")
  assert(S.decisions[2].failure and S.decisions[3].failure)
  assert(r.status.text:find("2 macros", 1, true))
  sim.env.CreateMacro = create
  assert(M.Save("Two", "/stand", false))
  click(import)
  t.equal(#sim.macros, 2, "late conflict blocks retry")
  assert(r.status.text:find("Two", 1, true))
  click(r.actions[1])
  count(1)
  click(import)
  t.equal(#sim.macros, 3, "the last pending choice is saved")
  assert(M.Find("Three", false) and not M.Find("One", false))
  sim:assertHealthy()
end)

t.test("paste reflow, close and export preserve preview scroll and import boundaries", function()
  local sim = new("forever", {}, dofile("../../tools/wowsim/geometry.lua"))
  local M, S = sim.ns.Macros, sim.ns.Macros.Share
  local list = {}
  for i = 1, 50 do list[i] = { name = "M" .. i, body = "/sit" } end
  local count, analyze = 0, M.Analyze
  M.Analyze = function(...) count = count + 1; return analyze(...) end
  S.ShowImport()
  local w = S.window
  t.equal(w.actions.toGeneral:IsEnabled(), false, "empty input")
  w.box:SetText(S.Encode(list))
  local preview = w.previewScroll
  assert(preview.body:GetHeight() > preview.view:GetHeight(), "scroll for the complete list")
  preview:SetVerticalScroll(80)
  local offset = preview:GetVerticalScroll()
  assert(offset > 0)
  sim:runScript(w.box, "OnTextChanged", false)
  t.equal(count, #list, "unchanged text does not recompile")
  t.equal(preview:GetVerticalScroll(), offset, "reflow leaves the current page alone")
  w.box:SetText("invalid")
  t.equal(w.actions.toCharacter:IsEnabled(), false, "invalid input")
  assert(w.preview:GetText() == "" and w.status:GetText() ~= "")
  w.box:SetText(S.Encode(list))
  t.equal(preview:GetVerticalScroll(), 0, "fresh paste")
  click(w.actions.toGeneral)
  S.review:Hide()
  t.equal(w:GetText(), S.Encode(list), "back keeps the original code")
  local plan = assert(S.Plan(list))
  S.ShowExport(list)
  assert(not w.actions.toGeneral:IsVisible() and not w.list)
  t.equal(S.Import(), false, "export cannot submit stale data")
  t.equal(S.Import(nil, plan), false, "export cannot apply an old plan")
  t.equal(#sim.macros, 0, "no writes")
  sim:assertHealthy()
end)

t.test("a duplicate name on separate tabs is legal until the target is forced", function()
  local sim = new("retail")
  local list = { { name = "Same", body = "/sit" }, { name = "Same", body = "/stand", perCharacter = true } }
  local S, r = review(sim, list, "toGeneral")
  click(r.actions[4])
  t.equal(#sim.macros, 0, "forced duplicate blocked")
  assert(r.status:GetText():find("Same", 1, true))
  r:Hide()
  click(S.window.actions.asExported)
  assert(r.items[1].summary:find("General", 1, true))
  assert(r.items[2].summary:find("Character", 1, true))
  click(r.actions[4])
  t.equal(#sim.macros, 2, "different destinations")
  sim:assertHealthy()
end)

t.test("a bad name is marked in the preview and located on another page before the first write", function()
  local sim = new("retail")
  local list = {}
  for i = 1, 21 do list[i] = { name = "Item" .. i, body = "/sit" } end
  list[19].name = string.rep("x", 17)
  local S, r = review(sim, list)
  local problem = sim.ns.Locale:Get("macros.name.limit")
  assert(S.window.preview:GetText():find(problem, 1, true), "name error at paste")
  r.search:SetText("Item1")
  click(r.actions[4])
  t.equal(#sim.macros, 0, "preflight stops all writes")
  t.equal(r.selected, 19, "row that needs attention")
  assert(r.entry.detail:find(problem, 1, true))
  click(r.actions[3])
  S.rename.box:SetText("Fixed")
  click(S.rename.actions.save)
  assert(not r.entry.detail:find(problem, 1, true))
  click(r.actions[4])
  t.equal(#sim.macros, #list, "corrected import")
  sim:assertHealthy()
end)

t.test("large Russian text fits the paste, review and rename controls", function()
  local geometry = dofile("../../tools/wowsim/geometry.lua")
  local sim = new("forever", { locale = "ruRU" }, function(s, env)
    env.GetLocale = function() return "ruRU" end
    geometry(s)
  end)
  sim.env.UIParent:SetSize(1280, 720)
  sim.ns.Core.SetFontScale(1.5)
  local list = {}
  for i = 1, 24 do list[i] = { name = "M" .. i, body = "/sit" } end
  local function fits(b)
    assert(b.label:GetUnboundedStringWidth() + 10 <= b:GetWidth(), b:GetText())
  end
  local function checkBox(w)
    fits(w.done)
    for _, button in pairs(w.actions) do fits(button) end
    local well, hint = sim.bounds(w.well), sim.bounds(w.hint)
    assert(well[2] >= hint[2] + w.hint:GetStringHeight() - 1, "hint above the edit area")
    assert(sim.bounds(w.scroll)[4] >= 40, "room to paste")
  end
  sim:command("macros import")
  local S = sim.ns.Macros.Share
  local w = S.window
  w.box:SetText(S.Encode(list))
  checkBox(w)
  click(w.actions.asExported)
  local r = S.review
  assert(r.sub:GetUnboundedStringWidth() <= r.sub:GetWidth() + 1, r.sub:GetText())
  for _, b in ipairs({ r.prev, r.next, r.clear }) do fits(b) end
  for _, b in ipairs(r.actions) do fits(b) end
  click(r.actions[3])
  checkBox(S.rename)
  sim:assertHealthy()
end)

t.finish("Macro import: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
