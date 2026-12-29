-- Run from addons/Highground with luajit tests/native_settings_test.lua.
local t = dofile("../../tools/harness.lua")("native settings")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("a late Blizzard panel gets its profiles page back before opening", function()
  local sim = new("forever", {}, function(_, env)
    env.Settings = {
      RegisterCanvasLayoutCategory = function() return { GetID = function() return 7 end } end,
      RegisterCanvasLayoutSubcategory = function() return { GetID = function() return 8 end } end,
      RegisterAddOnCategory = function() end,
      OpenToCategory = function(id)
        t.equal(id, 7, "root category")
        env.SettingsPanel:Show()
      end,
    }
  end)
  local hub, options = sim.ns.Hub, sim.ns.Options
  local original = options.panel:GetParent()
  sim:command("config profiles")
  t.equal(options.panel:GetParent(), hub.content, "borrowed by Highground")
  sim.env.SettingsPanel = sim.env.CreateFrame("Frame", nil, sim.env.UIParent)
  sim.env.SettingsPanel:Hide()
  sim:command("config blizzard")
  assert(sim.env.SettingsPanel:IsShown(), "game settings opened")
  t.equal(options.panel:GetParent(), original, "returned to the game")
  assert(not hub.win:IsShown())
  sim:assertHealthy()
end)

local function native(sim, env)
  env.InterfaceOptions_AddCategory, env.InterfaceOptionsFrame_OpenToCategory = nil, nil
  local panel = env.CreateFrame("Frame", nil, env.UIParent)
  panel:Hide()
  env.SettingsPanel = panel
  function panel:Close(skip)
    sim.close = (sim.close or 0) + 1
    sim.skip = skip
    if not self:HasUnappliedSettings() then self:Hide() end
  end
  function panel:HasUnappliedSettings() return sim.unapplied end
  local list = {}
  sim.registered = list
  local function add(frame, name)
    local c = { id = #list + 1, frame = frame, name = name }
    function c:GetID() return self.id end
    function c:SetName(text) self.name = text end
    list[c.id] = c
    return c
  end
  env.Settings = {
    RegisterCanvasLayoutCategory = add,
    RegisterCanvasLayoutSubcategory = function(parent, ...) assert(parent == list[1]); return add(...) end,
    RegisterAddOnCategory = function(root) sim.root = root end,
    OpenToCategory = function(id)
      sim.request = id
      if sim.reject then return false end
      panel:Show()
      if sim.selected then sim.selected:Hide() end
      local f = list[id].frame
      f:SetParent(panel)
      f:Show()
      sim.selected = f
    end,
  }
end

local function click(button)
  assert(button:IsVisible() and button:IsEnabled(), "visible action")
  button:Click()
end

local function fromHelp(s)
  s:command("config tools")
  for _, row in ipairs(s.ns.Options.byKey.tools.commandRows) do
    if row.definition.id == "config blizzard" then return click(row.button) end
  end
  error("missing config blizzard action")
end

local function fallback(s, key)
  local hub = s.ns.Hub
  assert(hub.win and hub.win:IsVisible())
  t.equal(hub.current, key, "same settings in Highground")
  assert((s.messages[#s.messages] or ""):find(s.ns.Locale:Get("settings.native.unavailable"), 1, true))
  s:assertHealthy()
end

for _, client in ipairs({ "forever", "cata", "retail" }) do
  t.test(client .. " command button and open Highground share the same page", function()
    local s = new(client, {}, native)
    local o, h, panel = s.ns.Options, s.ns.Hub, s.env.SettingsPanel
    fromHelp(s)
    t.equal(s.request, s.root.id)
    assert(o.panel:IsVisible() and not h.win:IsShown())
    click(o.openHub)
    assert(s.skip and not panel:IsShown() and h.win:IsVisible())
    s:command("config profiles")
    t.equal(o.panel:GetParent(), h.content)
    assert(not o.openHub:IsShown())
    panel:Show() -- external menu
    assert(not h.win:IsShown())
    t.equal(o.panel:GetParent(), panel)
    s:command("options blizzard")
    assert(o.openHub:IsVisible())
    t.equal(#s.registered, #o.pages + 1)
    t.equal(#panel.hooks.OnShow, 1)
    s:assertHealthy()
  end)

  t.test(client .. " old settings works with incomplete newer APIs", function()
    local calls, registrations = {}, {}
    local s = new(client, {}, function(_, e)
      e.Settings = { RegisterCanvasLayoutCategory = function() return {} end }
      e.InterfaceOptions_AddCategory = function(f) registrations[#registrations + 1] = f end
      e.InterfaceOptionsFrame_OpenToCategory = function(f)
        calls[#calls + 1] = f
        e.InterfaceOptionsFrame:Show()
        f:SetParent(e.InterfaceOptionsFrame)
        f:Show()
      end
      e.HideUIPanel = function(frame) frame:Hide() end
    end)
    local o, h, env = s.ns.Options, s.ns.Hub, s.env
    env.InterfaceOptionsFrame = env.CreateFrame("Frame", nil, env.UIParent)
    env.InterfaceOptionsFrame:Hide()
    s:command("config profiles")
    s:command("config blizzard")
    assert(not h.win:IsShown() and env.InterfaceOptionsFrame:IsVisible())
    t.equal(calls[1], o.panel)
    t.equal(calls[2], o.panel)
    click(o.openHub)
    assert(not env.InterfaceOptionsFrame:IsShown() and h.win:IsVisible())
    o.OpenPage("bounty")
    t.equal(calls[3], o.byKey.bounty.frame)
    t.equal(calls[4], o.byKey.bounty.frame)
    t.equal(#registrations, #o.pages + 1)
    t.equal(o.byKey.bounty.frame.parent, env.InterfaceOptionsFrame)
    s:assertHealthy()
  end)
end

t.test("unsaved native changes cannot be bypassed by the button or slash commands", function()
  local s = new("retail", {}, native)
  local h, o = s.ns.Hub, s.ns.Options
  fromHelp(s)
  s.unapplied = true
  click(o.openHub)
  assert(s.skip and o.panel:IsVisible() and not h.win:IsVisible())
  s:command("config profiles")
  assert(o.panel:IsVisible() and not h.win:IsVisible())
  s.request = nil
  s:command("config blizzard")
  t.equal(s.request, nil)
  t.equal(s.close, 3)
  s.unapplied = false
  s:command("config profiles")
  assert(not s.env.SettingsPanel:IsShown() and h.win:IsVisible())
  t.equal(o.panel:GetParent(), h.content)
  s:assertHealthy()
end)

t.test("distinct keys survive duplicate page translations and a read-only category", function()
  local s = new("forever", {}, native)
  local o, n = s.ns.Options, s.ns
  local page, other = o.byKey.bounty, o.pages[1]
  assert(other ~= page)
  other.category.SetName = function() error("read only") end
  assert(n.Localization.SetPreference("frFR"))
  t.equal(page.category.name, page.name)
  other.name = page.name
  o.OpenPage("bounty")
  t.equal(s.request, page.category.id)
  n.Hub.Open("bounty")
  t.equal(page.frame:GetParent(), n.Hub.content)
  assert(not s.env.SettingsPanel:IsShown())
  o.OpenPage("unknown")
  t.equal(s.request, s.root.id)
  s:assertHealthy()
end)

t.test("absent or invalid registration recovers after the settings addon loads", function()
  local children = 0
  local s = new("forever", {}, function(_, e)
    e.InterfaceOptions_AddCategory, e.InterfaceOptionsFrame_OpenToCategory = nil, nil
    e.Settings = {
      RegisterCanvasLayoutCategory = function() return nil end,
      RegisterCanvasLayoutSubcategory = function() children = children + 1 end,
      RegisterAddOnCategory = function() error("missing root") end,
    }
  end)
  fromHelp(s)
  fallback(s, "profiles")
  t.equal(children, 0)
  native(s, s.env)
  s:event("ADDON_LOADED", "Blizzard_Settings")
  t.equal(#s.registered, #s.ns.Options.pages + 1)
  s.env.SettingsPanel:Show()
  assert(not s.ns.Hub.win:IsVisible())
  s:command("config blizzard")
  assert(s.ns.Options.panel:IsVisible())
  s:assertHealthy()
end)

t.test("a failed subpage cannot break startup or block the next registration", function()
  local s = new("cata", {}, function(sim, e)
    native(sim, e)
    local add, first = e.Settings.RegisterCanvasLayoutSubcategory, true
    e.Settings.RegisterCanvasLayoutSubcategory = function(...)
      if first then first = false; error("unsupported") end
      return add(...)
    end
  end)
  local o = s.ns.Options
  o.OpenPage(o.pages[1].key)
  fallback(s, o.pages[1].key)
  o.OpenPage(o.pages[2].key)
  t.equal(s.request, o.pages[2].category.id)
  assert(s.selected:IsVisible())
  s:assertHealthy()
end)

t.test("a refusal retries registration without duplicating successful categories", function()
  local s = new("retail", {}, function(sim, e)
    native(sim, e)
    e.Settings.RegisterAddOnCategory = function() error("not ready") end
  end)
  s:command("config blizzard")
  fallback(s, "profiles")
  s.env.Settings.RegisterAddOnCategory = function() end
  s:command("config blizzard")
  assert(s.ns.Options.openHub:IsVisible())
  t.equal(#s.registered, #s.ns.Options.pages + 1)
  s:assertHealthy()
end)

t.test("missing, restricted and rejected open requests show the equivalent settings", function()
  local s = new("forever", { locale = "deDE" }, native)
  local o = s.ns.Options
  s.reject = true
  fromHelp(s)
  fallback(s, "profiles")
  s.reject = false
  for _, id in ipairs({ false, "", 0/0, { secret = true } }) do
    o.byKey.nearby.category.id = id
    s.request = nil
    o.OpenPage("nearby")
    fallback(s, "nearby")
    t.equal(s.request, nil)
  end
  s.env.Settings.OpenToCategory = function() error("blocked") end
  s:command("config blizzard")
  fallback(s, "profiles")
  s.env.Settings = nil
  o.OpenPage("bounty")
  fallback(s, "bounty")
end)

t.test("disabled modules go to their overview without building the native settings page", function()
  local s = new("forever", {}, function(sim, env)
    dofile("tests/modules/fixture.lua").configure({ nearby = true })(sim, env)
    native(sim, env)
  end)
  local o, h = s.ns.Options, s.ns.Hub
  o.OpenPage("nearby")
  assert(o.byKey.nearby.build and not s.env.SettingsPanel:IsShown())
  assert(h.win:IsVisible())
  t.equal(h.current, "module-nearby")
  s:assertHealthy()
end)

t.test("a different addon's native page is left alone on ordinary navigation", function()
  local s = new("cata", {}, native)
  s.env.SettingsPanel:Show()
  s:command("config profiles")
  assert(s.env.SettingsPanel:IsShown() and s.ns.Hub.win:IsVisible())
  t.equal(s.close, nil)
  s:assertHealthy()
end)

t.test("absent or failing legacy APIs leave Profiles available", function()
  local s = new("cata", {}, function(_, env)
    env.InterfaceOptions_AddCategory = function() return false end
  end)
  s:command("config blizzard")
  fallback(s, "profiles")
  local count = 0
  s.env.InterfaceOptions_AddCategory = function() count = count + 1 end
  s.env.InterfaceOptionsFrame_OpenToCategory = function() error("unavailable") end
  s:command("config blizzard")
  fallback(s, "profiles")
  s.env.InterfaceOptionsFrame_OpenToCategory = nil
  fromHelp(s)
  fallback(s, "profiles")
  t.equal(count, #s.ns.Options.pages + 1)
end)

t.finish("Native settings: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
