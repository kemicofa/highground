local test, new, equal = ...
local geometry = dofile("../../tools/wowsim/geometry.lua")

-- The macros window on the shared building blocks (design-system.md):
-- recycled preset cards, page tabs and modes, the footer toolbar, badges,
-- section cards in the builder and confirmed History restores.

local function click(b) b.scripts.OnClick(b) end

test("preset cards are a recycled window of the catalog", function()
  local sim = new("cata", nil, geometry)
  sim:command("macros")
  local W = sim.ns.Macros.Window
  W.SetTab("all")
  local w, count = W.win, #W.List()
  assert(count > W.visibleCards * 3, "a long catalog")
  local pool = {}
  for _, r in ipairs(w.rows) do pool[r] = true end
  equal(#w.rows, W.visibleCards, "only the visible cards exist")
  local first = w.rows[1].entry
  for _ = 1, 5 do W.Scroll(-1) end
  equal(W.offset, 5, "the wheel moves whole cards")
  equal(#w.rows, W.visibleCards, "scrolling creates no cards")
  for _, r in ipairs(w.rows) do assert(pool[r], "the same cards are reused") end
  assert(w.rows[1].entry ~= first, "and show later presets")
  equal(w.range.text, string.format("6-%d OF %d  ·  SCROLL", 5 + W.visibleCards, count), "range follows")
  w.list.bar.scripts.OnValueChanged(w.list.bar, w.rowHeight * 2.4)
  equal(W.offset, 2, "dragging snaps to a whole card")
  equal(w.list.offset, w.rowHeight * 2, "the view snaps too")
  w.search:SetText("zzzz no preset")
  assert(w.empty:IsShown() and w.empty.message.text:find("No matches", 1, true), "an empty state explains the search")
  for _, r in ipairs(w.rows) do assert(not r:IsShown(), "no stale cards under the empty state") end
  w.search:SetText("")
  assert(not w.empty:IsShown(), "cards return")
end)

test("page tabs, modes and footer actions follow the selected page", function()
  local sim = new("retail", nil, function(s)
    geometry(s)
    s.env.GetBuildInfo = function() return "1.60.1", "70532", "Oct 22 2026", 16001 end
  end)
  sim:command("macros")
  local W = sim.ns.Macros.Window
  local w = W.win
  equal(w.tabGroup.selected, "class", "the open page is selected")
  click(w.tabs.mine)
  equal(W.tab, "mine", "a tab opens its page")
  equal(w.tabGroup.selected, "mine", "and is selected")
  assert(w.exportAll:IsShown() and w.import:IsShown(), "My macros adds export and import")
  assert(not w.modeGroup:IsShown(), "modes only for presets")
  local open, export = sim.bounds(w.open), sim.bounds(w.exportAll)
  assert(open[1] + open[3] <= export[1], "footer actions sit side by side")
  click(w.tabs.general)
  assert(not w.exportAll:IsShown() and w.modeGroup:IsShown(), "presets hide the saved-macro actions")
  click(w.modes.ranks)
  equal(W.Mode(), "ranks", "Spell ranks is a mode on games with ranks")
  equal(w.modeGroup:GetValue(), "ranks", "and is selected")
  equal(W.TabTarget("build"), w.tabs.build, "guide targets the tab")
  sim.ns.Core.SetFontScale(1.5)
  w:SetWidth(420)
  W.Refresh()
  assert(w.tabGroup.compact, "large text in a narrow window collapses the tabs")
  equal(W.TabTarget("build"), w.tabGroup.menu, "the guide then targets the page menu")
end)

test("card status is a badge sized to its text", function()
  local sim = new("cata", nil, geometry)
  sim:command("macros")
  local W = sim.ns.Macros.Window
  W.SetTab("general")
  local card = W.win.rows[1]
  equal(card.status.text, "Ready to use", "badge text")
  local ready = card.status:GetWidth()
  sim:setCombat(true)
  assert(card.status.text == "Save after combat" and card.status:GetWidth() > ready, "the badge refits its label")
  sim:setCombat(false)
end)

test("builder groups are section cards that hold their controls", function()
  for _, scale in ipairs({ 1, 1.5 }) do
    local sim = new("cata", nil, geometry)
    sim.ns.Core.SetFontScale(scale)
    sim:command("macros build")
    local P = sim.ns.Macros.BuildPanel
    local p = P.frame
    for _, g in ipairs(p.groups) do g.open = true end
    P.Layout()
    local previous
    for _, g in ipairs(p.groups) do
      if g:IsShown() then
        assert(g.card and g.card.bg, "a section card surface")
        local b = sim.bounds(g)
        if previous then assert(b[2] >= previous[2] + previous[4] - 0.1, "cards do not overlap at " .. scale) end
        for _, a in ipairs(p.placements) do
          local f = a[1]
          if a[2] == g.body and f:IsShown() then
            local c = sim.bounds(f)
            assert(c[1] >= b[1] and c[1] + c[3] <= b[1] + b[3] + 0.1 and c[2] + c[4] <= b[2] + b[4] + 0.1,
              "controls stay inside their card at " .. scale)
          end
        end
        previous = b
      end
    end
    equal(p.actionGroup.card.title.text, "1. Choose an action", "required steps are card titles")
    click(p.beforeGroup.header)
    assert(not p.beforeGroup.body:IsVisible(), "optional cards fold")
  end
end)

test("History reflects the actual macro when an edit or delete is ignored", function()
  local sim = new("retail")
  local M, env = sim.ns.Macros, sim.env
  assert(M.Save("Kick", "/cast Kick", true))
  local created = M.Backups.All()[1]
  local edit, delete = env.EditMacro, env.DeleteMacro
  env.EditMacro = function() return false end
  assert(not M.Save("Kick", "/cast [@focus] Kick", true), "unchanged text is not a successful edit")
  equal(#M.Backups.All(), 1, "failed writes leave no history")
  env.EditMacro = edit
  env.DeleteMacro = function() end
  assert(not M.Backups.Undo(created), "an ignored deletion must stay retryable")
  assert(not created.undone and #sim.macros == 1)
  env.DeleteMacro = delete
  assert(M.Backups.Undo(created))
  equal(#sim.macros, 0, "deletion works on retry")
  sim:assertHealthy()
end)

test("ignored writes cannot evict older backups or complete a failed restore", function()
  local sim = new("retail")
  local M, env = sim.ns.Macros, sim.env
  for i = 1, 40 do assert(M.Save("Kick", "/say " .. i, false)) end
  local history = M.Backups.All()
  local edit = env.EditMacro
  env.EditMacro = function() error("write failed") end
  assert(not M.Save("Kick", "/say trial", false))
  equal(M.Backups.All()[40], history[40], "a failed edit cannot evict an older restore point")
  env.EditMacro = function() return 1 end
  assert(not M.Backups.Undo(history[1]) and not history[1].undone)
  env.EditMacro = edit
  assert(M.Backups.Undo(history[1]))
  equal(sim.macros[1].body, "/say 39", "the previous text returns")
  env.CreateMacro = function() return 1 end
  assert(not M.Save("New", "/sit", false))
  equal(M.Backups.All()[40], history[40], "failed creates keep the history")
end)

test("an older restore cannot delete a newer edit with the same text", function()
  local sim = new("cata")
  local M = sim.ns.Macros
  assert(M.Save("Kick", "/cast Kick", false))
  local initial = M.Backups.All()[1]
  assert(M.Save("Kick", "/cast [@focus] Kick", false))
  assert(M.Save("Kick", "/cast Kick", false))
  assert(not M.Backups.Undo(initial))
  equal(#sim.macros, 1, "the newer macro is still present")
  local history = M.Backups.All()
  assert(M.Backups.Undo(history[1]))
  assert(M.Backups.Undo(history[2]))
  assert(M.Backups.Undo(initial))
  equal(#sim.macros, 0, "the original creation is now safe to undo")
end)

test("History ignores broken metadata and cross-tab snapshots without hiding usable entries", function()
  local sim = new("retail")
  local M = sim.ns.Macros
  assert(M.Save("Safe", "/sit", false))
  local store = M.Host.Scope.Store("account")
  local records = store.macroBackups
  local created = records[1]
  local function bad(after, before)
    records[#records + 1] = { at = created.at, sequence = 12, after = after, before = before, reason = "broken" }
  end
  bad(nil)
  bad("unexpected")
  bad({ name = "Safe", body = {} })
  bad(created.after, { name = "Other", body = "/stand" })
  bad(created.after, { name = "Safe", body = "/stand", perCharacter = true })
  bad(created.after, false)
  bad({ name = "Safe", body = "/sit", perCharacter = true })
  records[#records + 1] = { at = math.huge, sequence = 0/0, after = created.after, reason = "bad date" }
  store.macroSequence = math.huge
  assert(M.Save("Next", "/stand", false))
  assert(store.macroSequence > created.sequence and store.macroSequence < math.huge)
  equal(#M.Backups.All(), 2, "both valid entries remain")
  sim:command("macros history")
  equal(#M.Backups.win.items, 2, "the browser skips unreadable entries")
  assert(not M.Backups.Undo(records[3]))
  assert(M.Backups.Undo(created))
  sim:assertHealthy()
end)

test("stale rank positions and duplicate macro names cannot overwrite another macro", function()
  local sim = new("retail")
  local M = sim.ns.Macros
  assert(M.Save("Kick", "/cast Kick", true))
  local target = M.Find("Kick", true)
  sim.macros[1] = { name = "Other", body = "/stand", perCharacter = true }
  assert(not M.Rewrite(target, "/sit"))
  equal(sim.macros[1].name, "Other", "the old slot has a new occupant")
  sim.macros[2] = { name = "Kick", body = "/cast Kick", perCharacter = true }
  sim.macros[3] = { name = "Kick", body = "/sit", perCharacter = true }
  assert(not M.Save("Kick", "/stand", true))
  assert(not M.Backups.Undo(M.Backups.All()[1]))
  equal(sim.macros[2].body, "/cast Kick", "first copy untouched")
  equal(sim.macros[3].body, "/sit", "second copy untouched")
end)

test("damaged macro lists cannot leave a partial import in the paste window", function()
  local sim = new("retail")
  local S, codec = sim.ns.Macros.Share, sim.ns.Codec
  sim:command("macros import")
  local good = S.Encode({ { name = "Sit", body = "/sit" } })
  local raw = codec.Decode64(good)
  for _, text in ipairs({ codec.Encode64(raw .. ";"), codec.Encode64(raw .. ";" .. raw),
      S.Encode({ { name = "Sit\nStand", body = "/sit" } }), S.Encode({ { name = "Sit", body = "/sit\0/say hello" } }) }) do
    S.window.box:SetText(good)
    assert(S.window.list and #S.window.list == 1)
    S.window.box:SetText(text)
    assert(not S.window.list and not S.window.checks and S.window.preview.text == "")
    click(S.window.actions.asExported)
    assert(not S.review and #sim.macros == 0)
  end
  sim:assertHealthy()
end)

test("the editor does not overwrite another edit and accepts a fresh copy", function()
  local sim = new("retail")
  local M = sim.ns.Macros
  assert(M.Save("Kick", "/cast Kick", true))
  sim:command("macros build")
  local P = M.BuildPanel
  P.Load(M.Find("Kick", true))
  P.frame.code:SetText("/cast [@focus] Kick")
  sim.macros[1].body = "/cast [@mouseover] Kick"
  sim:event("UPDATE_MACROS")
  click(P.frame.save)
  equal(sim.macros[1].body, "/cast [@mouseover] Kick", "manual text is retained")
  equal(P.SaveStatus(), "failed", "the conflict appears beside Save")
  assert(P.frame.saveNote.text:find("changed", 1, true))
  P.Load(M.Find("Kick", true))
  P.frame.code:SetText("/cast [@focus] Kick")
  click(P.frame.save)
  equal(sim.macros[1].body, "/cast [@focus] Kick", "the latest version can be edited")
  sim:assertHealthy()
end)

test("macro import refuses a changed destination before writing the first entry", function()
  local sim = new("cata")
  local M, S = sim.ns.Macros, sim.ns.Macros.Share
  sim:command("macros import")
  S.window.box:SetText(S.Encode({ { name = "First", body = "/sit" }, { name = "Second", body = "/stand" } }))
  S.Review(false)
  sim.macros[1] = { name = "Second", body = "/say mine" }
  click(S.review.actions[4])
  equal(#sim.macros, 1, "a late conflict blocks the entire reviewed list")
  assert(S.review:IsShown() and S.review.status.text:find("Second", 1, true))
  S.Review(false)
  equal(S.decisions[2].action, "skip", "a fresh review sees the conflict")
  S.decisions[2].action = "replace"
  sim.macros[1].body = "/say changed"
  click(S.review.actions[4])
  equal(#sim.macros, 1, "a replace decision cannot overwrite later edits")
  equal(sim.macros[1].body, "/say changed", "the manual change stays")
  S.decisions[2] = { action = "rename", name = "Renamed" }
  click(S.review.actions[4])
  equal(#sim.macros, 3, "renaming resolves the conflict")
  assert(M.Find("Renamed", false) and not S.review:IsShown())
  sim:assertHealthy()
end)

test("bulk updates index each tab and verify the actual contents of each slot", function()
  local sim = new("retail")
  local M, env = sim.ns.Macros, sim.env
  local S, list = M.Share, {}
  for i = 1, 150 do
    local name, character = "M" .. i, i > 120
    sim.macros[i] = { name = name, body = "/sit", perCharacter = character }
    list[i] = { name = name, body = "/stand", perCharacter = character }
  end
  local info, reads = env.GetMacroInfo, 0
  env.GetMacroInfo = function(index) reads = reads + 1; return info(index) end
  S.ShowImport()
  local plan = assert(S.Plan(list))
  assert(S.Import(nil, plan))
  assert(reads <= 6 * #list, "lookup and verification stay linear across both tabs, got " .. reads .. " reads")
  for _, macro in ipairs(sim.macros) do equal(macro.body, "/stand", "each target changed") end
  equal(#M.Backups.All(), 40, "bounded history after a large import")
  sim:assertHealthy()
end)

test("an import rechecks slots after a reorder and refuses late changes", function()
  local sim = new("cata")
  local S, env = sim.ns.Macros.Share, sim.env
  local list = {}
  for i = 1, 3 do
    sim.macros[i] = { name = "M" .. i, body = "/sit" }
    list[i] = { name = "M" .. i, body = "/say " .. i }
  end
  S.ShowImport()
  local plan = assert(S.Plan(list))
  local edit = env.EditMacro
  env.EditMacro = function(index, name, ...)
    edit(index, name, ...)
    if name == "M1" then
      sim.macros[2], sim.macros[3] = sim.macros[3], sim.macros[2]
      sim.macros[2].body = "/say edited elsewhere"
    end
  end
  local ok, why = S.Import(false, plan)
  assert(not ok and why:find("M3", 1, true))
  equal(sim.macros[3].name, "M2", "the moved slot was found")
  equal(sim.macros[3].body, "/say 2", "verified move succeeds")
  equal(sim.macros[2].body, "/say edited elsewhere", "lost update prevented")
  equal(#sim.ns.Macros.Backups.All(), 2, "only completed writes are undoable")
  sim:assertHealthy()
end)

test("History asks before a restore that cannot be undone", function()
  local sim = new("cata")
  local M = sim.ns.Macros
  assert(M.Save("Kick", "/cast Kick", false))
  assert(M.Save("Kick", "/cast [@focus] Kick", false))
  sim:command("macros history")
  local w = M.Backups.win
  local undo = w.actions[1]
  w:Select(1)
  click(undo)
  equal(sim.macros[1].body, "/cast [@focus] Kick", "the first click only asks")
  assert(w.status.text:find("Click Undo change again", 1, true), "and explains: " .. tostring(w.status.text))
  w:Select(2)
  click(undo)
  equal(#sim.macros, 1, "another backup asks again instead of deleting")
  w:Select(1)
  click(undo)
  click(undo)
  equal(sim.macros[1].body, "/cast Kick", "the second click restores")
  w:Hide(); w:Show()
  w:Select(2)
  sim:setCombat(true)
  click(undo)
  assert(w.status.text:find("Leave combat", 1, true), "blocked restores say why without arming")
  sim:setCombat(false)
end)
