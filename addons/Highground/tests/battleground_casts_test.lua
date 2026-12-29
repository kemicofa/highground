-- Run from addons/Highground with luajit tests/battleground_casts_test.lua.
local t = dofile("../../tools/harness.lua")("battleground casts")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("a malformed duration cannot turn an ordinary spell into a capture", function()
  local sim = new("cata", { capSpells = {
    [21651] = { own = true, name = "Opening", secs = 7 },
    [403] = { own = true, name = "Lightning Bolt", secs = "unknown" },
  } })
  local C = sim.ns.Core
  t.equal(C.CaptureSeconds(403), nil, "invalid cast discarded")
  t.equal(C.IsCaptureCast(403, "Lightning Bolt"), false, "combat spell stays a combat spell")
  t.equal(C.CaptureSeconds(21651), 7, "the other learned cast survives")
  sim:command("cap why")
  sim:assertHealthy()
end)

t.finish("Battleground casts: " .. t.tests .. " tests")
