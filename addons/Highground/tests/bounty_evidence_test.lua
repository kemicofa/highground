local t = dofile("../../tools/harness.lua")("bounty evidence")
local F = dofile("tests/bounties/public/fixture.lua")

local function Hunter(missing)
  local s = F.new("Hunter", { client = "cata" })
  if missing then s.units.player.guid = nil end
  s.env.Screenshot = function() end
  assert(s.ns.Bounty.Add("Enemy", 1))
  return s, s.ns.Bounty
end

local function Event(s, sub, source, name, ...)
  name = name or "Enemy"
  s.combatEvent = { s.now, sub, false, source, "Source", 0x511, 0,
    "Player-1-" .. name, name .. "-Realm", 0x548, 0, ... }
  s:event("COMBAT_LOG_EVENT_UNFILTERED")
end

t.test("a missing attacker's GUID cannot match a missing player GUID", function()
  local s, B = Hunter(true)
  Event(s, "PARTY_KILL", nil)
  t.equal(#B.Ledger.All(), 0, "missing identity cannot trigger a claim")
  t.equal(#B.Kills.History(), 0, "no local proof")
  s:assertHealthy()
end)


for _, value in ipairs({ "", { secret = true } }) do
  local kind = type(value) == "string" and "empty" or "unreadable"
  t.test(kind .. " attacker and pet GUIDs never match", function()
    local s, B = Hunter()
    s.units.pet = { guid = value }
    Event(s, "PARTY_KILL", value)
    t.equal(#B.Ledger.All(), 0, "no claim")
    t.equal(#B.Kills.History(), 0, "no proof")
    s:assertHealthy()
  end)
end

t.test("missing, nonfatal and invalid amounts never confirm a killing blow", function()
  local s, B = Hunter()
  for _, value in ipairs({ -1, 0/0, math.huge, { secret = true } }) do
    Event(s, "SPELL_DAMAGE", s.units.player.guid, nil, 1, "Spell", 1, 1, value)
  end
  Event(s, "SWING_DAMAGE", s.units.player.guid, nil, 20)
  Event(s, "SPELL_DAMAGE", nil, nil, 1, "Spell", 1, 1, 0)
  t.equal(#B.Ledger.All(), 0, "no claim")
  t.equal(#B.Kills.History(), 0, "no proof")
  s:assertHealthy()
end)

local function Fall(s, name, source)
  Event(s, "ENVIRONMENTAL_DAMAGE", source or "Environment", name, "FALLING", 100, 0)
end

for _, mode in ipairs({ "native", "refused", "missing", "throwing" }) do
  t.test(mode .. " timers keep overlapping environmental deaths separate", function()
    local s, B = Hunter()
    s:advance(3)
    assert(B.Add("Second", 10)); assert(B.Add("Third", 20))
    local timers, late = s.env.C_Timer, {}
    if mode == "missing" then s.env.C_Timer = nil
    elseif mode ~= "native" then
      local function Refuse(_, fn)
        late[#late + 1] = fn
        if mode == "throwing" then error("unavailable") end
        return false
      end
      s.env.C_Timer = { After = Refuse, NewTimer = Refuse }
    end
    local at = B.Public.Now()
    Fall(s, "Enemy")
    Fall(s, "Second")
    s:advance(0.35)
    Event(s, "PARTY_KILL", s.units.player.guid, "Second")
    t.equal(#B.Ledger.All(), 1, "only the credited target triggers a reward")
    t.equal(B.Ledger.All()[1].cause.environment, "FALLING", "late credit keeps its cause")
    t.equal(#B.Kills.History(), 1, "confirmed credit appears immediately")
    s:advance(0.7)
    Fall(s, "Third")
    s:advance(1.05)
    t.equal(#B.Kills.History(), 2, "staggered observations keep distinct deadlines")
    local first = B.Kills.History()[1]
    t.equal(first.name, "Enemy-Realm", "first uncredited death")
    t.equal(first.killedAt, at, "time of death survives the wait")
    t.equal(first.evidence, "observed death", "no false confirmation")
    assert(not first.reported)
    s:advance(1.1)
    s.env.C_Timer = timers
    for _, fn in ipairs(late) do fn() end
    t.equal(#B.Kills.History(), 3, "no late callback duplicates")
    t.equal(B.Kills.History()[1].name, "Third-Realm", "last target observed")
    t.equal(#B.Ledger.All(), 1, "no environmental claims")
    t.equal(next(B.Kills.fatal), nil, "pending evidence retired")
    s:assertHealthy()
  end)
end

t.test("environment and damage transfers need independent kill credit", function()
  local s, B = Hunter()
  assert(B.Add("Other", 2))
  Fall(s, nil, s.units.player.guid)
  Event(s, "DAMAGE_SPLIT", s.units.player.guid, "Other", 123, "Shared", 1, 50, 0)
  s:advance(2.1)
  t.equal(#B.Ledger.All(), 0, "unconfirmed deaths cannot claim")
  for _, hit in ipairs(B.Kills.History()) do
    t.equal(hit.evidence, "observed death", "no invented hunter credit")
    assert(not hit.reported)
  end
  s:assertHealthy()
end)

t.test("scope changes, later damage and withdrawal retire outstanding observations", function()
  local s, B = Hunter()
  Fall(s)
  B.Emit("scope"); s:advance(2.15)
  Fall(s)
  Event(s, "SWING_DAMAGE", "Player-Other", nil, 20, -1)
  s:advance(2.15)
  Fall(s)
  B.Personal()["enemy-realm"] = nil
  B.Emit("updated"); s:advance(2.15)
  t.equal(next(B.Kills.fatal), nil, "no pending evidence")
  t.equal(#B.Kills.History(), 0, "no stale poster or proof")
  t.equal(#B.Ledger.All(), 0, "no reward")
  s:assertHealthy()
end)

t.test("a duplicate environmental report neither defers nor doubles the observation", function()
  local s, B = Hunter()
  Fall(s); s:advance(1.5)
  Fall(s); s:advance(0.6)
  t.equal(#B.Kills.History(), 1, "original deadline")
  s:advance(2)
  t.equal(#B.Kills.History(), 1, "single observation")
  t.equal(#B.Ledger.All(), 0, "no claim")
  s:assertHealthy()
end)

t.test("wrong target IDs and another player's kills never consume the reward", function()
  local s, B = Hunter()
  B.Personal()["enemy-realm"].guid = "Player-1-Different"
  Fall(s); Event(s, "PARTY_KILL", s.units.player.guid)
  s:advance(3)
  t.equal(#B.Kills.History(), 0, "mismatched target")
  B.Personal()["enemy-realm"].guid = "Player-1-Enemy"
  Fall(s); Event(s, "PARTY_KILL", "Player-1-Other")
  s:advance(3)
  t.equal(#B.Ledger.All(), 0, "another hunter's credit is not yours")
  t.equal(B.Kills.History()[1].evidence, "observed death", "only an observation")
  s:assertHealthy()
end)

t.test("mere observations never become local or incoming reports", function()
  local s, B = Hunter()
  local observed, now = "observed death", B.Public.Now()
  local cause = { event = "ENVIRONMENTAL_DAMAGE", environment = "FALLING" }
  local entry = B.Personal()["enemy-realm"]
  assert(not B.Claim("Enemy", nil, now, observed, true, cause), "direct claim")
  assert(not B.Ledger.Record(entry, B.Me(), now, observed, cause), "local record")
  assert(not B.Kills.Unpack(B.Kills.Pack(observed, cause)), "organization reports")
  assert(not B.Pot.Claim(B.Pot.Find("Enemy"), now, observed, true, cause), "contributions")
  t.equal(#B.Ledger.All(), 0, "no claim")
  assert(B.Claim("Enemy", nil, now, nil, true), "manual report is still available")
  t.equal(B.Ledger.All()[1].evidence, "manual report", "manual reports keep their label")
  s:assertHealthy()
end)

t.test("only eligible evidence can be queued or received for a shared reward", function()
  local poster, hunter = F.new("Poster", { client = "cata" }), F.new("Hunter", { client = "cata" })
  local A, B = poster.ns.Bounty, hunter.ns.Bounty
  local p = assert(A.Public.Post("Enemy", 1))
  A.Public.QueueOffer(p, B.Me()); F.deliver(poster, hunter)
  local now, observed = B.Public.Now(), "observed death"
  assert(not B.Public.Claim("Enemy", observed, now, nil, nil, true), "direct public claim")
  assert(not B.Public.Claim("Enemy", "unknown", now, nil, nil, true), "unrecognized evidence")
  t.equal(next(B.Public.Data().claims), nil, "no local claim")
  assert(B.Public.Claim("Enemy", "honor credit", now, nil, nil, true))
  local valid = assert(F.claim(hunter))
  local invalid = B.Public.Copy(valid); invalid.evidence = observed
  assert(not A.Public.ReceiveClaim(invalid, B.Me()), "remote observation rejected")
  t.equal(next(A.Public.Data().claims), nil, "no remote claim")
  assert(A.Public.ReceiveClaim(valid, B.Me()), "named honor still receives human review")
  t.equal(A.Public.Data().claims[valid.id].state, "claimed", "no automatic approval")
  poster:assertHealthy(); hunter:assertHealthy()
end)

t.test("a bare Retail honor name cannot choose among realms", function()
  local s = F.new("Hunter", { client = "retail" })
  local B = s.ns.Bounty
  local function Honor(name) s:event("CHAT_MSG_COMBAT_HONOR_GAIN", name .. " dies, honorable kill") end
  assert(B.Add("Enemy", 1))
  assert(B.Add("Enemy-Elsewhere", 5))
  Honor("Enemy")
  t.equal(#B.Ledger.All(), 0, "two active bounties with one short name")
  Honor("Enemy-Elsewhere")
  t.equal(B.Ledger.All()[1].name, "Enemy-Elsewhere", "realm-qualified honor is unambiguous")
  t.equal(B.Ledger.All()[1].evidence, "honor credit", "assist is possible")
  s.ns.Nearby.Note("Enemy-Third", "ROGUE", 80)
  Honor("Enemy")
  t.equal(#B.Ledger.All(), 1, "do not credit the local realm over a different sighting")
  s.ns.Nearby.Note("Enemy-Realm", "PRIEST", 80)
  Honor("Enemy")
  t.equal(#B.Ledger.All(), 1, "ambiguous journal cannot resolve a bounty")
  s:assertHealthy()
end)

t.test("unrelated lethal damage bypasses the reward board", function()
  local s, B = Hunter()
  local calls, find = 0, B.Pot.Find
  B.Pot.Find = function(...) calls = calls + 1; return find(...) end
  for i = 1, 100 do
    Event(s, "SWING_DAMAGE", "Player-Other", "Stranger" .. i, 50, 0)
    Event(s, "PARTY_KILL", s.units.player.guid, "Stranger" .. i)
  end
  t.equal(calls, 0, "no board rebuild")
  assert(B.Add("Stranger", 5))
  Event(s, "PARTY_KILL", s.units.player.guid, "Stranger")
  t.equal(#B.Ledger.All(), 1, "new bounty remains detectable")
  s:assertHealthy()
end)

t.test("the observed poster opens the bounty and copies only a local observation", function()
  local s, B = Hunter()
  Fall(s); s:advance(2.4); s:event("SCREENSHOT_SUCCEEDED")
  local w = B.Proof.win
  t.equal(w.details:GetText(), "View bounty", "no report to open")
  t.equal(w.proof:GetText(), "Copy observation", "no suggestion to submit proof")
  w.proof:Click()
  local text = B.Exchange.copyWin:GetText()
  assert(text:find("killer unconfirmed", 1, true) and text:find("Fall damage", 1, true))
  assert(not text:find("Hunter:", 1, true) and not text:find("Discord", 1, true))
  B.Exchange.copyWin.done:Click()
  w.details:Click()
  assert(B.Details.win:IsVisible() and B.Details.name == "Enemy-Realm")
  t.equal(#B.Ledger.All(), 0, "viewing and copying cannot claim a reward")
  s:assertHealthy()
end)

t.test("a burst uses one alarm and overflow preserves earlier pending credit", function()
  local s, B = Hunter()
  s:advance(3)
  local calls = 0
  local timers = s.env.C_Timer
  s.env.C_Timer = { After = function(seconds, fn)
    if seconds == 2 then calls = calls + 1 end -- ignore Nearby's alert and redraw timers
    return timers.After(seconds, fn)
  end }
  local sample = B.Personal()["enemy-realm"]
  local entries = B.Personal()
  for i = 1, 257 do
    local entry = B.Public.Copy(sample)
    entry.name = "Wanted" .. i .. "-Realm"
    entries[B.Key(entry.name)] = entry
  end
  B.Emit("updated")
  for i = 1, 257 do Fall(s, "Wanted" .. i) end
  t.equal(calls, 1, "one alarm")
  t.equal(F.count(B.Kills.fatal), 256, "bounded pending set")
  assert(B.Kills.fatal["Player-1-Wanted1"], "first pending observation retained")
  s.env.C_Timer = timers
  B.Emit("scope"); s:advance(3)
  t.equal(next(B.Kills.fatal), nil, "scope releases the entire queue")
  t.equal(#B.Kills.History(), 0, "expired callback cannot create evidence")
  s:assertHealthy()
end)

t.finish("Bounty evidence: " .. t.tests .. " scenarios")
