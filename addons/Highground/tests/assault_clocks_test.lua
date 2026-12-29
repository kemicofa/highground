-- Run from addons/Highground with luajit tests/assault_clocks_test.lua.
local t = dofile("../../tools/harness.lua")("capture clocks")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function match(client)
  local s = new(client, {}, function(sim) sim.blitz = false end)
  s:enemy("Enemy")
  s:join(client == "forever" and 1461 or 93, 529, "Arathi Basin")
  return s, s.ns.Timers
end

local function announce(s)
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "Enemy has assaulted the Stables!")
  return s.now
end

for _, client in ipairs({ "forever", "cata", "retail" }) do
  t.test(client .. " a defense ends the previous announcement", function()
    local s, T = match(client)
    s:poi(38)
    local first = announce(s)
    s:advance(0.3); s:poi(39)
    local n = T.nodes.Stables
    t.close(n.capStart, first, "first icon uses its announcement")
    s:advance(2); s:poi(38)
    s:advance(5); s:poi(39)
    t.close(n.capStart, s.now, "a second assault starts fresh")
    s:assertHealthy()
  end)

  t.test(client .. " the first scan can use a witnessed assault", function()
    local s, T = match(client)
    local at = announce(s)
    s:advance(0.4); s:poi(39)
    t.close(T.nodes.Stables.capEnd, at + T.CapTime(), "chat established the start")
    s:assertHealthy()
  end)

  t.test(client .. " a metadata update cannot date an existing assault", function()
    local s, T = match(client)
    s:poi(39)
    local n = T.nodes.Stables
    t.equal(n.capEnd, nil, "joined during an assault")
    s:advance(1); s.pois[1].factionID = 1; s:event("AREA_POIS_UPDATED")
    t.equal(n.capEnd, nil, "same contested state")
    s:assertHealthy()
  end)
end

t.finish("Capture clocks: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
