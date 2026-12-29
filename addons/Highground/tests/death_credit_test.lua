local t = dofile("../../tools/harness.lua")("death credit")
local H = dofile("tests/bounties/suggestions/fixture.lua")
local function Start(build)
  local s = H.new("Alice", { client = build == 40402 and "cata" or "retail", build = build })
  s.regionalNames = build == 16001
  return s
end

local function Count(s) return #s.ns.Bounty.Suggestions.Data().events end
local function Fatal(at, name)
  return { timestamp = at, sourceName = name or "Rival Scout-Realm", sourceFlags = 0x548 }
end

for _, build in ipairs({ 40402, 120100, 16001 }) do
  for _, mode in ipairs({ "refused", "missing", "throwing" }) do
    t.test(build .. " a " .. mode .. " timer cannot lose or duplicate player death credit", function()
      local s, late = Start(build), {}
      s:advance(3)
      if mode == "missing" then s.env.C_Timer = nil
      else
        local function Fail(_, f)
          late[#late + 1] = f
          if mode == "throwing" then error("unavailable") end
          return false
        end
        s.env.C_Timer.NewTimer, s.env.C_Timer.After = Fail, Fail
      end
      H.death(s, "Rival Scout-Realm")
      t.equal(Count(s), 1, "timer fallback works before late callbacks")
      for _, f in ipairs(late) do f() end
      t.equal(Count(s), 1, "one death shared by the consumers")
      t.equal(s.ns.NearbyHistory.Get("Rival Scout-Realm").killedMe, 1, "one journal death")
      s:assertHealthy()
    end)
  end
end

for _, build in ipairs({ 120100, 16001 }) do
  t.test(build .. " a delayed or stale first recap can be retried once", function()
    local s, calls = Start(build), 0
    s.env.C_DeathRecap = { GetRecapEvents = function()
      calls = calls + 1
      if calls > 1 then return { Fatal(calls <= 3 and 10 or 20) } end
    end }
    for i = 1, 2 do
      s.units.player.dead = false; s:event("PLAYER_ALIVE")
      s.units.player.dead = true; s:event("PLAYER_DEAD"); s:event("PLAYER_DEAD")
      s:advance(3)
      t.equal(Count(s), i, "latest kill counted exactly once")
      t.equal(calls, i * 2, "one extra read per late recap")
    end
    s.units.player.dead = false; s:event("PLAYER_UNGHOST")
    s.env.C_DeathRecap.GetRecapEvents = function() calls = calls + 1; return {} end
    s.units.player.dead = true; s:event("PLAYER_DEAD"); s:advance(30)
    t.equal(calls, 6, "empty recap does not lead to polling")
    t.equal(Count(s), 2, "no invented credit")
    s:assertHealthy()
  end)

  for _, event in ipairs({ "PLAYER_UNGHOST", "PLAYER_ENTERING_WORLD", "DUEL_COUNTDOWN", "UNIT_FACTION" }) do
    t.test(build .. " a pending recap ends at " .. event, function()
      local s, calls = Start(build), 0
      s.env.C_DeathRecap = { GetRecapEvents = function()
        calls = calls + 1
        if calls > 1 then return { Fatal(50) } end
      end }
      s.units.player.dead = true; s:event("PLAYER_DEAD"); s:advance(1.05)
      t.equal(calls, 1, "initial read")
      if event == "PLAYER_UNGHOST" then s.units.player.dead = false end
      if event == "UNIT_FACTION" then s.units.player.guid = "Player-1-Another" end
      s:event(event, "player"); s:advance(4)
      t.equal(calls, 1, "no stale retry")
      t.equal(Count(s), 0, "no credit in another life or scope")
      s:assertHealthy()
    end)
  end

  t.test(build .. " a partial, malformed or hidden recap never confirms a kill", function()
    local s = Start(build)
    for i, value in ipairs({ -1, { secret = true }, 0/0, math.huge }) do
      local fatal = Fatal(i)
      fatal.overkill = value
      H.death(s, nil, { fatal })
    end
    H.death(s, nil, { Fatal(5), Fatal(0/0) })
    H.death(s, nil, { Fatal(math.huge) })
    H.death(s, nil, { Fatal(6), [3] = { timestamp = 7, event = "ENVIRONMENTAL_DAMAGE" } })
    local fall = Fatal(8)
    fall.event = "ENVIRONMENTAL_DAMAGE"
    H.death(s, nil, { fall })
    t.equal(Count(s), 0, "invalid and incomplete reports skipped")
    local lethal = Fatal(9)
    lethal.overkill = 0
    H.death(s, nil, { lethal })
    t.equal(Count(s), 1, "zero overkill is conclusive")
    s:assertHealthy()
  end)

  t.test(build .. " GUID details take priority over a namesake in the journal", function()
    local s = Start(build)
    local journal, nearby = s.ns.NearbyHistory, s.ns.Nearby
    local second = build == 16001 and "Scout" or "Distant Realm"
    local actual = build == 16001 and "Rival Scout" or "Rival-DistantRealm"
    local namesake = build == 16001 and "Rival" or "Rival-Realm"
    nearby.Note(namesake, "ROGUE", 80)
    s.env.GetPlayerInfoByGUID = function(guid)
      if guid == "Player-victim" then return "Rogue", "ROGUE", "Orc", "Orc", 2, "Rival", second end
    end
    local function Kill() s:event("PARTY_KILL", s.units.player.guid, "Player-victim") end
    Kill()
    t.equal(journal.Get(namesake).killedThem, 0, "a different realm or surname must not claim this kill")
    t.equal(journal.Get(actual), nil, "unseen enemy not added from a kill")
    nearby.Note(actual, "ROGUE", 80)
    s.units.target = { guid = "Player-victim", name = "Unknown" }
    Kill()
    t.equal(journal.Get(actual).killedThem, 1, "a loading unit falls back to the GUID")
    local fatal = Fatal(10, "Rival")
    fatal.sourceGUID = "Player-victim"
    H.death(s, nil, { fatal })
    t.equal(journal.Get(actual).killedMe, 1, "the recap identifies the correct full name")
    t.equal(journal.Get(namesake).killedMe, 0, "no mistaken death against a namesake")
    t.equal(Count(s), 1, "death also recorded for suggestions")
    s:assertHealthy()
  end)
end

t.test("on Retail an empty realm from the GUID identifies our own realm", function()
  local s = Start(120100)
  s.ns.Nearby.Note("Rival-Other", "ROGUE", 80)
  s.ns.Nearby.Note("Rival-Realm", "ROGUE", 80)
  s.env.GetPlayerInfoByGUID = function() return "Rogue", "ROGUE", "Orc", "Orc", 2, "Rival", "" end
  s:event("PARTY_KILL", s.units.player.guid, "Player-victim")
  t.equal(s.ns.NearbyHistory.Get("Rival-Realm").killedThem, 1, "same realm chosen")
  t.equal(s.ns.NearbyHistory.Get("Rival-Other").killedThem, 0, "other realm untouched")
  s:assertHealthy()
end)

t.test("only personal observations can disambiguate a short recap name", function()
  local s = Start(120100)
  s.ns.Nearby.seen["Rival-Other"] = { name = "Rival-Other", last = s.now, by = "Friend" }
  H.death(s, nil, { Fatal(1, "Rival") })
  t.equal(Count(s), 0, "a shared-only sighting cannot identify a killer")
  s.ns.Nearby.Note("Rival-Realm", "ROGUE", 80)
  H.death(s, nil, { Fatal(2, "Rival") })
  t.equal(Count(s), 1, "personal evidence resolves the name")
  s:assertHealthy()
end)

t.test("Cata damage shields and instant kills require readable hostile evidence", function()
  local s = Start(40402)
  H.death(s, "Rival-Realm", nil, "DAMAGE_SHIELD", -1)
  H.death(s, "Rival-Realm", nil, "DAMAGE_SHIELD", math.huge)
  H.death(s, "Rival-Realm", nil, "DAMAGE_SPLIT", 100)
  t.equal(Count(s), 0, "nonlethal, invalid and transferred damage ignored")
  H.death(s, "Rival-Realm", nil, "DAMAGE_SHIELD", 0)
  t.equal(Count(s), 1, "fatal damage shield")
  H.death(s, "Rival-Realm", nil, "SPELL_INSTAKILL")
  t.equal(Count(s), 2, "direct instant kill")
  s:assertHealthy()
end)

t.test("honor pairing ends when the character changes or the encounter is forgotten", function()
  local s, name = Start(120100), "Rival-Realm"
  s.units.target = { guid = "Player-victim", name = "Rival", realm = "Realm", enemy = true }
  local function Meet() s.ns.Nearby.Note(name, "ROGUE", 80) end
  local function Kill() s:event("PARTY_KILL", s.units.player.guid, "Player-victim") end
  local function Honor() s:event("CHAT_MSG_COMBAT_HONOR_GAIN", "Rival dies, honorable kill Rank: Scout") end
  local function Current() return s.ns.NearbyHistory.Get(name).killedThem end
  Meet(); Kill(); Honor()
  t.equal(Current(), 1, "paired reports within a character")
  Kill()
  s.units.player.guid = "Player-1-Another"; s:event("UNIT_FACTION", "player")
  Meet(); Honor()
  t.equal(Current(), 1, "a prior character cannot suppress this report")
  s.ns.NearbyHistory.Clear()
  Meet(); Kill()
  t.equal(Current(), 1, "a discarded encounter cannot suppress this report")
  s:assertHealthy()
end)

t.test("a contradictory or unrelated identity cannot be used for recap credit", function()
  local s = Start(120100)
  s.units.target = { guid = "Player-else", name = "Someone", realm = "Else", enemy = true }
  s.ns.Nearby.Note("Rival-Realm", "ROGUE", 80)
  local fatal = Fatal(1, "Rival")
  fatal.sourceGUID = "Player-else"
  H.death(s, nil, { fatal })
  fatal = Fatal(2, "Rival-Realm")
  fatal.destGUID = "Player-else"
  H.death(s, nil, { fatal })
  fatal.timestamp, fatal.destGUID = 3, { secret = true }
  H.death(s, nil, { fatal })
  t.equal(Count(s), 0, "uncertain attacker or victim")
  t.equal(s.ns.NearbyHistory.Get("Rival-Realm").killedMe, 0, "no journal death")
  s:assertHealthy()
end)

t.finish("Death credit: " .. t.tests .. " scenarios")
