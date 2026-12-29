-- Live PvP listeners and tickers (libs/pvp/Events.lua) through the real
-- manifests: nothing outside matches, everything inside, guarded dispatch
-- without per-event allocations. Run from addons/Highground.
jit.off()
local t = dofile("../../tools/harness.lua")("pvp events")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local CLIENTS = { { "cata", 40402 }, { "retail", 120100 }, { "retail", 16001 } }
local TICKERS = { "timers", "flags", "intel tick", "map pins", "battleground mechanics", "match journal",
  "arena", "pvp stealth" }
local HOT = { "COMBAT_LOG_EVENT_UNFILTERED", "UNIT_AURA", "UNIT_SPELLCAST_SUCCEEDED", "NAME_PLATE_UNIT_ADDED" }

local function setup(client, build, saved)
  return new(client, saved or {}, function(_, env)
    env.GetBuildInfo = function() return "x", "1", "Nov 22 2026", build end
  end)
end

-- Outer guarded calls per stage while the simulator advances.
local function Count(sim, seconds)
  local U, counts = sim.ns.Util, {}
  local run = U.RunGuarded
  U.RunGuarded = function(stage, fn)
    counts[stage] = (counts[stage] or 0) + 1
    return run(stage, fn)
  end
  sim:advance(seconds)
  U.RunGuarded = run
  return counts
end

-- Whether the shared PvP frame registered an event.
local function Registered(sim, event)
  return sim.ns.PvPEvents.frame.events[event] == true
end

for _, client in ipairs(CLIENTS) do
  local name = client[2] .. " "

  t.test(name .. "the open world registers no PvP listeners or tickers", function()
    local sim = setup(client[1], client[2])
    sim:advance(2)
    for _, event in ipairs(HOT) do
      t.equal(Registered(sim, event), false, event .. " stays unregistered outside matches")
    end
    local counts = Count(sim, 10)
    for _, stage in ipairs(TICKERS) do t.equal(counts[stage], nil, stage .. " sleeps outside matches") end
    sim.combatEvent = { sim.now, "SPELL_AURA_APPLIED", false, "Player-1", "Sneak-Realm", 0x548, 0,
      "Player-1", "Sneak-Realm", 0x548, 0, 1784 }
    sim:event("COMBAT_LOG_EVENT_UNFILTERED")
    sim:event("UNIT_AURA", "nameplate1")
    t.equal(next(sim.ns.PvPStealth.seen), nil, "world traffic reaches no PvP observer")
    sim:assertHealthy()
  end)

  t.test(name .. "a tracked battleground starts its listeners and leaving stops them", function()
    local sim = setup(client[1], client[2])
    sim:enemy("Enemy")
    sim:join()
    t.equal(Registered(sim, "COMBAT_LOG_EVENT_UNFILTERED"), sim.ns.Caps.combatLog,
      "battleground combat log only where the client delivers it")
    t.equal(Registered(sim, "UNIT_AURA"), true, "stealth observes enemy auras in the match")
    local counts = Count(sim, 4)
    for _, stage in ipairs({ "timers", "flags", "intel tick", "map pins", "match journal", "pvp stealth" }) do
      assert((counts[stage] or 0) > 0, stage .. " runs in a tracked battleground")
    end
    sim:leave()
    for _, event in ipairs(HOT) do t.equal(Registered(sim, event), false, event .. " stops after leaving") end
    counts = Count(sim, 5)
    for _, stage in ipairs(TICKERS) do t.equal(counts[stage], nil, stage .. " stops after leaving") end
    t.equal(next(sim.ns.Test.intel), nil, "leaving clears map intel")
    assert(not sim.ns.Timers.resWin or not sim.ns.Timers.resWin:IsShown(), "leaving hides the timers window")
    sim:assertHealthy()
  end)

  t.test(name .. "switches and profiles change live listeners; duels start none", function()
    local sim = setup(client[1], client[2])
    local C, E = sim.ns.Core, sim.ns.PvPEvents
    sim:enemy("Enemy")
    sim:join()
    local function Live(stage)
      for _, l in ipairs(E.listeners) do if l.stage == stage then return l.live end end
      for _, ticker in ipairs(E.tickers) do if ticker.stage == stage then return ticker.live end end
    end
    t.equal(Live("timers"), true, "timers run with the switch on")
    C.SetFeature("timers", false)
    t.equal(Live("timers"), false, "the switch stops timers at once")
    C.SetFeature("timers", true)
    t.equal(Live("timers"), true, "and restarts them")
    C.db.intel = false -- a profile or import writes settings directly
    sim:advance(1.1)
    t.equal(Live("intel tick"), false, "the in-match check follows settings written another way")
    C.db.intel = nil
    sim:advance(1.1)
    t.equal(Live("intel tick"), true, "and back on")
    sim:leave()
    sim.units.target = { name = "Duelist", classID = 8, guid = "Player-Duelist" }
    sim:event("DUEL_REQUESTED", "Duelist-Realm")
    assert(not Live("arena") and not Live("pvp stealth"), "a duel opens no opponent panel or observers")
    t.equal(Registered(sim, "UNIT_AURA"), false, "no duel observers")
    sim:assertHealthy()
  end)
end

t.test("dispatch is guarded per listener and allocates nothing per event", function()
  local sim = setup("cata", 40402)
  local E, order, live = sim.ns.PvPEvents, {}, true
  E.Listen({ HIGHGROUND_TEST_EVENT = function() error("first listener fails") end }, "test first",
    function() return live end)
  E.Listen({ HIGHGROUND_TEST_EVENT = function(event, a, b, c, d)
    order[#order + 1] = table.concat({ event, a, b, c, d }, " ")
    if a == "outer" then E.frame.scripts.OnEvent(E.frame, "HIGHGROUND_TEST_EVENT", "inner", 2, 3, 4) end
  end }, "test second", function() return live end)
  E.Listen({ HIGHGROUND_TEST_EVENT = function(_, a) order[#order + 1] = "third " .. a end }, "test third",
    function() return live end)
  local broken = E.Listen({ HIGHGROUND_BROKEN_EVENT = function() end }, "test broken check",
    function() error("broken check") end)
  E.Refresh()
  t.equal(E.Registered("HIGHGROUND_BROKEN_EVENT"), false, "a failing check counts as not live")
  t.equal(sim.ns.Util.GuardStats["test broken check"].errors, 1, "and is recorded")
  t.equal(E.Registered("HIGHGROUND_TEST_EVENT"), true, "a live listener registers its event")
  E.frame.scripts.OnEvent(E.frame, "HIGHGROUND_TEST_EVENT", "outer", 1, 2, 3)
  t.equal(order[1], "HIGHGROUND_TEST_EVENT outer 1 2 3", "arguments reach the listener")
  t.equal(order[2], "HIGHGROUND_TEST_EVENT inner 2 3 4", "a nested dispatch runs in place")
  t.equal(order[3], "third inner", "nested listeners after the failure still run")
  t.equal(order[4], "third outer", "a nested dispatch never replaces the outer arguments")
  t.equal(sim.ns.Util.GuardStats["test first"].errors, 2, "each failure is recorded")
  sim.ns.Util.ClearErrors()
  broken.check = function() return false end
  local quiet = { HIGHGROUND_QUIET_EVENT = function() end }
  E.Listen(quiet, "test quiet", function() return true end)
  E.Refresh()
  collectgarbage("collect"); collectgarbage("stop")
  local before = collectgarbage("count")
  for i = 1, 2000 do E.frame.scripts.OnEvent(E.frame, "HIGHGROUND_QUIET_EVENT", "unit", i, nil, true) end
  local allocated = collectgarbage("count") - before
  collectgarbage("restart")
  assert(allocated < 1, "dispatch allocates nothing per event: " .. allocated .. " KiB")
  live = false
  E.Refresh()
  t.equal(E.Registered("HIGHGROUND_TEST_EVENT"), false, "no live listener: unregistered")
  sim:assertHealthy()
end)

t.test("a busy battleground combat log stays within its allocation budget", function()
  local sim = setup("cata", 40402)
  for i = 1, 10 do sim:enemy("Enemy" .. i) end
  sim:join()
  sim:advance(2)
  local events = {}
  for i = 1, 10 do
    events[i] = { sim.now, i % 2 == 0 and "SPELL_DAMAGE" or "SPELL_PERIODIC_HEAL", false, "Player-1", "Me-Realm",
      0x511, 0, "Player-2", "Enemy" .. i .. "-Realm", 0x548, 0, 133, "Spell", 1 }
  end
  local frame = sim.ns.PvPEvents.frame
  collectgarbage("collect"); collectgarbage("stop")
  local before = collectgarbage("count")
  for i = 1, 2000 do
    sim.combatEvent = events[(i % 10) + 1]
    frame.scripts.OnEvent(frame, "COMBAT_LOG_EVENT_UNFILTERED")
  end
  local allocated = collectgarbage("count") - before
  collectgarbage("restart")
  -- Before the shared dispatcher, four guarded handlers packed ~400 bytes each.
  assert(allocated < 4, "2,000 combat-log events: " .. allocated .. " KiB")
  sim:assertHealthy()
end)

t.test("the combat log is read once per row; listeners skip subevents they ignore", function()
  local sim = setup("cata", 40402)
  for i = 1, 5 do sim:enemy("Enemy" .. i) end
  sim:join()
  sim:advance(2)
  local E, U, env = sim.ns.PvPEvents, sim.ns.Util, sim.env
  local reads, info = 0, env.CombatLogGetCurrentEventInfo
  env.CombatLogGetCurrentEventInfo = function() reads = reads + 1; return info() end
  local seen
  E.Listen({ COMBAT_LOG_EVENT_UNFILTERED = function() seen = select(9, E.Log()) end }, "test log",
    function() return true end, nil, { SPELL_DAMAGE = true })
  E.Refresh()
  local stages, run = {}, U.RunGuarded
  U.RunGuarded = function(stage, fn) stages[stage] = (stages[stage] or 0) + 1; return run(stage, fn) end
  sim.combatEvent = { sim.now, "SPELL_DAMAGE", false, "Player-1", "Me-Realm", 0x511, 0, "Player-2", "Enemy1-Realm",
    0x548, 0, 133, "Spell", 4 }
  for _ = 1, 100 do E.frame.scripts.OnEvent(E.frame, "COMBAT_LOG_EVENT_UNFILTERED") end
  U.RunGuarded = run
  t.equal(seen, "Enemy1-Realm", "E.Log hands each listener the row")
  for _, stage in ipairs({ "combatlog", "timers combatlog", "pvp stealth" }) do
    t.equal(stages[stage], nil, stage .. " skips a damage row it never reads")
  end
  t.equal(reads, 100, "one read per row for every PvP listener")
  env.CombatLogGetCurrentEventInfo = info
  sim:assertHealthy()
end)

for _, client in ipairs(CLIENTS) do
  t.test(client[2] .. " unit scans read enemy auras when they change, not every tick", function()
    local sim = setup(client[1], client[2])
    local tokens = {}
    for i = 1, 10 do
      local _, token = sim:enemy("Enemy" .. i, { buffs = { { spellId = 1126, icon = 1 } },
        categories = { ["HELPFUL|BIG_DEFENSIVE"] = { { spellId = 642, icon = 2 } } } })
      tokens[i] = token
    end
    sim:join()
    sim:advance(2)
    local env, reads, allocated = sim.env, 0, 0
    local get = env.C_UnitAuras.GetAuraDataByIndex
    env.C_UnitAuras.GetAuraDataByIndex = function(unit, ...)
      if unit ~= "player" then reads = reads + 1 end
      return get(unit, ...)
    end
    local C = sim.ns.Core
    local scan = C.ScanUnits
    C.ScanUnits = function()
      local before = collectgarbage("count")
      scan()
      allocated = allocated + collectgarbage("count") - before
    end
    collectgarbage("collect"); collectgarbage("stop")
    sim:advance(10)
    collectgarbage("restart")
    if not sim.ns.Caps.enemyAuras then
      t.equal(reads, 0, "WoW Forever never asks for enemy auras")
    else
      -- Every tick used to read each enemy: 40 scans of 10 enemies in 10 s.
      local perRead = client[1] == "cata" and 3 or 4
      assert(reads <= 10 * 6 * perRead, "a reading every two seconds without aura events: " .. reads)
      assert(allocated < 24, "ten seconds of scans: " .. allocated .. " KiB")
      reads = 0
      sim.units[tokens[3]].categories = {}
      sim.units[tokens[3]].buffs = {}
      sim:event("UNIT_AURA", tokens[3])
      sim:advance(0.3)
      assert(reads > 0 and reads <= 2 * perRead, "an aura event reads that enemy at the next tick: " .. reads)
      t.equal(sim:entry("Enemy3").def, false, "and shows the change")
    end
    C.ScanUnits = scan
    sim:assertHealthy()
  end)
end

for _, client in ipairs(CLIENTS) do
  t.test(client[2] .. " a hovered or soft-targeted enemy follows its nameplate's aura events", function()
    for _, token in ipairs({ "mouseover", "softenemy" }) do
      local sim = setup(client[1], client[2])
      local fields, plate = sim:enemy("Hovered", { buffs = {}, categories = {} })
      sim:join()
      sim.units[token] = fields
      sim:advance(0.5)
      local entry = sim:entry("Hovered")
      t.equal(entry.unit, token, "seen through " .. token .. " first")
      local env, reads = sim.env, 0
      local get = env.C_UnitAuras.GetAuraDataByIndex
      env.C_UnitAuras.GetAuraDataByIndex = function(unit, ...)
        if unit == token then reads = reads + 1 end
        return get(unit, ...)
      end
      sim:advance(1.25)
      t.equal(reads, 0, token .. ": not read again while unchanged")
      if sim.ns.Caps.enemyAuras then
        fields.buffs = { { spellId = 45438, icon = 1 } }
        fields.categories = { ["HELPFUL|BIG_DEFENSIVE"] = { { spellId = 45438, icon = 1 } } }
        sim:event("UNIT_AURA", plate)
        sim:advance(0.25)
        assert(reads > 0, token .. ": its nameplate's UNIT_AURA reads it at the next tick")
        assert(entry.immune or entry.def, token .. ": and shows the change")
      end
      sim:assertHealthy()
    end
  end)
end

t.test("bounty kill tracking passes over non-lethal hits without allocating", function()
  local sim = setup("cata", 40402)
  sim:join()
  sim:advance(2)
  local Bounty = sim.ns.Bounty
  assert(Bounty.Enabled(), "bounty tracking is on, so every hit reaches the kill check")
  local events = {}
  for i = 1, 10 do
    local base = { sim.now, nil, false, "Player-1", "Me-Realm", 0x511, 0, "Player-2-" .. i, "Enemy" .. i .. "-Realm", 0x548, 0 }
    if i % 2 == 0 then
      base[2] = "SPELL_DAMAGE"
      for _, v in ipairs({ 133, "Fireball", 4, 1000, -1 }) do base[#base + 1] = v end
    else
      base[2] = "SWING_DAMAGE"
      for _, v in ipairs({ 1000, -1 }) do base[#base + 1] = v end
    end
    events[i] = base
  end
  collectgarbage("collect"); collectgarbage("stop")
  local before = collectgarbage("count")
  for i = 1, 2000 do
    sim.combatEvent = events[(i % 10) + 1]
    Bounty.OnCombatLog()
  end
  local allocated = collectgarbage("count") - before
  collectgarbage("restart")
  -- A cause table per hit, before the overkill check, cost ~150 KiB here.
  assert(allocated < 4, "2,000 non-lethal hits: " .. allocated .. " KiB")
  sim:assertHealthy()
end)

for _, client in ipairs(CLIENTS) do
  local name = tostring(client[2]) .. " "
  t.test(name .. "live checks do not restart a pending context poll", function()
    local sim = setup(client[1], client[2])
    local E = sim.ns.PvPEvents
    sim:join()
    sim:advance(0.1)
    local count, scheduled = 0, sim.env.C_Timer.NewTicker
    sim.env.C_Timer.NewTicker = function(...)
      count = count + 1
      return scheduled(...)
    end
    for _ = 1, 100 do E.Refresh() end
    t.equal(count, 0, "no replacement tickers on a repeated refresh")
    local stages = Count(sim, 1)
    t.equal(stages["pvp events"], 1, "one context poll")
    sim:leave()
    sim:assertHealthy()
  end)

  t.test(name .. "unavailable native timers fall back for both consecutive matches", function()
    local sim = setup(client[1], client[2])
    local C = sim.ns.Core
    local callbacks = {}
    sim.env.C_Timer.NewTicker = function(_, callback)
      callbacks[#callbacks + 1] = callback
      error("ticker refused")
    end
    for attempt = 1, 2 do
      sim:enemy("Enemy")
      sim:join()
      local requests = sim.scoreRequests
      local stages = Count(sim, 5.1)
      assert(stages.scan and stages.scan >= 19, "guarded scans continue on the frame timer")
      t.equal(sim.scoreRequests, requests + 1, "one periodic scoreboard request")
      local last = C.tickAt
      for _, callback in ipairs(callbacks) do callback() end
      t.equal(C.tickAt, last, "a rejected schedule cannot also tick")
      sim:leave()
      requests = sim.scoreRequests
      stages = Count(sim, 5.1)
      t.equal(stages.scan, nil, "leaving stops the scans")
      t.equal(sim.scoreRequests, requests, "leaving stops the requests")
      assert(not C.active, "the owner is inactive")
    end
    sim:assertHealthy()
  end)
end

t.finish("PvP events: " .. t.tests .. " tests")
