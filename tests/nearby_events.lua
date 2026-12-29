-- Nearby tracking costs on every client: event registration follows the
-- feature and instances, creature churn never redraws, combat-log bursts
-- coalesce, row bindings stay put and the journal prunes without sorting.
return function(addon)
  local t = dofile("../../tools/harness.lua")(addon .. " nearby events")
  local new = dofile("../../tools/wowsim/battleground/runtime.lua")
  local test, equal = t.test, t.equal
  local function setup(client, build, saved, configure)
    local sim = new(client, saved or {}, function(s, env)
      s.addon = addon
      s.manifest = addon .. (client == "cata" and "_Cata" or "") .. ".toc"
      env.GetBuildInfo = function() return "x", "1", "Nov 22 2026", build end
      env.UnitIsPlayer = function(unit) return s.units[unit] ~= nil and not s.units[unit].npc end
      if configure then configure(s, env) end
    end)
    -- An English client names Stealth (core/Stealth.lua asks it by spell ID).
    local name = sim.env.C_Spell.GetSpellName
    sim.env.C_Spell.GetSpellName = function(id) return id == 1784 and "Stealth" or name(id) end
    return sim
  end
  local function plate(sim, i, name, fields)
    fields = fields or {}
    fields.name, fields.enemy, fields.classID, fields.level = name, fields.enemy ~= false, fields.classID or 4, 60
    sim.units["nameplate" .. i] = fields
    sim:event("NAME_PLATE_UNIT_ADDED", "nameplate" .. i)
    return fields
  end
  local function frame(sim) return sim.ns.Nearby.events end
  local function spy(owner, key)
    local base, calls = owner[key], { n = 0 }
    owner[key] = function(...) calls.n = calls.n + 1; return base(...) end
    return calls, function() owner[key] = base end
  end

  for _, case in ipairs({ { "cata", 40402 }, { "retail", 120100 }, { "retail", 16001 } }) do
    local client, build = case[1], case[2]
    local log = client == "cata"

    test(build .. ": hot events are registered only while tracking the open world", function()
      local extra = {}
      local sim = setup(client, build, nil, function(s, env)
        env.C_NamePlate.GetNamePlates = function() return extra end
      end)
      local N, f = sim.ns.Nearby, nil
      sim:advance(1)
      f = assert(frame(sim), "nearby event frame")
      assert(N.State() == "tracking" and f.events.UNIT_AURA and f.events.NAME_PLATE_UNIT_ADDED, "tracking in the open world")
      equal(f.events.COMBAT_LOG_EVENT_UNFILTERED == true, log, "combat log only where the client has one")
      sim.ns.Core.db.nearby = false
      sim:advance(1)
      equal(N.State(), "off", "a disabled feature stops tracking within one poll")
      for _, event in ipairs({ "UNIT_AURA", "UNIT_FLAGS", "UNIT_FACTION", "UNIT_NAME_UPDATE",
        "UNIT_TARGETABLE_CHANGED", "PLAYER_SOFT_ENEMY_CHANGED", "NAME_PLATE_UNIT_ADDED",
        "UPDATE_MOUSEOVER_UNIT", "PLAYER_TARGET_CHANGED", "COMBAT_LOG_EVENT_UNFILTERED", "UNIT_SPELLCAST_SUCCEEDED" }) do
        assert(not f.events[event], event .. " is unregistered while off")
      end
      assert(f.events.PLAYER_ENTERING_WORLD and f.events.ZONE_CHANGED_NEW_AREA, "world transitions stay observed")
      -- A plate above the seeded tokens appears while tracking is off.
      sim.units.nameplate45 = { name = "Latecomer", enemy = true, classID = 4 }
      extra[1] = { namePlateUnitToken = "nameplate45" }
      sim:event("NAME_PLATE_UNIT_ADDED", "nameplate45")
      equal(N.seen["Latecomer-Realm"], nil, "no sighting while off")
      sim.ns.Core.db.nearby = true
      sim:advance(1)
      assert(N.State() == "tracking" and f.events.UNIT_AURA, "re-enabling restores the events")
      equal(N.count, 1, "plates shown before resuming are counted")
      assert(N.seen["Latecomer-Realm"], "and listed")
      local H, D = sim.ns.NearbyHistory, sim.ns.PlayerDeaths
      local history = log and "COMBAT_LOG_EVENT_UNFILTERED" or "CHAT_MSG_COMBAT_HONOR_GAIN"
      assert(H.events.events[history], "kill credit is observed in the open world")
      equal(D.events.events.COMBAT_LOG_EVENT_UNFILTERED == true, log, "fatal hits too, where the client has a combat log")
      sim:join()
      assert(N.State() == "paused" and not f.events.UNIT_AURA, "battlegrounds receive no nearby unit events")
      assert(not H.events.events[history], "nor encounter-history events")
      assert(not D.events.events.COMBAT_LOG_EVENT_UNFILTERED, "nor the death observer's combat log")
      sim:leave()
      assert(N.State() == "tracking" and f.events.UNIT_AURA, "leaving the instance resumes tracking")
      assert(H.events.events[history], "history resumes in the open world")
      equal(D.events.events.COMBAT_LOG_EVENT_UNFILTERED == true, log, "and the death observer")
      sim.ns.Core.db.nearbyHistory = false
      sim:advance(1)
      assert(not H.events.events[history], "turning history off stops its events")
      assert(f.events.UNIT_AURA, "while the list keeps tracking")
      sim:assertHealthy()
    end)

    test(build .. ": creature and unchanged enemy updates never redraw the panel", function()
      local sim = setup(client, build, { nearbyRows = 5 })
      local N = sim.ns.Nearby
      local enemy = plate(sim, 1, "Rogue")
      for i = 2, 6 do plate(sim, i, "Creature" .. i, { npc = true, enemy = i % 2 == 0 }) end
      sim:advance(1.5)
      local updates, restore = spy(N, "Update")
      for _ = 1, 50 do
        for i = 2, 6 do
          sim:event("UNIT_AURA", "nameplate" .. i)
          sim:event("UNIT_FLAGS", "nameplate" .. i)
        end
        sim:event("UNIT_AURA", "nameplate1")
        sim:event("UNIT_FLAGS", "nameplate1")
      end
      equal(updates.n, 0, "creature churn and unchanged enemy auras and flags draw nothing")
      enemy.buffs = { { spellId = 1784 } }
      sim:event("UNIT_AURA", "nameplate1")
      equal(updates.n, 1, "a new hiding aura redraws once")
      equal(N.rows[1].sub.text, "Lv 60 · Stealth", "and is shown on the row")
      enemy.dead = true
      sim:event("UNIT_FLAGS", "nameplate1")
      sim:advance(0.1)
      equal(N.count, 0, "player flag changes still update the live count")
      enemy.dead = false
      sim:event("UNIT_FLAGS", "nameplate1")
      sim:advance(0.1)
      equal(N.count, 1, "resurrection counts before the next poll")
      restore()
      sim:assertHealthy()
    end)

    test(build .. ": target, mouseover and nameplate bursts redraw at most ten times a second", function()
      local sim = setup(client, build, { nearbyRows = 5 })
      local N = sim.ns.Nearby
      for i = 1, 6 do plate(sim, i, "Enemy" .. i) end
      sim:advance(1.5)
      local updates, restore = spy(N, "Update")
      for i = 1, 60 do
        sim.units.target = sim.units["nameplate" .. (i % 6 + 1)]
        sim:event("PLAYER_TARGET_CHANGED")
        sim:event("UPDATE_MOUSEOVER_UNIT")
        sim:event("UNIT_FLAGS", "nameplate" .. (i % 6 + 1))
        if i % 10 == 0 then sim:event("NAME_PLATE_UNIT_REMOVED", "nameplate" .. (i / 10)) end
      end
      equal(updates.n, 1, "a burst within one frame redraws once at first")
      sim:advance(0.1)
      equal(updates.n, 2, "and once more when the window ends")
      equal(N.count, 1, "with the latest state: only the target is still in sight")
      plate(sim, 7, "Late")
      assert(N.seen["Late-Realm"], "a new enemy is listed at once")
      sim:advance(0.1)
      equal(N.rows[1].attrs.macrotext1, "/targetexact Late-Realm", "and drawn within the window")
      restore()
      sim:assertHealthy()
    end)

    test(build .. ": loading plates recover after failed timers and a tracking restart", function()
      local sim = setup(client, build)
      sim:advance(1.12)
      local N, timers = sim.ns.Nearby, sim.env.C_Timer
      local after, native, old = timers.After, timers.NewTimer
      timers.After = function(delay, fn)
        if delay == 0.05 then old = fn; return false end
        return after(delay, fn)
      end
      timers.NewTimer = function(delay, fn)
        if delay == 0.05 then error("timer denied") end
        return native(delay, fn)
      end
      local function send(event, unit) N.events.scripts.OnEvent(N.events, event, unit) end
      local token = "nameplate59"
      sim.units[token] = { name = sim.env.UNKNOWNOBJECT, enemy = true, classID = 4 }
      send("NAME_PLATE_UNIT_ADDED", token)
      sim.units[token].name = "Recovered"
      sim:advance(0.06)
      assert(N.seen["Recovered-Realm"], "retry sees the player before the one-second poll")
      send("NAME_PLATE_UNIT_REMOVED", token)
      sim.units[token].name = sim.env.UNKNOWNOBJECT
      send("NAME_PLATE_UNIT_ADDED", token)
      sim.ns.Core.db.nearby = false
      N.SyncEvents()
      timers.After, timers.NewTimer = after, native
      sim.ns.Core.db.nearby = true
      N.SyncEvents()
      send("NAME_PLATE_UNIT_ADDED", token)
      sim.units[token].name = "Current"
      old()
      equal(N.seen["Current-Realm"], nil, "rejected timer cannot consume a new arrival")
      sim:advance(0.06)
      assert(N.seen["Current-Realm"], "fresh timer sees the new player")
      sim:assertHealthy()
    end)

    test(build .. ": fresh world scans can recover previously seen slots above forty", function()
      local sim = setup(client, build)
      local N = sim.ns.Nearby
      sim:advance(1.12)
      plate(sim, 59, "Before")
      sim:event("NAME_PLATE_UNIT_REMOVED", "nameplate59")
      sim.units.nameplate59 = { name = "After", classID = 5, enemy = true }
      sim.env.C_NamePlate.GetNamePlates = function() error("unavailable") end
      sim:event("ZONE_CHANGED_NEW_AREA")
      sim:advance(1.1)
      assert(not N.seen["After-Realm"], "a removed token stays out of normal scans")
      sim:event("PLAYER_ENTERING_WORLD")
      assert(N.seen["After-Realm"], "the new world supplies a fresh observation")
      equal(N.Count(), 1, "only the current occupant counts")
      sim:assertHealthy()
    end)

    test(build .. ": 40 loading plates share bounded retries and never rescan the zone", function()
      local sim = setup(client, build)
      sim:advance(1.12)
      local N = sim.ns.Nearby
      local checks = spy(N, "NoteUnit")
      local draws = spy(N, "Update")
      local after, timers = sim.env.C_Timer.After, 0
      sim.env.C_Timer.After = function(delay, fn)
        if delay == 0.05 then timers = timers + 1 end
        after(delay, fn)
      end
      local frame = N.events
      local function send(event, unit) frame.scripts.OnEvent(frame, event, unit) end
      for i = 1, 40 do
        local token = "nameplate" .. i
        sim.units[token] = { name = sim.env.UNKNOWNOBJECT, enemy = true, classID = 4 }
        send("NAME_PLATE_UNIT_ADDED", token)
      end
      equal(timers, 1, "one timer for the entire arrival burst")
      equal(draws.n, 0, "placeholder names do not consume the redraw window")
      for i = 1, 10 do send("NAME_PLATE_UNIT_REMOVED", "nameplate" .. i) end
      sim:advance(0.06)
      equal(checks.n, 70, "only the remaining 30 unresolved tokens were retried")
      for i = 11, 20 do sim.units["nameplate" .. i].name = "Resolved" .. i end
      sim:advance(0.12)
      equal(checks.n, 100, "one more check per unresolved unit")
      equal(N.count, 10, "newly readable enemies reach the counter together")
      equal(draws.n, 1, "one draw for the whole batch")
      sim:advance(0.57)
      equal(checks.n, 120, "twenty unresolved plates get a final check then stop")
      equal(draws.n, 1, "no additional redraws while waiting")
      assert(not N.seen["Unknown-Realm"], "no placeholder identity")
      sim:assertHealthy()
    end)

    test(build .. ": row bindings change only when their enemy does", function()
      local sim = setup(client, build, { nearbyRows = 5 })
      local N = sim.ns.Nearby
      plate(sim, 1, "First"); sim:advance(1.2)
      plate(sim, 2, "Second"); sim:advance(1.2)
      local binds, restore = spy(sim.ns.Core, "SetTargetFocus")
      sim:advance(5)
      equal(binds.n, 0, "polling an unchanged list never rewrites secure attributes")
      plate(sim, 3, "Third")
      assert(binds.n > 0, "a new enemy reorders the rows")
      equal(N.rows[1].attrs.macrotext1, "/targetexact Third-Realm", "newest first")
      equal(N.rows[3].attrs.macrotext1, "/targetexact First-Realm", "older rows follow")
      sim.ns.Core.db.nearby = false
      sim:advance(1)
      equal(N.rows[1].attrs.macrotext1, nil, "disabling clears the bindings")
      restore()
      sim:assertHealthy()
    end)

    test(build .. ": an idle open-world poll allocates almost nothing", function()
      local sim = setup(client, build)
      local N = sim.ns.Nearby
      for i = 1, 5 do plate(sim, i, "Creature" .. i, { npc = true }) end
      sim:advance(2)
      local update, scans = N.Update, 0
      collectgarbage("collect"); collectgarbage("stop")
      local before = collectgarbage("count")
      for _ = 1, 60 do update(); scans = scans + 1 end
      local allocated = collectgarbage("count") - before
      collectgarbage("restart")
      equal(scans, 60, "one minute of polls")
      assert(allocated < 4, "empty panel refreshes below 4 KiB/min: " .. allocated)
      sim:assertHealthy()
    end)
  end

  test("Cata combat-log bursts refresh history and bounties once per second per enemy", function()
    local sim = setup("cata", 40402)
    local N, H, B = sim.ns.Nearby, sim.ns.NearbyHistory, sim.ns.Bounty
    local seen, restoreSeen = spy(H, "Seen")
    local spots, restoreSpot = spy(B, "Spot")
    local row = { sim.now, "SPELL_DAMAGE", false, "Player-1", "Sniper-Other", 0x548, 0, "Creature-1", "Boar", 0xa48, 0, 133 }
    local function fire(n)
      for _ = 1, n do sim.combatEvent = row; N.OnCombatLog() end
    end
    fire(1)
    equal(seen.n, 1, "first sighting is recorded")
    collectgarbage("collect"); collectgarbage("stop")
    local before = collectgarbage("count")
    fire(500)
    local allocated = collectgarbage("count") - before
    collectgarbage("restart")
    equal(seen.n, 1, "repeats within a second skip history")
    equal(spots.n, 1, "and bounty sightings")
    assert(allocated < 2, "repeated rows allocate nothing: " .. allocated .. " KiB")
    sim.now = sim.now + 0.5; fire(1)
    equal(N.seen["Sniper-Other"].last, sim.now, "the sighting itself stays fresh")
    sim.now = sim.now + 0.6; fire(1)
    equal(seen.n, 2, "a second later the encounter is refreshed again")
    equal(H.Get("Sniper-Other").times, 1, "one encounter, not one per row")
    row[2], row[12] = "SPELL_AURA_APPLIED", 1784
    row[8], row[9], row[10] = "Player-1", "Sniper-Other", 0x548
    fire(1)
    equal(N.seen["Sniper-Other"].hidden.spell, "Stealth", "stealth still applies during a burst")
    restoreSeen(); restoreSpot()
    sim:assertHealthy()
  end)

  test("Cata fills in a combat-log encounter as soon as its plate appears", function()
    local calls = 0
    local sim = setup("cata", 40402, nil, function(_, env)
      env.GetPlayerInfoByGUID = function() calls = calls + 1 end
    end)
    local N, H = sim.ns.Nearby, sim.ns.NearbyHistory
    sim:advance(1.12)
    sim.combatEvent = { sim.now, "SPELL_DAMAGE", false, "Player-1", "Scout", 0x548, 0,
      "Creature-1", "Boar", 0xa48, 0, 133 }
    for _ = 1, 100 do N.OnCombatLog() end
    equal(calls, 1, "an unreadable class lookup is throttled too")
    plate(sim, 1, "Scout", { guild = "The Watch", classID = 5 })
    local e = assert(N.seen.Scout)
    equal(e.class, "PRIEST", "the unit supplies class immediately")
    equal(e.level, 60, "the unit supplies its level")
    equal(H.Get("Scout-Realm").times, 1, "the plate completes the same encounter")
    equal(#N.List(sim.now), 1, "one local row, whichever spelling arrived first")
    sim.combatEvent[5], sim.combatEvent[2], sim.combatEvent[12] = "Scout-Realm", "SPELL_CAST_SUCCESS", 1784
    N.OnCombatLog()
    equal(e.hidden.spell, "Stealth", "qualified casts use the same local row")
    sim:assertHealthy()
  end)

  test("a full journal drops only the longest-unseen encounters", function()
    local sim = setup("retail", 120100)
    local N, H = sim.ns.Nearby, sim.ns.NearbyHistory
    local all, max = H.All(), H.MAX
    H.MAX = 4
    for i = 1, 4 do all["Old" .. i .. "-Realm"] = { times = 1, killedMe = 0, killedThem = 0, first = i, last = 20 + i } end
    all["Broken-Realm"] = "damaged"
    N.Note("New-Realm", "MAGE", 60)
    equal(all["Broken-Realm"], nil, "a damaged record goes first")
    equal(all["Old1-Realm"], nil, "then the longest unseen")
    for i = 2, 4 do assert(all["Old" .. i .. "-Realm"], "newer encounters stay") end
    assert(all["New-Realm"], "the new enemy is kept")
    for i = 1, 20 do all["Extra" .. i .. "-Realm"] = { times = 1, killedMe = 0, killedThem = 0, last = i } end
    N.Note("Newest-Realm", "MAGE", 60)
    local count = 0
    for _ in pairs(all) do count = count + 1 end
    equal(count, H.MAX, "a lowered limit trims to size")
    assert(all["Newest-Realm"] and all["New-Realm"], "recent encounters survive a large trim")
    H.MAX = max
    sim:assertHealthy()
  end)

  test("mute checks compare names only for muted encounters", function()
    local sim = setup("retail", 120100)
    local H, Core = sim.ns.NearbyHistory, sim.ns.Core
    local all = H.All()
    for i = 1, 200 do all["Enemy" .. i .. "-Realm"] = { times = 1, killedMe = 0, killedThem = 0, last = i } end
    all["Quiet"] = { times = 1, killedMe = 0, killedThem = 0, muted = true }
    local canon, restore = spy(Core, "Canon")
    equal(H.Muted("Quiet-Realm"), true, "a muted alias still matches")
    equal(H.Muted("Enemy5-Realm"), false, "an unmuted enemy is not muted")
    restore()
    assert(canon.n < 10, "only muted entries are normalized, not all 200: " .. canon.n)
    sim:assertHealthy()
  end)

  test("honor credit in a full journal builds identities only for matching names", function()
    local sim = setup("retail", 120100, nil, function(_, env)
      env.COMBATLOG_HONORGAIN_NO_RANK = "%s dies (Honorable Kill)."
    end)
    local H, Core = sim.ns.NearbyHistory, sim.ns.Core
    local all = H.All()
    for i = 1, 999 do all[string.format("Enemy%03d-Realm", i)] = { times = 1, killedMe = 0, killedThem = 0, last = i } end
    all["Bitter Plot-Realm"] = { times = 1, killedMe = 0, killedThem = 0, last = 1000 }
    all["Bitter-Realm"] = { times = 1, killedMe = 0, killedThem = 0, last = 1000 }
    local built, restore = spy(Core, "CharacterName")
    sim:event("CHAT_MSG_COMBAT_HONOR_GAIN", "Bitter Plot dies (Honorable Kill).")
    restore()
    equal(all["Bitter Plot-Realm"].killedThem, 1, "the full first and last name is credited")
    equal(all["Bitter-Realm"].killedThem, 0, "a shorter name is not")
    assert(built.n < 10, "identities built only for candidates, not 1000 names: " .. built.n)
    sim:assertHealthy()
  end)

  t.finish("Nearby events: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
end
