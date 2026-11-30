local test, new, equal = ...

local function rowNames(core)
  local names = {}
  for _, row in ipairs(core.rows) do
    if row:IsShown() then names[#names + 1] = row.entry.key end
  end
  return table.concat(names, ",")
end

for _, client in ipairs({ "cata", "retail", "forever" }) do
for _, live in ipairs({ false, true }) do
test(client .. " stable rows keep updating priorities with live scores " .. tostring(live), function()
  local sim = new(client)
  local C = sim.ns.Core
  assert(C.SetOption("liveSort", live))
  sim:enemy("Alpha")
  local beta = sim:enemy("Beta")
  sim:join()
  equal(C.O("prioritySort"), false, "row sorting is opt-in")
  local order = rowNames(C)
  equal(order, "Alpha-Realm,Beta-Realm", "initial roster is alphabetical")
  local binding = C.rows[2].attrs.macrotext1
  beta.marker = 8
  sim:advance(0.5)
  equal(C.order[1], sim:entry("Beta"), "priority still reacts to the skull marker")
  equal(C.rows[2].rank.text, "1", "rank moves without moving the enemy")
  equal(C.rows[2].gap.text, "NOW", "live recommendation is visible on its own row")
  equal(C.callEntry, sim:entry("Beta"), "callout follows the recommendation")
  equal(rowNames(C), order, "priority changes do not move rows outside combat")
  equal(C.rows[2].attrs.macrotext1, binding, "click binding is unchanged")
  assert(not C.lockIcon:IsShown(), "rank and position differences are not pending layout")
  assert(not C.hero:IsShown() and not C.heroBtn:IsShown(), "suggested-target card starts hidden")
  sim:click(C.rows[2])
  equal(sim.units.target, beta, "the same row still selects Beta")

  beta.yards = 80
  sim:advance(0.5)
  equal(C.killNow, sim:entry("Alpha"), "reach updates the recommendation independently")
  equal(rowNames(C), order, "range does not move rows")
  beta.dead = true
  sim:advance(0.5)
  equal(C.rows[2].gap.text, "DEAD", "death is shown in place")
  equal(rowNames(C), order, "death keeps the row")
  beta.dead, beta.yards = false, 20
  sim:advance(0.5)
  equal(rowNames(C), order, "resurrection keeps the row")

  sim:setCombat(true)
  sim:enemy("Aardvark")
  sim:event("UPDATE_BATTLEFIELD_SCORE")
  sim:advance(0.5)
  equal(rowNames(C), order, "new enemy waits for combat to end")
  sim:setCombat(false)
  equal(rowNames(C), order .. ",Aardvark-Realm", "new arrivals append instead of moving existing rows")
  sim:assertHealthy()
end)
end
end

test("priority sorting is optional, persists and defers secure rows in combat", function()
  local sim = new("cata")
  local C = sim.ns.Core
  sim:enemy("Alpha")
  local beta = sim:enemy("Beta", { marker = 8 })
  sim:join()
  equal(C.rows[1].entry.key, "Alpha-Realm", "default ignores priority for position")
  sim:setCombat(true)
  assert(C.SetOption("prioritySort", true))
  sim:advance(0.5)
  equal(C.rows[1].entry.key, "Alpha-Realm", "sorting waits for combat exit")
  assert(C.lockIcon:IsShown(), "pending reorder is identified")
  sim:click(C.rows[2]); equal(sim.units.target, beta, "combat click still matches the displayed name")
  sim:setCombat(false)
  equal(C.rows[1].entry.key, "Beta-Realm", "opt-in follows priority")
  assert(not C.lockIcon:IsShown())

  assert(C.SetOption("prioritySort", false))
  sim:advance(0.5)
  beta.marker = nil
  sim:advance(0.5)
  equal(C.order[1].key, "Alpha-Realm", "priority continues to change")
  equal(C.rows[1].entry.key, "Beta-Realm", "turning sorting off keeps the current positions")
  assert(C.SetOption("prioritySort", true))
  sim:event("PLAYER_LOGOUT")
  local again = new("cata", C.db, function(_, env) env.HighgroundCharDB = sim.env.HighgroundCharDB end)
  equal(again.ns.Core.O("prioritySort"), true, "explicit sorting choice survives reload")
  again.ns.Core.ResetTuning()
  equal(again.ns.Core.O("prioritySort"), true, "resetting target tuning keeps the enemy list")
  sim:assertHealthy(); again:assertHealthy()
end)

test("new matches discard the old display order and a row limit shows the top targets", function()
  local sim = new("retail", { rows = 1 })
  sim:enemy("Alpha")
  sim:enemy("Beta", { marker = 8 })
  sim:join()
  local C = sim.ns.Core
  equal(C.EnemyList(), "top", "fewer rows than the team are the top targets")
  equal(C.O("prioritySort"), false, "without the sorting option")
  equal(C.rows[1].entry.key, "Beta-Realm", "the best target fills the only row")
  equal(C.callEntry.key, "Beta-Realm", "and is recommended")
  assert(not C.rows[2]:IsShown())
  C.SetRows(2)
  equal(C.rows[2].entry.key, "Alpha-Realm", "increasing the limit reveals the next target")
  sim:leave()
  sim:join()
  equal(rowNames(C), "Beta-Realm,Alpha-Realm", "fresh match rebuilds the roster best first")
  for i, row in ipairs(C.rows) do
    if row:IsShown() then equal(row.entry, C.displayOrder[i], "binding points at this match's entry") end
  end
  sim:assertHealthy()
end)

test("disabling priority sorting in combat cancels its pending reorder", function()
  local sim = new("retail", { prioritySort = true })
  local alpha = sim:enemy("Alpha", { marker = 8 })
  local beta = sim:enemy("Beta")
  sim:join()
  local C = sim.ns.Core
  sim:setCombat(true)
  alpha.marker, beta.marker = nil, 8
  sim:advance(0.5)
  assert(C.lockIcon:IsShown(), "reorder is queued")
  C.SetOption("prioritySort", false)
  sim:advance(0.5)
  assert(not C.lockIcon:IsShown(), "queued reorder is cancelled")
  sim:setCombat(false)
  equal(rowNames(C), "Alpha-Realm,Beta-Realm", "the visible order remains stable after combat")
  equal(C.order[1].key, "Beta-Realm", "rank still follows priority")
  sim:assertHealthy()
end)

test("each size keeps its own enemy list and top targets stay best first", function()
  local sim = new("cata")
  sim.rated = false
  local C, CS = sim.ns.Core, sim.ns.CharacterSettings
  assert(CS.Select("bg40"))
  assert(C.SetEnemyList("top"))
  equal(C.db.rows, 10, "epic starts with the top ten")
  assert(CS.Select("bg15"))
  equal(C.EnemyList(), "fixed", "other sizes keep every enemy in place")
  local alpha = sim:enemy("Alpha")
  local beta = sim:enemy("Beta", { marker = 8 })
  sim:enemy("Gamma")
  sim:join() -- Arathi Basin: 15v15
  equal(rowNames(C), "Alpha-Realm,Beta-Realm,Gamma-Realm", "every enemy in arrival order")
  equal(C.subtitle.text, "3", "the whole team")

  assert(C.SetEnemyList("top", 2))
  equal(rowNames(C), "Beta-Realm,Alpha-Realm", "the top two, best first, at once")
  sim:advance(0.5)
  equal(C.subtitle.text, "Top 2/3", "the header says the list is cut")
  assert(C.SetEnemyList("top", 99))
  equal(C.db.rows, 14, "a top list stays below the team")
  sim:advance(0.5)
  equal(C.subtitle.text, "3", "a top list everyone fits in is not cut")

  assert(C.SetEnemyList("top", 1))
  sim:setCombat(true)
  alpha.marker, beta.marker = 8, nil
  sim:advance(0.5)
  equal(rowNames(C), "Beta-Realm", "secure rows keep their target in combat")
  assert(C.lockIcon:IsShown(), "a better target waits for combat to end")
  sim:setCombat(false)
  equal(rowNames(C), "Alpha-Realm", "the new best target after combat")

  assert(C.SetEnemyList("sorted"))
  equal(C.EnemyList(), "sorted", "best first"); equal(C.db.rows, C.MAX_ROWS, "every enemy")
  equal(rowNames(C), "Alpha-Realm,Beta-Realm,Gamma-Realm", "every enemy, best first")
  beta.marker, alpha.marker = 8, nil
  sim:advance(0.5)
  assert(C.SetEnemyList("fixed"))
  equal(C.O("prioritySort"), false, "sorting off")
  equal(rowNames(C), "Beta-Realm,Alpha-Realm,Gamma-Realm", "fixed order keeps the rows where they are")
  equal(C.SetEnemyList("best"), false, "unknown lists are refused")
  sim:leave()
  assert(CS.Select("bg40"))
  equal(C.EnemyList(), "top", "epic kept its list"); equal(C.db.rows, 10, "and its top ten")
  sim:assertHealthy()
end)

test("the Appearance enemy list, the cogwheel and size previews show the same list", function()
  local sim = new("cata")
  local C, O, CS = sim.ns.Core, sim.ns.Options, sim.ns.CharacterSettings
  sim.ns.Hub.Open("battlegrounds-appearance")
  local page = O.byKey["battlegrounds-appearance"]
  local count = page.topTargets
  equal(page.enemyList:GetValue(), "fixed", "every enemy in place by default")
  assert(count.off and not count.stepper.plus:IsEnabled(), "the count waits for Top targets")
  page.enemyList:SetValue("top")
  equal(C.db.rows, 5, "10v10 starts with the top five")
  assert(not count.off and count.stepper.plus:IsEnabled(), "the count is usable")
  count.stepper.plus:Click()
  equal(C.db.rows, 6, "plus shows one more target")
  for _ = 1, 5 do count.stepper.plus:Click() end
  equal(C.db.rows, 9, "the count stops below the team")
  equal(count.stepper.box:GetText(), "9", "and shows it")
  count.reset:Click()
  equal(C.db.rows, 5, "Default restores the size's count")
  page.enemyList:SetValue("sorted")
  equal(C.EnemyList(), "sorted", "best first"); assert(count.off, "the count waits again")

  local labels = {}
  for _, item in ipairs(sim.ns.PanelControls.Items("enemies")) do labels[item.text] = item end
  assert(labels["Show the top 5"] and not labels["Show the top 10"], "10v10 offers only lists shorter than the team")
  labels["Show the top 5"].run()
  equal(C.EnemyList(), "top", "the cogwheel picks top targets"); equal(C.db.rows, 5, "five of them")
  labels["Show all enemies"].run()
  equal(C.EnemyList(), "sorted", "all enemies keeps the order choice")

  assert(CS.Select("bg40"))
  labels = {}
  for _, item in ipairs(sim.ns.PanelControls.Items("enemies")) do labels[item.text] = item end
  assert(labels["Show the top 10"], "epic offers the top ten")
  labels["Show the top 10"].run()
  assert(CS.TogglePreview())
  sim:advance(1)
  local shown = 0
  for _, row in ipairs(C.rows) do if row:IsShown() then shown = shown + 1 end end
  equal(shown, 10, "the epic preview lists the top ten")
  assert(C.subtitle.text:find("Top 10/40", 1, true) == 1, "of its forty sample enemies: " .. C.subtitle.text)
  for i = 2, 10 do
    assert(C.rows[i - 1].entry.score >= C.rows[i].entry.score, "best first")
  end
  CS.StopPreview()
  sim:assertHealthy()
end)

test("card visibility and the default theme survive reloads and saved setups", function()
  local sim = new("cata", {})
  local C, CS = sim.ns.Core, sim.ns.CharacterSettings
  equal(sim.ns.Theme.Current(), "highground", "unset legacy palette uses the new default")
  equal(C.ShowsElement("hero"), false, "unset legacy card is hidden")
  C.SetElement("hero", true)
  sim.ns.Theme.Use("highground")
  local cards, general = CS.Export("battlegrounds"), CS.Export("shared")
  sim:event("PLAYER_LOGOUT")
  local again = new("cata", C.db, function(_, env) env.HighgroundCharDB = sim.env.HighgroundCharDB end)
  equal(again.ns.Theme.Current(), "highground", "explicit Highground choice survives reload")
  equal(again.ns.Core.ShowsElement("hero"), true, "explicit card choice survives reload")
  C.SetElement("hero", false)
  sim.ns.Theme.Use("classcolors")
  local _, _, index = CS.Import(cards, "Card on")
  assert(CS.Copy({ import = index }, "battlegrounds"))
  _, _, index = CS.Import(general, "Card on")
  assert(CS.Copy({ import = index }, "shared"))
  equal(C.ShowsElement("hero"), true, "copying the saved export restores the opt-in")
  equal(sim.ns.Theme.Current(), "highground", "copying the general export restores its palette")
  sim:assertHealthy(); again:assertHealthy()
end)

for _, client in ipairs({ "cata", "retail", "forever" }) do
test(client .. " an enemy leaving between ticks never loops the panel layout", function()
  local sim = new(client)
  local C = sim.ns.Core
  sim:enemy("Alpha")
  sim:enemy("Beta")
  sim:join()
  equal(rowNames(C), "Alpha-Realm,Beta-Realm", "both enemies listed")
  -- Before the fix, each render laid out the departed row again, forever.
  local layout, calls = C.Layout, 0
  C.Layout = function(...)
    calls = calls + 1
    assert(calls < 10, "layout loop")
    return layout(...)
  end
  table.remove(sim.scores) -- Beta leaves the scoreboard
  sim:event("UPDATE_BATTLEFIELD_SCORE") -- the roster drops Beta before the next tick
  sim:setCombat(false) -- leaving combat renders at once
  equal(rowNames(C), "Alpha-Realm", "the departed enemy's row is gone")
  equal(calls, 1, "one layout")
  equal(#C.displayOrder, 1, "out of the display order")
  equal(#C.order, 1, "and the priority order")
  sim:advance(1)
  equal(rowNames(C), "Alpha-Realm", "the next tick agrees")
  C.Layout = layout
  sim:assertHealthy()
end)
end

test("a row Layout can't settle costs one extra layout, not a loop", function()
  local sim = new("retail")
  local C = sim.ns.Core
  sim:enemy("Alpha")
  sim:join()
  local layout, calls = C.Layout, 0
  C.Layout = function(...)
    calls = calls + 1
    assert(calls < 10, "layout loop")
    return layout(...)
  end
  -- An entry the roster no longer has, still listed for display.
  C.displayOrder[#C.displayOrder + 1] = { key = "Ghost-Realm", display = "Ghost" }
  C.Render()
  equal(calls, 1, "laid out once, then rendered without laying out again")
  C.Layout = layout
  sim:advance(1)
  equal(rowNames(C), "Alpha-Realm", "the next tick rebuilds the display order")
  sim:assertHealthy()
end)

test("a hidden kill-order panel skips its rows while the scope follows your target", function()
  local sim = new("cata")
  local C = sim.ns.Core
  sim:enemy("Alpha")
  local beta = sim:enemy("Beta")
  sim:join()
  local health, drawn = C.UpdateHealth, 0
  C.UpdateHealth = function(...) drawn = drawn + 1; return health(...) end
  C.SetFeature("killorder", false)
  assert(not C.frame:IsShown(), "panel hidden")
  drawn = 0
  sim.units.target = beta
  sim:advance(1)
  equal(drawn, 0, "no row drawn while hidden")
  assert(C.sniper:IsShown(), "the scope still follows your target")
  beta.dead = true
  sim:advance(0.5)
  C.SetFeature("killorder", true)
  sim:advance(0.5)
  assert(drawn > 0, "rows drawn again once shown")
  equal(C.rows[2].gap.text, "DEAD", "with what changed while hidden")
  C.UpdateHealth = health
  sim:assertHealthy()
end)

test("a guided preview started in combat shows its panel once combat ends", function()
  local sim = new("cata")
  local C = sim.ns.Core
  C.SetFeature("killorder", false)
  sim:setCombat(true)
  C.StartTest(true)
  assert(not C.frame:IsShown(), "secure panel waits for combat to end")
  sim:setCombat(false)
  assert(C.frame:IsShown(), "the guide's panel shows without target recommendations")
  C.StopTest()
  sim:assertHealthy()
end)
