local t = dofile("../../tools/harness.lua")("death credit")
local H = dofile("tests/bounties/suggestions/fixture.lua")

for _, build in ipairs({ 40402, 120100, 16001 }) do
  t.test(build .. " a refused timer cannot lose or duplicate player death credit", function()
    local s = H.new("Alice", { client = build == 40402 and "cata" or "retail", build = build })
    s.env.C_Timer.After = function() return false end
    s.env.C_Timer.NewTimer = nil
    H.death(s, "Rival Scout-Realm")
    t.equal(#s.ns.Bounty.Suggestions.Data().events, 1, "one death shared by the consumers")
    s:assertHealthy()
  end)
end

t.finish("Death credit: " .. t.tests .. " scenarios")
