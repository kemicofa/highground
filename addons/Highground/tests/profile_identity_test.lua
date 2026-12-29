-- Run from addons/Highground with luajit tests/profile_identity_test.lua.
local t = dofile("../../tools/harness.lua")("profile identity")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("learning the character GUID after login keeps every battleground size", function()
  local sim = new("cata", nil, function(s) s.units.player.guid = nil end)
  local CS, C = sim.ns.CharacterSettings, sim.ns.Core
  assert(CS.Select("bg40"))
  C.SetFeature("sniper", false)
  assert(CS.Select("bg10"))
  C.SetFeature("sniper", true)
  local previous = CS.Key()
  sim.units.player.guid = "Player-1-A"
  sim:event("PLAYER_ENTERING_WORLD")
  assert(CS.Select("bg40"))
  t.equal(C.On("sniper"), false, "epic settings survive")
  t.equal(CS.Key(), "Player-1-A", "the GUID is authoritative")
  t.equal(C.db.characters[previous], nil, "no duplicate fallback profile")
  t.equal(C.db.liveCharacter, CS.Key(), "live settings belong to the same character")
  sim:assertHealthy()
end)

t.finish("Profile identity: " .. t.tests .. " tests")
