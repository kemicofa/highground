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

t.test("a hidden interface, active sample and placement defer the first guide without stealing focus", function()
  local sim = Fresh(120100, "refused")
  local n, parent = sim.ns, sim.env.UIParent
  local O = n.Onboarding
  parent:Hide(); sim:advance(3)
  assert(not O.win and O.State().pending)
  parent:Show(); sim:advance(1)
  sim:command("test")
  sim:advance(3)
  assert(n.PreviewTests.AllActive() and not O.win)
  sim:command("guide stop")
  assert(n.PreviewTests.AllActive() and not O.win and O.State().pending, "stop leaves unrelated previews alone")
  sim:command("test stop")
  assert(n.Setup.BeginPlacement(false, "bg"))
  sim:advance(3)
  assert(n.Setup.placement and O.State().pending and not O.win)
  n.Setup.EndPlacement(false)
  sim:advance(1)
  assert(not O.win)
  sim:advance(1.2)
  assert(O.win:IsVisible())
  sim:command("checklist stop")
  assert(not O.win:IsVisible() and O.State().dismissed)
  sim:assertHealthy()
end)

for _, mode in ipairs({ "absent", "refused" }) do
  t.test(mode .. " timers support guide actions, refresh, cancellation and resuming", function()
    local sim = Fresh(16001, mode)
    local n, O, H = sim.ns, sim.ns.Onboarding, sim.ns.Hub
    local C = O.Coach
    local sent, roster = #sim.sent, n.Peers.Roster.requests
    sim:command("guide users")
    local w = H.users
    w.refresh:Click()
    sim:advance(0.7)
    t.equal(w.sample.data.total, 3, "a sample member left")
    w.refresh:Click()
    sim:advance(0.3)
    C.win.replay:Click()
    w.refresh:Click()
    sim:advance(0.4)
    assert(w.sampleRefresh and w.sample.data.total == 4, "early completion discarded")
    sim:command("guide stop")
    sim:advance(0.6)
    assert(not C.running and not w.sample and not w.sampleRefresh and not O.win:IsVisible())
    t.equal(n.Peers.Roster.requests, roster, "no live refresh")
    sim:command("guide reputation")
    local r = C.ReputationSample
    local f = r.provider.UI.window
    C.win.next:Click(); C.win.next:Click()
    assert(C.pendingAction)
    sim:advance(0.3)
    sim:command("checklist stop")
    sim:advance(0.4)
    assert(not C.running and not r.data and not C.pendingAction, "cancel before activation")
    sim:command("guide reputation")
    C.win.next:Click(); C.win.next:Click()
    sim:advance(0.65)
    t.equal(C.steps[C.index].id, "participation", "one activation after resuming")
    for i, step in ipairs(C.steps) do if step.id == "pause" then C.Go(i); break end end
    f.sync:Click()
    sim:advance(0.9)
    t.equal(f.updateCheck.state, "succeeded", "completed practice update")
    f.sync:Click()
    local attempt = f.updateCheck.current
    C.win.close:Click()
    sim:advance(1)
    assert(not C.running and not r.data and not attempt.request.completed)
    t.equal(attempt.state, "cancelled", "sample request retired before disposing of the provider")
    sim:command("guide reputation")
    assert(f.sync:IsEnabled() and not f.sync.busy)
    t.equal(C.steps[C.index].id, "pause", "progress retained without request state")
    sim:command("guide stop")
    t.equal(#sim.sent, sent, "no live sharing")
    sim:assertHealthy()
  end)
end

t.test("Forever sample identities keep both names and the ruleset when the realm is empty", function()
  for _, locale in ipairs({ "deDE", "koKR", "zhCN", "zhTW" }) do
    local sim = new("retail", { locale = locale }, function(_, env)
      env.GetBuildInfo = function() return "x", "1", "Dec 29 2026", 16001 end
      env.GetLocale = function() return locale end
      env.GetNormalizedRealmName = function() return "" end
      env.Enum.GameRule = { HardcoreRuleset = 1, RPRuleset = 2, PvPRuleset = 3 }
      env.C_GameRules = { IsGameRuleActive = function(rule) return rule == 3 end }
    end)
    local n = sim.ns
    sim:command("guide reputation")
    local target = n.Onboarding.Coach.ReputationSample.data.target
    assert(n.Reputation.ValidTarget(target) and target.name:find("%S%s+%S"))
    sim:command("guide stop")
    for _, key in ipairs({ "bounty_post", "bounty_hunt" }) do
      sim:command("guide " .. key)
      local name = n.Bounty.Preview.state.coachBounty.name
      assert(name:find("%S%s+%S+%-PvP$"), "full simulated player name and ruleset")
      t.equal(n.Core.DisplayName(name):find("-", 1, true), nil, "suffix stays private")
      sim:command("guide stop")
      assert(not n.Bounty.Preview.state)
    end
    sim:assertHealthy()
  end
end)

t.finish("Guide timers: " .. t.tests .. " scenarios")
