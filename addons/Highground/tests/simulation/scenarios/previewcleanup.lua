local test, new, equal = ...

test("stop all restores the lock and frameless setting of size previews", function()
  local sim = new("retail", { locked = true, style = { frameless = true } })
  local CS, C = sim.ns.CharacterSettings, sim.ns.Core
  for _, scope in ipairs({ "bg10", "world", "bg40" }) do
    assert(CS.Select(scope) and CS.TogglePreview())
    assert(CS.Previewing() and not C.db.locked and not C.StyleDB().frameless)
    sim:command("test stop")
    assert(not CS.Previewing() and not sim.ns.PreviewTests.AnyActive())
    equal(C.db.locked, true, "saved lock restored")
    equal(C.StyleDB().frameless, true, "saved style restored")
    sim:assertHealthy()
  end
  assert(CS.TogglePreview())
  sim:command("bg test stop")
  assert(not CS.Previewing() and C.db.locked and C.StyleDB().frameless)
  sim:assertHealthy()
end)

local function Client(key)
  return new(key == "forever" and "retail" or key, {}, function(s, env)
    if key == "forever" then
      env.GetBuildInfo = function() return "1.60.1", "70532", "Oct 22 2026", 16001 end
      env.loadstring_untainted, s.secureSnippets = nil, false
    end
  end)
end

for _, client in ipairs({ "cata", "retail", "forever" }) do
  test(client .. " individual samples cannot displace live markers, enemies, or arena rows", function()
    local s = Client(client)
    local P, C = s.ns.PreviewTests, s.ns.Core
    local function Samples()
      for _, def in ipairs(s.ns.CommandCatalog.previews) do
        if not def.kind and def.cmd ~= "bg test" then s:command(def.cmd) end
      end
    end
    local function Stopped()
      assert(not P.AnyActive() and not C.burstTest and not C.sniperTest.on)
      assert(not s.ns.Nearby.test and not s.ns.Nearby.preview and not s.ns.Intel.testPins)
      assert(not s.ns.Bounty.Preview.testing and not s.ns.Bounty.Preview.state)
      s:assertHealthy()
    end
    Samples()
    assert(s.ns.Intel.testPins and s.ns.Nearby.preview and s.ns.Bounty.Preview.testing)
    equal(not not C.burstTest, client == "cata", "the burst sample follows its client gate")
    s:setCombat(true); Stopped()
    Samples(); s:command("bounty test board"); Stopped()
    s:setCombat(false); Samples()
    s:enemy("Live"); s:join()
    Stopped()
    local enemy = assert(s:entry("Live"))
    local burned = enemy.burnedAt
    Samples(); s:command("go"); Stopped()
    equal(s:entry("Live"), enemy, "live data stays in place")
    equal(enemy.burnedAt, burned, "a preview action cannot rewrite a live defensive")
    s:leave(); Samples()
    s.inArena = true; s:event("ZONE_CHANGED_NEW_AREA"); Stopped()
    Samples(); Stopped()
    s:leave(); Samples(); s:event("PLAYER_LOGOUT"); Stopped()
  end)
end

test("stopping the last grouped sample retires the group before a fresh start", function()
  local fixture = dofile("tests/modules/fixture.lua")
  local s = new("retail", {}, fixture.configure({ battlegrounds = true, bounties = true, arena = true }))
  local P = s.ns.PreviewTests
  s:command("test")
  assert(s.ns.Nearby.preview and P.AllActive())
  s:command("nearby test")
  s:command("nearby test")
  assert(s.ns.Nearby.preview and not P.AllActive(), "this sample belongs to Nearby")
  s:command("test")
  assert(P.AllActive() and s.ns.Nearby.preview, "shared start keeps the individual sample")
  s:command("test")
  assert(not P.AnyActive())
  s:assertHealthy()
end)

test("standalone windows close with samples while the real tools stay open", function()
  local s = Client("cata")
  local W, H, A = s.ns.TeamIcons, s.ns.TeamHealers, s.ns.WorldActivity
  for _, pair in ipairs({ { "icons", W.IsSample }, { "healers", H.IsSample }, { "activity", A.PreviewShown } }) do
    local command, active = pair[1] .. " test", pair[2]
    s:command(command); assert(active() and s.ns.PreviewTests.AnyActive())
    s:command("test stop"); assert(not active())
    s:command(command); s:setCombat(true); assert(not active())
    s:command(command); assert(not active()); s:setCombat(false)
  end
  s:command("healers"); s:command("test stop")
  assert(H.win:IsShown() and not H.IsSample())
  s:assertHealthy()
end)

test("separately started samples hand off to placement and the guide", function()
  local s = Client("retail")
  s:command("intel test"); assert(s.ns.Intel.testPins)
  assert(s.ns.Setup.BeginPlacement(false, "bg"))
  assert(not s.ns.Intel.testPins)
  s:command("intel test"); assert(not s.ns.Intel.testPins)
  s.ns.Setup.EndPlacement(false)
  s:command("nearby test"); assert(s.ns.Nearby.preview)
  s:command("guide enemies")
  assert(s.ns.Onboarding.exploring and not s.ns.Nearby.preview)
  s:command("nearby test"); assert(not s.ns.Nearby.preview)
  s:command("test stop"); assert(not s.ns.PreviewTests.AnyActive())
  s:assertHealthy()
end)
