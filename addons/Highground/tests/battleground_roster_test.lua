-- Scoreboard roster (core/Roster.lua): which team is yours when your own
-- row is missing, filtered or unreadable scoreboards, class names and
-- enemies leaving. Run from addons/Highground: luajit tests/battleground_roster_test.lua
local t = dofile("../../tools/harness.lua")("battleground roster")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local equal = t.equal

-- A Cata match whose scoreboard lacks your own row (cross-realm names that
-- do not match, a row still loading).
local function withoutOwnRow(configure)
  local sim = new("cata", {}, configure)
  sim.scores = {
    { name = "Ally-Realm", classToken = "PRIEST", faction = 1 },
    { name = "Buddy-Realm", classToken = "ROGUE", faction = 1 },
    { name = "Foe-Realm", classToken = "MAGE", faction = 0 },
    { name = "Rival-Realm", classToken = "WARRIOR", faction = 0 },
  }
  return sim
end

local function join(sim)
  sim.inBG, sim.mapID, sim.instanceID, sim.mapName = true, 1460, 489, "Warsong Gulch"
  sim:event("PLAYER_ENTERING_WORLD"); sim:event("UPDATE_BATTLEFIELD_SCORE"); sim:advance(1)
end

t.test("two group members on the scoreboard decide your team", function()
  local sim = withoutOwnRow()
  sim.members = 2
  sim.units.raid1 = { name = "Ally" }
  sim.units.raid2 = { name = "Buddy" }
  sim.env.GetBattlefieldArenaFaction = nil
  join(sim)
  local Core = sim.ns.Core
  equal(Core.allyFaction, 1, "majority of your group")
  assert(Core.enemies["Foe-Realm"] and Core.enemies["Rival-Realm"], "enemy team listed")
  equal(Core.enemies["Ally-Realm"], nil, "teammates are not enemies")
end)

t.test("one group member is not enough; the arena faction is the fallback", function()
  local sim = withoutOwnRow()
  sim.members = 1
  sim.units.raid1 = { name = "Foe" } -- a stale or wrong group entry
  sim.faction = 0
  join(sim)
  equal(sim.ns.Core.allyFaction, 0, "client's battleground faction used")
  assert(sim.ns.Core.enemies["Ally-Realm"], "the other side is the enemy")
end)

t.test("an unknown team leaves the roster empty and says why", function()
  local sim = withoutOwnRow()
  sim.members = 0
  sim.env.GetBattlefieldArenaFaction = function() return 7 end -- not on this scoreboard
  join(sim)
  local Core = sim.ns.Core
  equal(Core.allyFaction, nil, "team unknown")
  equal(Core.rosterStatus, "can't tell which team is yours", "status for /hg err")
  equal(next(Core.enemies), nil, "nobody guessed as an enemy")
end)

t.test("a scoreboard filtered to one team keeps enemies and is reset once closed", function()
  local sim = new("cata", {})
  sim:enemy("Kept")
  sim:join(1460, 489, "Warsong Gulch")
  local Core = sim.ns.Core
  assert(Core.enemies["Kept-Realm"], "enemy listed")
  local all = sim.scores
  sim.scores = { all[1] } -- only your team's tab
  sim.scoreFilter = nil
  sim:event("UPDATE_BATTLEFIELD_SCORE"); sim:advance(1)
  equal(sim.scoreFilter, -1, "filter reset to both teams")
  assert(Core.enemies["Kept-Realm"], "enemy kept on a one-team read")
  equal(Core.rosterStatus, "enemy team not on scoreboard yet", "status explains the wait")
  sim.scores = all
  sim:event("UPDATE_BATTLEFIELD_SCORE"); sim:advance(1)
  equal(Core.rosterStatus, nil, "full read clears the status")
  table.remove(sim.scores, 2)
  sim.scores[#sim.scores + 1] = { name = "Late-Realm", classToken = "PALADIN", faction = 0 }
  sim:event("UPDATE_BATTLEFIELD_SCORE"); sim:advance(1)
  equal(Core.enemies["Kept-Realm"], nil, "an enemy who left is dropped")
  assert(Core.enemies["Late-Realm"], "a new enemy is added")
end)

t.test("enemy map aliases follow complete scoreboard changes and forget departed sightings", function()
  local sim = new("cata", {})
  local _, token = sim:enemy("Twins")
  sim.units[token] = nil
  sim:join()
  local I = sim.ns.Intel
  equal(I.EnemyKey("Twins"), "Twins-Realm", "initial short name")
  I.Record("Twins-Realm", 0.1, 0.2, 3, I.myName, sim.now, nil, "coords")
  I.mine["Twins-Realm"] = true
  sim.scores[3] = { name = "Twins-Other", classToken = "MAGE", faction = 0 }
  sim.ns.Core.RefreshRoster()
  equal(I.EnemyKey("Twins"), nil, "a second player invalidates the alias")
  equal(I.EnemyKey("Twins-Other"), "Twins-Other", "full identity still works")
  sim:event("CHAT_MSG_BG_SYSTEM_HORDE", "Twins has assaulted the Stables!")
  assert(not I.intel["Twins-Other"], "the announcement cannot pick a namesake")
  table.remove(sim.scores, 2)
  sim.ns.Core.RefreshRoster()
  equal(I.EnemyKey("Twins"), "Twins-Other", "departure makes the short name unique again")
  assert(not I.mine["Twins-Realm"] and not I.intel["Twins-Realm"], "drop both queued and visible stale reports")
  sim:assertHealthy()
end)

t.test("Cata class names become class tokens", function()
  local sim = new("cata", {})
  sim:enemy("Plain")
  sim:join(1460, 489, "Warsong Gulch")
  sim.scores[#sim.scores + 1] = { name = "Death-Realm", classToken = "Death Knight", faction = 0 }
  sim:event("UPDATE_BATTLEFIELD_SCORE"); sim:advance(1)
  local Core = sim.ns.Core
  equal(Core.enemies["Death-Realm"].class, "DEATHKNIGHT", "class name with a space")
  equal(Core.ClassToken("death_knight"), "DEATHKNIGHT", "underscores dropped")
  sim.env.LOCALIZED_CLASS_NAMES_MALE.MAGE = "Magier"
  equal(Core.ClassToken("Magier"), "MAGE", "localized class name")
  equal(Core.ClassToken({ secret = true }), nil, "secret class unreadable")
end)

t.test("unreadable scoreboard rows are counted and never listed", function()
  local sim = new("retail", {})
  sim:enemy("Plain")
  sim:join(1460, 489, "Warsong Gulch")
  local secret = { secret = true }
  for _, row in ipairs({ { name = secret, classToken = "MAGE", faction = 0 },
    { name = "Hidden-Realm", classToken = secret, faction = 0 },
    { name = "Nowhere-Realm", classToken = "MAGE", faction = secret } }) do
    sim.scores[#sim.scores + 1] = row
  end
  sim:event("UPDATE_BATTLEFIELD_SCORE"); sim:advance(1)
  local Core, debug = sim.ns.Core, sim.env.HighgroundDB.rosterDebug
  equal(debug.scores, 5, "scoreboard size")
  equal(debug.badName, 1, "unreadable name counted")
  equal(debug.badClass, 1, "unreadable class counted")
  equal(debug.badFaction, 1, "unreadable faction counted")
  equal(debug.rows, 2, "readable rows")
  assert(Core.enemies["Plain-Realm"], "readable enemy listed")
  equal(Core.enemies["Hidden-Realm"], nil, "unreadable class never listed")
  equal(Core.enemies["Nowhere-Realm"], nil, "unreadable faction never listed")
end)

t.test("a partially loaded scoreboard retains enemy state until a complete refresh", function()
  local sim = new("retail", {})
  sim:enemy("Kept")
  sim:enemy("Other")
  sim:join()
  local Core = sim.ns.Core
  local known = assert(sim:entry("Kept"))
  known.lastDeath = sim.now - 1
  local I = sim.ns.Intel
  I.Record(known.key, 0.3, 0.4, 3, I.myName, sim.now, nil, "coords")
  I.mine[known.key] = true
  local original = sim.scores[2]
  sim.scores[2] = { name = { secret = true }, classToken = "MAGE", faction = 0 }
  sim:enemy("Arriving")
  Core.RefreshRoster()
  assert(sim:entry("Arriving"), "readable new rows can already be listed")
  equal(sim:entry("Kept"), known, "one unreadable name cannot evict its earlier row")
  assert(I.mine[known.key] and I.intel[known.key], "partial reads keep both queued and visible map reports")
  sim.scores[2] = original
  Core.RefreshRoster()
  equal(sim:entry("Kept").lastDeath, sim.now - 1, "the same enemy retains its death clock")
  table.remove(sim.scores, 2)
  Core.RefreshRoster()
  equal(sim:entry("Kept"), nil, "a complete read retires the departed enemy")
  assert(not I.mine[known.key] and not I.intel[known.key], "the complete read also retires both map reports")
  sim:assertHealthy()
end)

t.test("missing rows expire after ten seconds of partial two-team reads", function()
  local sim = new("retail", {})
  sim:enemy("Kept")
  sim:enemy("Here")
  sim:join()
  local C = sim.ns.Core
  local known = assert(sim:entry("Kept"))
  sim.scores[2] = {}
  C.RefreshRoster()
  assert(C.rosterStatus == sim.ns.Locale:Get("battlegrounds.roster.partial"), "partial read explained")
  sim:advance(9)
  C.RefreshRoster()
  equal(sim:entry("Kept"), known, "hold only a brief gap in a two-team roster")
  sim:advance(1.1)
  C.RefreshRoster()
  assert(not sim:entry("Kept") and sim:entry("Here"), "a permanently unreadable row cannot keep a stale player forever")
  sim:assertHealthy()
end)

t.test("the player's row corrects an early team guess even on a filtered tab", function()
  local sim = withoutOwnRow()
  sim.faction = 0
  join(sim)
  local C = sim.ns.Core
  equal(C.allyFaction, 0, "early team source")
  assert(sim:entry("Ally"), "early guess while the player's row is missing")
  local all = sim.scores
  sim.scores = { { name = "Me-Realm", classToken = "MAGE", faction = 1 } }
  C.RefreshRoster()
  equal(C.allyFaction, 1, "the player's row takes priority")
  equal(C.db.rosterDebug.allyFaction, 1, "diagnostics use this refresh's team")
  assert(not next(C.enemies) and not C.callEntry, "cannot keep former teammates as targets")
  sim.scores = all
  C.RefreshRoster()
  assert(sim:entry("Foe") and not sim:entry("Ally"), "correction persists across reads")
  sim:assertHealthy()
end)

t.test("tied votes and duplicate scoreboard names never choose a team by iteration order", function()
  local sim = withoutOwnRow()
  sim.members = 4
  for i, name in ipairs({ "Foe", "Ally", "Rival", "Buddy" }) do sim.units["raid" .. i] = { name = name } end
  sim.env.GetBattlefieldArenaFaction = nil
  join(sim)
  local C = sim.ns.Core
  equal(C.allyFaction, nil, "two votes each")
  sim.members = 1
  sim.scores[5] = sim.scores[3]
  C.RefreshRoster()
  equal(C.allyFaction, nil, "one group member cannot vote twice")
  equal(C.db.rosterDebug.duplicates, 1, "duplicate counted once")
  sim.scores[5] = { name = "Foe-Realm", faction = 1, classToken = "MAGE" }
  sim.env.GetBattlefieldArenaFaction = function() return 1 end
  C.RefreshRoster()
  assert(sim:entry("Rival") and not sim:entry("Foe"), "conflicting teams for a single name")
  sim:assertHealthy()
end)

t.test("score callers share safe count and row reads even on a stripped client", function()
  local sim = new("retail", {})
  sim:enemy("Kept")
  sim:join()
  local C, env, api = sim.ns.Core, sim.env, sim.ns.Api
  local entry, count = sim:entry("Kept"), env.GetNumBattlefieldScores
  local old = env.GetBattlefieldScore
  env.GetBattlefieldScore = nil
  assert(not table.concat(C.MissingAPI(), ","):find("ScoreInfo", 1, true), "modern score API is enough")
  env.GetBattlefieldScore = old
  C.db.rosterDebug = { invalid = true }
  local saved = C.db.rosterDebug
  local function checkReads()
    C.RefreshRoster()
    C.HarvestHistory()
    sim.ns.MatchHistory.Scores()
    sim:command("probe")
    assert(C.db.lastProbe and C.db.lastProbe.lines, "probe completes")
    equal(sim:entry("Kept"), entry, "missing information does not erase the board")
  end
  for _, n in ipairs({ false, "bad", 0/0, -1, 1.1, math.huge, 1e9, { secret = true } }) do
    env.GetNumBattlefieldScores = function() return n end
    equal(api.ScoreCount(), 0, "discard an invalid score count")
    checkReads()
  end
  assert(saved.invalid, "diagnostics never wipe an unknown saved table")
  env.GetNumBattlefieldScores = nil
  checkReads()
  env.GetNumBattlefieldScores = count
  env.C_PvP.GetScoreInfo = function() error("modern API still loading") end
  sim:enemy("Arriving")
  checkReads()
  assert(sim:entry("Arriving"), "fallback to an available legacy function")
  env.GetBattlefieldScore = function() error("legacy API still loading") end
  checkReads()
  env.C_PvP, env.GetBattlefieldScore = nil, nil
  assert(table.concat(C.MissingAPI(), ","):find("C_PvP.GetScoreInfo", 1, true), "report a missing pair")
  checkReads()
  sim:event("UPDATE_BATTLEFIELD_SCORE")
  sim:assertHealthy()
end)

t.test("a bad row does not block a healthy neighbor or contaminate remembered specs", function()
  local sim = new("cata", {})
  sim:enemy("Early")
  sim:enemy("Kept")
  sim:join()
  local C, get = sim.ns.Core, sim.env.GetBattlefieldScore
  local known = assert(sim:entry("Early"))
  sim.env.GetBattlefieldScore = function(i)
    if i == 2 then error("row unavailable") end
    return get(i)
  end
  sim:enemy("Next")
  sim.scores[4].talentSpec = "Frost"
  C.RefreshRoster()
  C.HarvestHistory()
  equal(C.db.rosterDebug.noInfo, 1, "one failed row")
  equal(sim:entry("Early"), known, "state kept")
  assert(sim:entry("Next") and sim:entry("Kept"))
  equal(sim.ns.Scope.Saved("history", "social")["Next-Realm"].spec, "Frost", "next spec remembered")
  sim.env.BattleGroundEnemiesDB = { global = { PlayerHistory = { ["Missing-Realm"] = true } } }
  equal(C.HistoricSpec("Missing-Realm", "PRIEST"), nil, "ignore a broken external entry")
  sim:assertHealthy()
end)

t.test("a class correction drops the earlier spec and a departure disarms stale recommendations", function()
  local sim = new("retail", {})
  sim:enemy("Chosen")
  sim:join()
  local C, env = sim.ns.Core, sim.env
  local first = assert(sim:entry("Chosen"))
  first.specID, first.lastDeath = 64, sim.now - 2
  local I = sim.ns.Intel
  I.Record(first.key, 0.3, 0.4, 3, I.myName, sim.now, nil, "coords")
  I.mine[first.key] = true
  sim.scores[2].classToken, sim.scores[2].talentSpec = "ROGUE", nil
  C.RefreshRoster()
  local fresh = assert(sim:entry("Chosen"))
  assert(fresh ~= first and fresh.class == "ROGUE" and not fresh.specID and not fresh.lastDeath)
  assert(C.killNow ~= first and C.callEntry ~= first, "replacement cannot inherit the sticky target")
  assert(not I.mine[first.key] and not I.intel[first.key], "the previous occupant loses map reports before replacement")
  sim:advance(0.5)
  C.killNow, C.callEntry = fresh, fresh
  C.ArmCalls()
  assert(env.HighgroundCallButton:GetAttribute("macrotext"):find("Chosen", 1, true), "prepared call")
  sim.scores[2] = { name = "Here-Realm", classToken = "MAGE", faction = 0 }
  C.RefreshRoster()
  assert(not C.killNow and not C.callEntry and not C.boundKey, "no stale actions before the next render")
  equal(env.HighgroundCallButton:GetAttribute("macrotext"), "", "cached call cleared on departure")
  sim:assertHealthy()
end)

t.test("broken visibility counters cannot interrupt the roster or its diagnostics", function()
  local stats = { maxVisible = "broken", health = { pct = 17, abs = true }, range = false, auras = { plain = {} } }
  stats.loop = stats
  local sim = new("retail", { liveStats = stats, auraErr = {} })
  sim:enemy("Nearby")
  sim:join()
  local C = sim.ns.Core
  assert(C.db.liveStats.maxVisible >= 1, "visibility recorded again")
  assert(C.db.liveStats.health.pct >= 17, "sound data retained")
  assert(not C.db.liveStats.loop and C.db.liveStats.health.abs ~= true, "broken counts dropped")
  sim:command("err")
  sim:command("why")
  sim:assertHealthy()
end)

t.finish("Battleground roster: " .. t.tests .. " tests")
