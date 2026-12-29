-- Run from addons/Highground with luajit tests/module_switches_test.lua.
local t = dofile("../../tools/harness.lua")("module switches")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local F = dofile("tests/modules/fixture.lua")

t.test("missing enable support must never dispatch the opposite change", function()
  for _, legacy in ipairs({ false, true }) do
    local s = new("retail", nil, F.configure({ nearby = true }, legacy))
    local api = legacy and s.env or s.env.C_AddOns
    api.EnableAddOn = nil
    local ok, problem = s.ns.Modules.SetEnabled("nearby", true)
    assert(not ok and problem, "report unavailable controls")
    t.equal(#s.moduleWrites, 0, "no native writes")
    s:assertHealthy()
  end
end)

local function native(legacy, configure)
  return new(legacy and "cata" or "retail", nil, function(s, env)
    F.configure(nil, legacy)(s, env)
    if configure then configure(s, env, legacy and env or env.C_AddOns) end
  end)
end

t.test("missing, restricted and aggregate states never produce a pending change or native write", function()
  for _, legacy in ipairs({ false, true }) do
    for _, bad in ipairs({ "nil", "error", "secret", "partial", "nonsense" }) do
      local s = native(legacy, function(_, _, api)
        local before = api.GetAddOnEnableState
        api.GetAddOnEnableState = function(first, second)
          if (legacy and second or first) ~= "HighgroundModuleMacros" then return before(first, second) end
          if bad == "secret" then return { secret = true } end
          if bad == "error" then error("client not ready") end
          if bad == "partial" then return 1 end
          if bad == "nonsense" then return "2" end
        end
      end)
      local M = s.ns.Modules
      t.equal(M.Selected("macros"), nil, "indeterminate native value")
      assert(M.Active("nearby") and not M.Active("macros"), "only the unknown module stays off")
      assert(not M.Pending("macros") and not M.SetEnabled("macros", true), "no blind changes")
      s:command("guide")
      local card = s.ns.Onboarding.win.cards.macros
      assert(not card.addon:IsEnabled(), "guide protects an unreadable switch")
      assert(not card.addonStatus:GetText():find("Install", 1, true), "installed but unreadable")
      s.ns.Hub.Open("module-macros")
      local row = s.ns.Hub.activeFrame.rows[1]
      assert(not row:IsEnabled() and row.status:GetText() == card.addonStatus:GetText(), "both hosts agree")
      t.equal(#s.moduleWrites, 0, "no native writes")
      s:assertHealthy()
    end
  end
end)

t.test("the current player must be readable before querying or changing a module", function()
  for _, legacy in ipairs({ false, true }) do
    local s = native(legacy)
    local M, env = s.ns.Modules, s.env
    local api = legacy and env or env.C_AddOns
    local calls = 0
    api.GetAddOnEnableState = function() calls = calls + 1; return 2 end
    for _, bad in ipairs({ "", "0", " ", { secret = true }, env.UNKNOWNOBJECT }) do
      env.UnitName, env.UnitGUID = function() return bad end, function() return bad end
      t.equal(M.Selected("nearby"), nil, "no selection when identity is unavailable")
      assert(not M.SetEnabled("nearby", false))
    end
    env.UnitGUID, env.UnitName = function() error("late") end, function() error("late") end
    assert(not M.SetEnabled("nearby", false))
    t.equal(calls, 0, "never query all characters")
    t.equal(#s.moduleWrites, 0, "never write for all characters")
    s:assertHealthy()
  end
end)

t.test("one character identity per switch and full Forever names as the GUID fallback", function()
  for _, legacy in ipairs({ false, true }) do
    local s = new("forever", nil, F.configure(nil, legacy))
    s.regionalNames, s.units.player.name = true, "Tala Silver"
    s.units.player.guid = { secret = true }
    assert(s.ns.Modules.SetEnabled("bounties", false))
    t.equal(s.moduleWrites[1].character, "Tala Silver", "use the surname, omit the realm")
    assert(s.ns.Modules.SetEnabled("bounties", false))
    t.equal(#s.moduleWrites, 1, "same request makes no extra changes")
    assert(not s.ns.Modules.SetEnabled("bounties", "off"), "reject non-boolean choices")
    s:assertHealthy()
  end
end)

t.test("refused, failed and unverifiable operations leave the client state visible", function()
  for _, legacy in ipairs({ false, true }) do
    local s = native(legacy)
    local api = legacy and s.env or s.env.C_AddOns
    local M, H = s.ns.Modules, s.ns.Hub
    local change, get = api.DisableAddOn, api.GetAddOnEnableState
    local saves = 0
    api.SaveAddOns = function() saves = saves + 1 end
    for _, broken in ipairs({ function() error("no") end, function() return false end, function() end }) do
      api.DisableAddOn = broken
      local ok, problem = M.SetEnabled("nearby", false)
      assert(not ok and problem and M.Selected("nearby") and not M.Pending(), "failed change is visible")
    end
    t.equal(saves, 0, "never save a refused request")
    api.DisableAddOn = function(...)
      change(...)
      api.GetAddOnEnableState = function() return nil end
    end
    assert(not M.SetEnabled("nearby", false), "unreadable result cannot report success")
    t.equal(saves, 0, "no unverified saves")
    api.GetAddOnEnableState = get
    assert(M.Pending("nearby"), "later reads reflect the actual setting")
    api.DisableAddOn = change
    api.SaveAddOns = function() error("not saved") end
    assert(not M.SetEnabled("macros", false) and M.Pending("macros"), "report the failed save and show current state")
    s.env.ReloadUI = function() error("reload rejected") end
    H.Open("module-nearby")
    assert(not H.Reload() and not s.ns.Core.db.hubReopen, "clear stale return destination")
    s.env.ReloadUI = function() return false end
    assert(not H.Reload() and not s.ns.Core.db.hubReopen)
    t.equal(#s.moduleWrites, 2, "one change per accepted request")
    s:assertHealthy()
  end
end)

t.test("each layout reads each module once and uses that selection for its controls", function()
  local s = native(false)
  local H, api, n = s.ns.Hub, s.env.C_AddOns, #s.ns.Modules.list
  H.Open("addons")
  local count, get = 0, api.GetAddOnEnableState
  api.GetAddOnEnableState = function(...) count = count + 1; return get(...) end
  H.activeFrame:Refresh()
  t.equal(count, n, "directory queries")
  H.Open("module-macros")
  count = 0
  H.activeFrame.Refresh()
  t.equal(count, n, "overview queries")
  api.GetAddOnEnableState = function() error("name not ready") end
  H.activeFrame.Refresh()
  assert(not H.activeFrame.rows[1]:IsEnabled() and not H.activeFrame.reload:IsShown(), "no invented changes")
  api.GetAddOnEnableState = get
  H.activeFrame.Refresh()
  assert(H.activeFrame.rows[1]:IsEnabled() and H.activeFrame.rows[1]:GetChecked(), "later reads recover")
  s:assertHealthy()
end)

t.test("installed modules remain recognizable when the existence query is unavailable", function()
  for _, value in ipairs({ function() error("early") end, function() return { secret = true } end }) do
    local s = native(false, function(_, _, api) api.DoesAddOnExist = value end)
    local M = s.ns.Modules
    assert(M.Installed("nearby") and M.Selected("nearby"), "recognize the bundled marker")
    assert(#M.StandaloneAddons() == 0, "no bogus standalone warning")
    s:assertHealthy()
  end
end)

t.test("module pages and directory resize and translate after a save failure", function()
  local s = native(false)
  local ns, api = s.ns, s.env.C_AddOns
  local H, M, L = ns.Hub, ns.Modules, ns.Locale
  api.SaveAddOns = function() return false end
  H.Open("addons")
  local w = H.activeFrame
  w.cards.nearby.addon:Click()
  assert(w.reload:IsShown() and not w.cards.nearby.addon:GetChecked())
  ns.Core.SetFontScale(1.5)
  ns.Localization.SetPreference("deDE")
  t.equal(w.status:GetText(), L:Get("modules.save_failed"), "translated directory error")
  t.equal(w.cards.nearby.enable.label:GetText(), "Panel anzeigen", "translated panel switch")
  H.Open("module-battlegrounds")
  local p = H.activeFrame
  p.rows[1]:Click()
  assert(p.header.title:GetUnboundedStringWidth() <= p.header.title:GetWidth() + 1, "full module title")
  assert(p.reload.label:GetUnboundedStringWidth() + 10 <= p.reload:GetWidth(), "reload label fits")
  ns.Localization.SetPreference("frFR")
  t.equal(p.rows[1].desc:GetText(), M.byKey.battlegrounds.description, "translated description")
  t.equal(p.actions[1]:GetText(), L:Get("highground.hub.settings.c7f73b"), "translated action")
  t.equal(p.status:GetText(), L:Get("modules.save_failed"), "translated page error")
  assert(p.status:GetStringHeight() <= p.status:GetHeight() + 1, "full error text")
  for _, b in ipairs(p.actions) do assert(b.label:GetUnboundedStringWidth() + 10 <= b:GetWidth(), "action label fits") end
  t.equal(s.reloads, nil, "no automatic reload after a failure")
  s:assertHealthy()
end)

t.test("partial API families preserve per-character argument order and verify the same identity", function()
  local s = native(false)
  local env, M = s.env, s.ns.Modules
  local api = env.C_AddOns
  env.DisableAddOn, api.DisableAddOn = api.DisableAddOn, nil
  s.units.player.guid = "Player-1-Me"
  assert(M.SetEnabled("bounties", false))
  t.equal(s.moduleWrites[1].character, "Me", "legacy writer uses a name even with a modern reader")
  s.units.player.guid = "Player-1-Other"
  local enable, saves = api.EnableAddOn, 0
  api.EnableAddOn = function(...)
    enable(...)
    s.units.player.guid = nil
  end
  api.SaveAddOns = function() saves = saves + 1 end
  assert(not M.SetEnabled("bounties", true), "cannot verify a different identity")
  t.equal(s.moduleWrites[2].character, "Player-1-Other", "the modern writer takes the selected GUID")
  t.equal(saves, 0, "no unconditional save")
  s:assertHealthy()
end)

t.test("legacy state and mutation use the same name when the client goes quiet", function()
  local s = native(true)
  local calls = 0
  s.env.UnitName = function()
    calls = calls + 1
    if calls == 1 then return "River" end
  end
  assert(not s.ns.Modules.SetEnabled("macros", false), "failed readback is not a confirmed change")
  t.equal(#s.moduleWrites, 1, "one request for the readable identity")
  t.equal(s.moduleWrites[1].character, "River", "same identity as the query")
  s:assertHealthy()
end)

t.finish("Module switches: " .. t.tests .. " tests")
