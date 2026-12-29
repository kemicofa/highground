-- Run from addons/Highground with luajit tests/teammate_names_test.lua.
local t = dofile("../../tools/harness.lua")("teammate names")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function party(client)
  local s = new(client, {})
  s.members, s.regionalNames = 3, client == "forever"
  for i, realm in ipairs({ "East", "West" }) do
    local name = s.regionalNames and ("Luna " .. realm) or "Luna"
    s.units["party" .. i] = { name = name, realm = realm, classID = 5, guid = "Player-1-0" .. i }
  end
  s.env.IsInGroup = function(kind) return kind ~= s.env.LE_PARTY_CATEGORY_INSTANCE end
  s.env.UnitIsGroupLeader = function(unit) return unit == "player" end
  s:event("GROUP_ROSTER_UPDATE")
  return s, s.ns.Core
end

for _, client in ipairs({ "retail", "cata", "forever" }) do
  t.test(client .. " a shared first name cannot change the first party member", function()
    local s, C = party(client)
    s.units.target = s.units.party1
    s:command("healer Luna")
    s:command("icon Luna tank")
    assert(not C.HealerTag(C.CanonUnit("party1")), "first teammate was marked")
    assert(not next(C.TeamIconMarks()), "first teammate got the icon")
    s:assertHealthy()
  end)
end

t.finish("Teammate names: " .. t.tests .. " tests, " .. t.failures .. " failures")
