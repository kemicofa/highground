local t = dofile("../../tools/harness.lua")("guide timers")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function Fresh(build, timers)
  return new(build == 40402 and "cata" or "retail", nil, function(_, env)
    env.GetBuildInfo = function() return "x", "1", "Dec 29 2026", build end
    if timers == "absent" then env.C_Timer = nil end
    if timers == "refused" then
      env.C_Timer.After = function() return false end
      env.C_Timer.NewTimer = env.C_Timer.After
    end
  end)
end

for _, build in ipairs({ 40402, 120100, 16001 }) do
  for _, mode in ipairs({ "native", "refused", "absent" }) do
    t.test(build .. " " .. mode .. " waits for the busy tool to close, then offers the guide once", function()
      local sim = Fresh(build, mode)
      local H, O, C = sim.ns.Hub, sim.ns.Onboarding, sim.ns.Community
      H.Open("home")
      sim:advance(3)
      assert(H.win:IsVisible() and O.State().pending)
      H.win:Hide()
      sim:advance(2.1)
      if build == 16001 then
        assert(C.win and C.win:IsVisible() and O.State().pending, "Forever invitation comes first")
        C.win.later:Click()
        sim:advance(2.1)
      end
      assert(O.win and O.win:IsVisible(), "unseen guide is still offered")
      O.win.later:Click()
      sim:advance(3)
      assert(not O.win:IsVisible() and not O.State().pending, "no repeat after dismissal")
      sim:assertHealthy()
    end)
  end
end

t.finish("Guide timers: " .. t.tests .. " scenarios")
