local test, new, equal = ...

for _, client in ipairs({ "cata", "retail" }) do
  test(client .. " manifest boots, enters a match and renders a secure target", function()
    local sim = new(client)
    equal(sim.ns.CLIENT, client, "correct class configuration")
    equal(sim.ns.IsActive(), false, "inactive before match")
    sim:enemy("Enemy")
    sim:join()
    equal(sim.ns.IsActive(), true, "match activates addon")
    equal(#sim.ns.Test.order, 1, "scoreboard reaches roster")
    equal(sim.ns.GetKillNow().key, "Enemy-Realm", "observed enemy selected")
    equal(sim.env.HighgroundTargetButton.attrs.macrotext, "/targetexact Enemy", "secure target bound")
    equal(sim.env.HighgroundRow1.entry.key, "Enemy-Realm", "rendered row bound")
    assert(sim.env.HighgroundFrame:IsShown() and sim.scoreRequests > 0)
    equal(sim.ns.pinProviders(), 2, "both map canvases attached from XML")
    sim:leave()
    equal(sim.ns.IsActive(), false, "leaving stops addon")
    equal(next(sim.ns.enemies), nil, "roster clears")
    equal(sim.env.HighgroundFrame:IsShown(), false, "panel hides")
  end)
end

test("the active panel changes from world to battleground and back without a blank zone", function()
  local s = new("retail")
  local C, N = s.ns.Core, s.ns.Nearby
  s.env.IsInGroup = function() return true end
  N.Note("Wild-Realm", "WARRIOR", 60)
  C.CheckZone()
  assert(s.ns.InWorldFight(), "nearby group fight is active")
  s:enemy("Enemy")
  local before = s.scoreRequests or 0
  s:join()
  assert(s.ns.IsActive() and s.env.HighgroundFrame:IsShown(), "the battleground instance shows the enemy panel")
  assert((s.scoreRequests or 0) > before, "the match requests scores on arrival")
  local inMatch = s.scoreRequests
  s:advance(6)
  assert(s.scoreRequests > inMatch, "a live score ticker follows the transition")
  s:leave()
  assert(s.ns.InWorldFight() and not s.env.HighgroundFrame:IsShown(), "nearby ranks take over again")
  local back = s.scoreRequests
  s:advance(6)
  equal(s.scoreRequests, back, "score requests stop outside the match")
  s:assertHealthy()
end)

test("back-to-back battlegrounds ask the new team for scores and tags immediately", function()
  local sim = new("retail")
  sim:enemy("Scout")
  sim:join()
  local count = sim.scoreRequests
  sim:join(1339, 2107, "Warsong Gulch")
  assert(sim.scoreRequests > count, "a new world starts a new scoreboard request")
  local asks = 0
  for _, m in ipairs(sim.sent) do if m.prefix == "HighgroundS" and m.message == "R" then asks = asks + 1 end end
  equal(asks, 2, "one request for each team")
end)

test("entering a real match during a preview starts team sharing only once", function()
  for _, start in ipairs({ "bg test", "test", "guide enemies" }) do
    local s = new("retail")
    s:command(start)
    s:advance(0.5)
    s:enemy("Enemy")
    s:join()
    local asked = 0
    for _, m in ipairs(s.sent) do if m.prefix == "HighgroundS" and m.message == "R" then asked = asked + 1 end end
    equal(asked, 1, start .. " gives the match one tag request")
    assert(s.ns.IsActive() and not s.ns.Core.testMode, "only the live scoreboard remains")
  end
end)

test("a target burst has one trailing refresh and a world change retires it", function()
  local sim = new("retail")
  sim:enemy("Enemy")
  sim:join()
  local C, count = sim.ns.Core, 0
  local tick = C.Tick
  C.Tick = function() count = count + 1; tick() end
  sim:event("PLAYER_TARGET_CHANGED")
  sim:advance(0.07)
  for _ = 1, 25 do sim:event("PLAYER_FOCUS_CHANGED") end
  equal(count, 1, "same window")
  sim:advance(0.05)
  equal(count, 2, "trailing refresh uses the remainder of the window")
  sim:event("PLAYER_TARGET_CHANGED")
  sim:event("PLAYER_ENTERING_WORLD")
  local before = count
  sim:advance(0.11)
  equal(count, before, "no old target refresh reaches the next team")
  sim:event("PLAYER_FOCUS_CHANGED")
  equal(count, before + 1, "the first current focus change is immediate")
end)

test("Retail upgrades activate in every unrated battleground", function()
  local sim = new("retail", { allBGs = false }, function(s) s.rated, s.blitz = false, false end)
  sim:enemy("Enemy")
  for id, config in pairs(sim.ns.BattlegroundConfigs) do
    local maps = config.games.retail
    if maps then
      sim:join(maps.ui and maps.ui[1] or 0, maps.inst[1], config.name)
      assert(sim.ns.Core.active and sim.ns.Core.frame:IsVisible(), config.name .. " activates after upgrade")
      equal(sim.ns.Core.currentBG.id, id, "correct battleground detected")
      equal(sim.env.HighgroundRow1.entry.key, "Enemy-Realm", "live roster rendered")
      sim:leave()
      assert(not sim.ns.Core.active and not sim.ns.Core.frame:IsVisible(), "leaving hides the panel")
    end
  end
end)

test("filtered scoreboard keeps enemies and consecutive matches clear observations", function()
  local sim = new("cata")
  sim:enemy("OldEnemy")
  sim:join()
  local first = sim:entry("OldEnemy")
  sim.scores = { sim.scores[1] }
  sim:event("UPDATE_BATTLEFIELD_SCORE")
  equal(sim:entry("OldEnemy"), first, "partial scoreboard retains roster")
  equal(sim.scoreFilter, -1, "requests both factions")
  sim:leave()
  sim.units.nameplate1 = nil
  sim:enemy("NewEnemy")
  sim:join()
  equal(sim:entry("OldEnemy"), nil, "old roster discarded")
  equal(sim.ns.Test.intel["OldEnemy-Realm"], nil, "old map observations discarded")
  equal(sim.ns.GetKillNow().key, "NewEnemy-Realm", "next match selects fresh enemy")
  equal(sim.env.HighgroundTargetButton.attrs.macrotext, "/targetexact NewEnemy", "macro updates")
end)

test("saved settings migrate and separate addon instances remain isolated", function()
  local cata = new("cata", { scale = 1, points = { kit42292 = 11 }, disabledCooldowns = { [45438] = true } })
  local retail = new("retail")
  equal(cata.env.HighgroundDB.scale, 0.8, "old default scale migrates")
  equal(cata.env.HighgroundDB.points.trinketDown, 11, "old spell override migrates")
  equal(cata.env.HighgroundDB.points.kit42292, nil, "legacy key removed")
  assert(cata.ns.Core ~= retail.ns.Core and cata.ns.Options ~= retail.ns.Options)
  assert(cata.ns.Kits and not retail.ns.Kits)
  cata:command("bg test")
  assert(cata.env.HighgroundFrame:IsShown() and #cata.ns.Test.order > 0, "preview renders via slash command")
  equal(retail.ns.IsActive(), false, "preview cannot affect another instance")
  cata:command("bg test")
  equal(cata.ns.IsActive(), false, "preview toggles off")
end)

test("cross-faction side comes from your own scoreboard row before enemies appear", function()
  local sim = new("cata", { gyLearned = { [1956] = {
    { team = "A", x = 0.47, y = 0.26, label = "north", fromPlace = true },
    { team = "A", x = 0.43, y = 0.37, label = "Mage Tower", exact = true },
  } } })
  equal(#sim.env.HighgroundDB.gyLearned[1956], 1, "start areas learned under a guessed side are dropped")
  equal(sim.env.HighgroundDB.gyLearned[1956][1].label, "Mage Tower", "located graveyards are kept")
  sim.scores[1].faction = 0 -- an Alliance character queued onto the Horde side
  sim:join()
  equal(sim.env.UnitFactionGroup("player"), "Alliance", "character faction differs from match side")
  equal(sim.ns.GetAllyFaction(), 0, "own scoreboard row decides the side")
end)

test("enemies arriving on the scoreboard after the first render get rows", function()
  local sim = new("cata")
  sim:enemy("First")
  sim:join()
  equal(sim.env.HighgroundRow1.entry.key, "First-Realm", "first enemy rendered")
  sim:enemy("Second")
  sim:enemy("Third")
  sim:event("UPDATE_BATTLEFIELD_SCORE")
  sim:advance(3)
  equal(#sim.ns.Test.order, 3, "roster grows")
  local bound = {}
  for i = 1, 3 do
    local e = sim.env["HighgroundRow" .. i].entry
    if e then bound[e.key] = true end
  end
  assert(bound["First-Realm"] and bound["Second-Realm"] and bound["Third-Realm"], "every enemy has a row")
end)

test("a full Arathi Basin team gets a row for every enemy", function()
  local sim = new("cata", { rows = 10 })
  equal(sim.env.HighgroundDB.rows, 40, "old ten-row default now shows everyone")
  for i = 1, 15 do sim:enemy("Enemy" .. i) end
  sim:join()
  equal(#sim.ns.Test.order, 15, "whole team on the roster")
  assert(sim.env.HighgroundRow15.entry and sim.env.HighgroundRow15:IsShown(), "fifteenth enemy rendered")
  equal(sim.env.HighgroundRow16.entry, nil, "no extra rows")
  sim:command("rows 8")
  sim:advance(1)
  equal(sim.env.HighgroundRow9.entry, nil, "a chosen cap still applies")
  equal(new("cata", { rows = 12 }).env.HighgroundDB.rows, 12, "a custom row count is kept")
end)

test("Hide quest tracker covers Blizzard's and Questie's trackers and restores both", function()
  local sim = new("retail")
  local env = sim.env
  sim.ns.Core.db.hideTracker = true
  -- Questie builds its tracker after login; its own Show restores it.
  local questie = env.CreateFrame("Frame", "Questie_BaseFrame", env.UIParent)
  env.Questie_BaseFrame = questie
  local shownByQuestie = 0
  local tracker = { Show = function() shownByQuestie = shownByQuestie + 1; questie:Show() end }
  env.QuestieLoader = { ImportModule = function(_, name) return name == "QuestieTracker" and tracker or nil end }
  sim:enemy("Enemy")
  sim:join()
  sim:advance(0.5)
  equal(env.WatchFrame:IsShown(), false, "Blizzard's tracker hidden")
  equal(questie:IsShown(), false, "Questie's tracker hidden")
  questie:Show() -- Questie shows it again on a quest update
  equal(questie:IsShown(), false, "Questie's re-show is hidden again")
  sim:setCombat(true)
  questie:Show()
  equal(questie:GetAlpha(), 0, "in combat it only fades: its item buttons are secure")
  sim:setCombat(false)
  sim:advance(0.5)
  equal(questie:IsShown(), false, "hidden once combat ends")
  equal(questie:GetAlpha(), 1, "alpha back for the next show")
  sim:leave()
  sim:advance(0.5)
  equal(env.WatchFrame:IsShown(), true, "Blizzard's tracker restored")
  equal(shownByQuestie, 1, "Questie restores its own tracker")
  equal(questie:IsShown(), true, "Questie's tracker back after the battleground")
end)

test("match history reads your own score row by GUID without scanning names", function()
  local sim = new("retail")
  sim:join()
  sim.units.player.guid = "Player-1-77"
  -- A name the row-by-row comparison would not match: only the GUID finds it.
  sim.scores[#sim.scores + 1] = { name = "Someone Else", guid = "Player-1-77", faction = 1, killingBlows = 7 }
  sim:event("UPDATE_BATTLEFIELD_SCORE")
  equal(sim.ns.MatchHistory.current.stats.killingBlows, 7, "your row's stats")
end)
