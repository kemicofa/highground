local t = dofile("../../tools/harness.lua")("macro rank text")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function Forever()
  return new("retail", {}, function(_, env)
    env.GetBuildInfo = function() return "1.60.1", "70532", "Oct 22 2026", 16001 end
  end)
end

local function Upgrade(name, rank)
  if name == "Frostbolt" and rank == 1 then return 3 end
end

t.test("only spell actions and tooltip targets change in a mixed macro", function()
  local s = Forever()
  local keep = "/say Frostbolt(Rank 1)\n/run print('keep;Frostbolt(Rank 1)')\n#note Frostbolt(Rank 1)"
  local body = "#showtooltip Frostbolt(Rank 1)\n/cast Frostbolt(Rank 1)\n" .. keep
  local result, changed = s.ns.Macros.Ranks.Rewrite(body, Upgrade)
  t.equal(result, "#showtooltip Frostbolt(Rank 3)\n/cast Frostbolt(Rank 3)\n" .. keep, "literal text preserved")
  t.equal(changed, 2, "only spell references counted")
  s:assertHealthy()
end)

t.finish("Macro rank text: " .. t.tests .. " scenarios")
