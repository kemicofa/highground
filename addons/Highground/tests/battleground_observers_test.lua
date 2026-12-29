-- Run from addons/Highground with luajit tests/battleground_observers_test.lua.
local t = dofile("../../tools/harness.lua")("battleground observers")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function team()
  local sim = new("cata")
  local _, plate = sim:enemy("Scout")
  sim.units[plate] = nil
  sim.members = 3
  sim.units.party1 = { name = "Buddy", realm = "East", position = { x = 0.21, y = 0.32 } }
  sim.units.party2 = { name = "Buddy", realm = "West", position = { x = 0.73, y = 0.84 } }
  sim:join(93, 529, "Arathi Basin")
  return sim, sim.ns.Intel
end

t.test("a qualified melee observer is located by realm even with a namesake in the party", function()
  local sim, I = team()
  sim:combatLog("SWING_DAMAGE", "Buddy-East", "Scout-Realm")
  local report = assert(I.intel["Scout-Realm"], "observed Scout")
  t.equal(report.x, 0.21, "East is the observer")
  t.equal(report.y, 0.32, "the West position belongs to another player")
  sim:assertHealthy()
end)

t.finish("Battleground observers: " .. t.tests .. " tests")
