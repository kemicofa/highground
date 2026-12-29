local test, new, equal = ...

-- Resurrection clocks from teammates' revivals, the match's end, and waves
-- shared between teammates' addons (timers/Observations.lua, Graveyards.lua
-- and Sharing.lua).

-- WoW Forever: the retail manifest on interface 16001.
local function forever(s)
  s.env.GetBuildInfo = function() return "1.60.1", "70532", "Oct 22 2026", 16001 end
  s.env.loadstring_untainted = nil
  s.secureSnippets = false
end

local function horde()
  return new("cata", nil, function(sim)
    sim.faction, sim.scores[1].faction, sim.area = 0, 0, "Warsong Lumber Mill"
  end)
end

local function graveyard(sim, team)
  for _, g in ipairs(sim.ns.Timers.gys) do
    if g.team == team then return g end
  end
  error("missing " .. team .. " graveyard")
end

-- A WoW Forever ghost: whole-second countdowns ending at `ends`, alive
-- `lag` seconds later.
local function reviveAt(sim, ends, lag)
  sim.env.GetAreaSpiritHealerTime = function()
    return sim.units.player.ghost and math.max(0, math.floor(ends - sim.now)) or nil
  end
  sim.units.player.ghost = true
  sim:advance(ends + lag - sim.now)
  sim.units.player.ghost = false
  sim:advance(1)
end

-- A teammate seen alive again at `at` (they were a ghost until then).
local function teammateBack(sim, at)
  sim.units.raid1.ghost = true
  sim:advance(at - sim.now)
  sim.units.raid1.ghost = false
  sim:advance(0.5)
end

local function foreverTeam()
  local sim = new("retail", nil, function(s) forever(s); s.rated, s.blitz = false, false end)
  sim.raid, sim.members = true, 2
  sim.units.raid1 = { name = "Ally Person", classID = 1 }
  sim:join(1460, 489, "Warsong Gulch")
  return sim, sim.ns.Timers
end

test("WoW Forever teammates seen back off the wave keep the timed clock; the same offset twice moves it", function()
  local sim, T = foreverTeam()
  local mine, cycle = T.SingleGY(T.MyTeam()), T.WaveCycle()
  reviveAt(sim, sim.now + 10, 0.9)
  local wave = mine.wave
  teammateBack(sim, wave + cycle + 3)
  equal(mine.wave, wave, "a revival seen 3 s late is set aside")
  teammateBack(sim, wave + 2 * cycle + 0.2)
  assert(math.abs(mine.wave - (wave + 2 * cycle + 0.2)) <= 0.25, "one on the wave refreshes the clock")
  wave = mine.wave
  teammateBack(sim, wave + cycle + 4)
  equal(mine.wave, wave, "late again: set aside")
  teammateBack(sim, wave + 2 * cycle + 4)
  assert(math.abs(mine.wave - (wave + 2 * cycle + 4)) <= 0.25, "the same delay a cycle later: the clock moved")
  wave = mine.wave
  teammateBack(sim, wave + cycle - 3)
  equal(mine.wave, wave, "early, as at a corpse: set aside")
  teammateBack(sim, wave + 2 * cycle - 3)
  assert(math.abs(mine.wave - (wave + 2 * cycle - 3)) <= 0.25, "early by as much a cycle later: the clock moved")
  sim:assertHealthy()
end)

test("WoW Forever: back at your corpse before the countdown ends times no wave", function()
  local sim, T = foreverTeam()
  local mine = T.SingleGY(T.MyTeam())
  reviveAt(sim, sim.now + 10, 0.9)
  local wave, lags = mine.wave, #(T.LearnedDB().reviveLag or {})
  local ends = wave + T.WaveCycle()
  sim.env.GetAreaSpiritHealerTime = function()
    return sim.units.player.ghost and math.max(0, math.floor(ends - sim.now)) or nil
  end
  sim:advance(ends - 7 - sim.now)
  sim.units.player.ghost = true
  sim:advance(2.5)
  sim.units.player.ghost = false
  sim:advance(1)
  assert(math.abs(T.NextWave(mine, sim.now) - (ends + T.ReviveLag())) <= 0.3, "the countdown's wave stands")
  equal(#(T.LearnedDB().reviveLag or {}), lags, "no revive lag learned from it")
  sim:assertHealthy()
end)

test("WoW Forever: a corpse run that outlasts the countdown times no wave", function()
  local sim, T = foreverTeam()
  local mine = T.SingleGY(T.MyTeam())
  reviveAt(sim, sim.now + 10, 0.9)
  local wave, lags, cycle = mine.wave, #(T.LearnedDB().reviveLag or {}), T.WaveCycle()
  local ends = wave + cycle
  -- Released 9 s before the wave, out of the spirit healer's range 2 s later.
  sim.env.GetAreaSpiritHealerTime = function()
    return sim.units.player.ghost and sim.now < ends - 7 and math.max(0, math.floor(ends - sim.now)) or 0
  end
  sim:advance(ends - 9 - sim.now)
  sim.units.player.ghost = true
  sim:advance(19)
  sim.units.player.ghost = false
  sim:advance(1)
  assert(math.abs(T.NextWave(mine, sim.now) - (ends + T.ReviveLag() + cycle)) <= 0.3, "the countdown's clock stands")
  equal(#(T.LearnedDB().reviveLag or {}), lags, "no revive lag learned from it")
  sim:assertHealthy()
end)

test("with enemy map positions off, your and your teammates' revivals still time the wave", function()
  local sim = new("retail", { intel = false }, function(s) forever(s); s.rated, s.blitz = false, false end)
  sim.raid, sim.members = true, 2
  sim.units.raid1 = { name = "Ally Person", classID = 1 }
  sim:join(1460, 489, "Warsong Gulch")
  local T = sim.ns.Timers
  assert(not sim.ns.Intel.Enabled(), "the map is off")
  local mine, cycle = T.SingleGY(T.MyTeam()), T.WaveCycle()
  reviveAt(sim, sim.now + 10, 1.4)
  equal(#(T.LearnedDB().reviveLag or {}), 1, "your revival is seen: its lag is learned")
  local wave = mine.wave
  teammateBack(sim, wave + 2 * cycle + 0.2)
  assert(math.abs(mine.wave - (wave + 2 * cycle + 0.2)) <= 0.25, "a teammate's revival times the wave")
  sim:assertHealthy()
end)

test("the match's end brings everyone back without timing a wave", function()
  local sim, T = foreverTeam()
  local mine = T.SingleGY(T.MyTeam())
  reviveAt(sim, sim.now + 10, 0.9)
  local wave = mine.wave
  sim.units.raid1.ghost = true
  sim:advance(5)
  sim.matchComplete = true
  sim.units.raid1.ghost = false
  sim:advance(1)
  equal(mine.wave, wave, "no wave from the final revival")
  sim:assertHealthy()
end)

-- Two Cata teammates in Warsong Gulch, both running Highground. Their game
-- clocks are in step, so a shared wave can be compared directly.
test("your revival reaches a teammate's addon to a tenth of a second", function()
  local me, friend = horde(), horde()
  for _, sim in ipairs({ me, friend }) do
    sim.rated = false
    sim:join(1460, 489, "Warsong Gulch")
  end
  local function step(dt)
    me:advance(dt); friend:advance(dt)
    equal(me.now, friend.now, "clocks in step")
  end
  local mine = graveyard(me, "H")
  me.units.player.ghost, me.healerTime = true, 12
  step(0.5)
  step(10.6)
  me.healerTime = 1; step(0.5) -- the countdown runs out
  me.healerTime = nil; step(0.75)
  assert(#me.sent > 0, "the countdown was shared while you waited")
  local before = #me.sent
  me.units.player.ghost = false
  step(0.5)
  assert(mine.wave, "your revival times the wave")
  local packet
  for _ = 1, 12 do
    for i = before + 1, #me.sent do
      local p = me.sent[i]
      if p.prefix == "HighgroundT" and p.message:find("^3:1460:W,H,") then packet = p end
    end
    if packet then break end
    me:advance(0.25)
  end
  assert(packet, "the wave goes out in the version 3 format")
  local tenths = tonumber(packet.message:match("^3:1460:W,H,%d+,%d+,(%d+),"))
  local next = me.ns.Timers.NextWave(mine, packet.at)
  assert(math.abs(tenths / 10 - (next - packet.at)) <= 0.05, "tenths until the next wave: " .. tenths)
  -- Delivered as it is sent.
  friend:advance(packet.at - friend.now)
  friend:event("CHAT_MSG_ADDON", "HighgroundT", packet.message, packet.channel, "Buddy-Realm")
  local theirs = graveyard(friend, "H")
  equal(theirs.conf, "shared", "the teammate's clock comes from you")
  assert(math.abs(friend.ns.Timers.NextWave(theirs, friend.now) - next) <= 0.05,
    "the teammate's next wave matches yours within 0.05 s")
end)

test("shared waves read tenths from version 3 and whole seconds from version 2", function()
  local sim = horde()
  sim:join(1460, 489, "Warsong Gulch")
  local h = graveyard(sim, "H")
  sim:event("CHAT_MSG_ADDON", "HighgroundT", "3:1460:W,H,0,0,94,Warsong Lumber Mill", "INSTANCE_CHAT", "Friend-Realm")
  assert(math.abs(h.wave - (sim.now + 9.4)) < 1e-6, "version 3: 9.4 s")
  sim:event("CHAT_MSG_ADDON", "HighgroundT", "2:1460:W,H,0,0,9,Warsong Lumber Mill", "INSTANCE_CHAT", "Friend-Realm")
  equal(h.wave, sim.now + 9, "version 2: 9 s")
  sim:event("CHAT_MSG_ADDON", "HighgroundT", "4:1460:W,H,0,0,50,Warsong Lumber Mill", "INSTANCE_CHAT", "Friend-Realm")
  equal(h.wave, sim.now + 9, "an unknown version is ignored")
end)

-- Darkspear Islands, 2026-11-24: dead at Shipwreck Cove, the release
-- position vanished while the player walked to their corpse and came back
-- there. The countdown moved to the Horde start and the revival timed it
-- 5 s early.
test("WoW Forever Darkspear: a vanished release position keeps this death's graveyard", function()
  local sim = new("retail", nil, function(s) forever(s); s.rated, s.blitz = false, false end)
  sim:enemy("Enemy With Surname")
  sim:join(2524, 2997, "Darkspear Islands")
  local T = sim.ns.Timers
  local me = T.MyTeam()
  sim.pois[1] = { name = "Shipwreck Cove", position = { x = 0.41, y = 0.43 }, textureIndex = me == "H" and 148 or 146 }
  sim:event("AREA_POIS_UPDATED")
  local cove = T.NodeGY(T.nodes["Shipwreck Cove"], me)
  local start = T.StartGY(me)
  sim.releasePosition = { x = 0.452, y = 0.363 }
  local ends = sim.now + 7
  sim.env.GetAreaSpiritHealerTime = function()
    return sim.units.player.ghost and math.max(0, math.floor(ends - sim.now)) or nil
  end
  sim.units.player.ghost = true
  sim:advance(1)
  equal(T.releaseGY, cove, "released at Shipwreck Cove")
  sim.releasePosition = nil
  sim:advance(1.5)
  equal(T.releaseGY, cove, "still Shipwreck Cove without a release position")
  sim.units.player.ghost = false
  sim:advance(1)
  equal(start.wave, nil, "the start keeps no clock")
  assert(math.abs(cove.wave - (ends + T.ReviveLag())) <= 0.3, "Shipwreck Cove keeps the countdown's wave")
  sim:assertHealthy()
end)

test("an unplaced teammate revival is never placed on a landmark named graveyard, nor saved", function()
  local saved = { gyLearned = { [91] = {
    { team = "A", x = 0.4, y = 0.2, label = "graveyard" }, -- saved by an earlier version
    { team = "A", x = 0.45, y = 0.6, label = "Cementerio" },
    { team = "A", x = 0.4, y = 0.2, label = "graveyard", exact = true },
    { team = "A", x = 0.6, y = 0.3, label = "Stonehearth Graveyard" },
  } } }
  local sim = new("cata", saved)
  sim.ns.Timers.LearnedDB().gyLearned = sim.env.HighgroundDB.gyLearned
  sim.raid, sim.members = true, 2
  sim.units.raid1 = { name = "Ally Person", classID = 1 }
  sim.pois[1] = { name = "Stormpike Graveyard", position = { x = 0.4, y = 0.2 }, textureIndex = 15 }
  sim:join(91, 30, "Alterac Valley")
  local learned = sim.ns.Timers.LearnedDB().gyLearned[91]
  equal(#learned, 2, "the saved fallbacks are dropped, in every language")
  equal(learned[1].exact, true, "a release position under that label stays")
  equal(learned[2].label, "Stonehearth Graveyard", "a named graveyard stays")
  local T = sim.ns.Timers
  local before = #T.gys
  sim.units.raid1.ghost = true; sim:advance(1)
  sim.units.raid1.ghost = false; sim:advance(2)
  local fallback
  for _, g in ipairs(T.gys) do if g.unplaced then fallback = g end end
  assert(fallback and fallback.wave, "the revival times the team's unplaced graveyard")
  equal(#T.gys, before + 1, "one new graveyard")
  equal(fallback.x, nil, "it is not placed on Stormpike Graveyard")
  equal(#learned, 2, "nor saved for later matches")
  sim:assertHealthy()
end)

-- Alterac Valley on WoW Forever, 2026-11-29 (positions and icons from the
-- recording): Stormpike Graveyard and the Aid Station, 0.07 apart, were one
-- graveyard, and Iceblood Tower's fall erased the clock of Iceblood
-- Graveyard 0.03 away.
test("WoW Forever Alterac Valley: neighbouring bases keep their own graveyards and clocks", function()
  local sim = new("retail", nil, function(s) forever(s); s.rated, s.blitz = false, false end)
  sim:enemy("Enemy With Surname")
  sim:join(91, 30, "Alterac Valley")
  local T = sim.ns.Timers
  local me = T.MyTeam()
  local them = T.Other(me)
  local function poi(name, x, y, icon, team)
    return { name = name, position = { x = x, y = y }, textureIndex = icon,
      description = team and (team == "A" and "Alliance Controlled" or "Horde Controlled") }
  end
  local gyIcon, towerIcon = { A = 15, H = 13 }, { A = 11, H = 10 }
  sim.pois[1] = poi("Stormpike Graveyard", 0.492, 0.148, gyIcon[them], them)
  sim.pois[2] = poi("Stormpike Aid Station", 0.425, 0.158, gyIcon[them], them)
  sim.pois[3] = poi("Iceblood Graveyard", 0.516, 0.572, gyIcon[me], me)
  sim.pois[4] = poi("Iceblood Tower", 0.485, 0.583, towerIcon[me], me)
  sim:event("AREA_POIS_UPDATED")
  local function named(label)
    for _, g in ipairs(T.gys) do if g.label == label then return g end end
  end
  local stormpike, aid, iceblood = named("Stormpike Graveyard"), named("Stormpike Aid Station"), named("Iceblood Graveyard")
  assert(stormpike and aid and stormpike ~= aid, "Stormpike Graveyard and the Aid Station are two graveyards")
  sim.releasePosition = { x = 0.516, y = 0.572 }
  reviveAt(sim, sim.now + 10, 0.5)
  sim.releasePosition = nil
  equal(iceblood.conf, "exact", "your resurrection times Iceblood Graveyard")
  local wave = T.NextWave(iceblood, sim.now)
  sim.pois[4].textureIndex, sim.pois[4].description = me == "H" and 9 or 12, nil -- assaulted
  sim:event("AREA_POIS_UPDATED")
  sim:advance(300)
  sim.pois[4].textureIndex = 55 -- destroyed
  sim:event("AREA_POIS_UPDATED")
  local now = sim.now
  local cycle = T.WaveCycle()
  local expected = wave + math.ceil((now - wave) / cycle) * cycle
  assert(math.abs((T.NextWave(iceblood, now) or 0) - expected) < 0.01, "the tower's fall keeps the graveyard's clock")
  sim.pois[1].textureIndex, sim.pois[1].description = me == "H" and 14 or 4, nil -- you assault Stormpike Graveyard
  sim:event("AREA_POIS_UPDATED")
  equal(T.Available(stormpike), false, "the assaulted graveyard is closed")
  assert(T.Available(aid) and T.NextWave(aid, sim.now), "the Aid Station still resurrects on the start clock")
  sim:assertHealthy()
end)

test("revivals follow a player through slot swaps, not a reused short name", function()
  local sim = new("cata")
  sim.raid, sim.members = true, 3
  local first = { name = "Twin", realm = "East", classID = 5, ghost = true }
  local second = { name = "Twin", realm = "West", classID = 6 }
  sim.units.raid1, sim.units.raid2 = first, second
  sim:join(1460, 489, "Warsong Gulch")
  local T = sim.ns.Timers
  local home = graveyard(sim, T.MyTeam())
  sim.units.raid1, sim.units.raid2 = second, first
  sim:advance(1)
  equal(home.wave, nil, "the namesake in the old slot never died")
  first.ghost = false
  sim.units.raid1, sim.units.raid2 = first, second
  sim:event("GROUP_ROSTER_UPDATE")
  sim:advance(0.75)
  assert(home.wave, "revival follows the player to the new slot")
  equal(T.stats.waves, 1, "one revival is timed once")
  first.ghost = true
  sim:advance(0.5)
  sim.units.raid1 = nil
  sim:advance(3)
  first.ghost, sim.units.raid1 = false, first
  sim:advance(1)
  equal(T.stats.waves, 1, "departing and rejoining does not time a second wave")
  sim:assertHealthy()
end)

test("a second match can time an immediate revival even on the same slot", function()
  local sim = new("cata")
  sim.raid, sim.members = true, 2
  local T = sim.ns.Timers
  for i = 1, 2 do
    sim.units.raid1 = { name = "Ally" .. i, classID = 1, ghost = true }
    sim:join(1460, 489, "Warsong Gulch")
    sim.units.raid1.ghost = false
    sim:advance(0.5)
    assert(graveyard(sim, T.MyTeam()).wave, "new match has its own observations")
  end
  sim:assertHealthy()
end)

test("unreadable healer clocks do not change the period or break a later countdown", function()
  local sim = new("retail")
  sim:join(1460, 489, "Warsong Gulch")
  sim.units.player.ghost = true
  local T = sim.ns.Timers
  local period = T.WavePeriod()
  for _, invalid in ipairs({ "?", true, {secret = true}, 0/0, math.huge, 999999 }) do
    sim.healerTime = invalid
    sim:advance(0.5)
    equal(T.WavePeriod(), period, "invalid period ignored")
  end
  sim.healerTime = 12
  sim:advance(0.5)
  assert(T.healerG and T.healerG.wave, "subsequent valid countdown used")
  sim:assertHealthy()
end)
