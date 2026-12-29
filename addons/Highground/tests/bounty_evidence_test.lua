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

t.finish("Bounty evidence: " .. t.tests .. " scenarios")
