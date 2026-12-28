-- Exercise saved scale, options controls and combat deferral using real Core
-- functions and its event dispatcher. These fixtures do not render WoW frames.
local t = dofile("../../tools/harness.lua")()
local equal = t.close
local function client(saved)
  local s = { combat = false, controls = {}, timerScale = nil }
  local ns = { CLIENT = "cata" }
  dofile("../../tests/locale_fixture.lua")(ns)
  assert(loadfile("libs/config/Theme.lua"))("Highground", ns)
  assert(loadfile("libs/config/UI.lua"))("Highground", ns)
  assert(loadfile("libs/config/Client.lua"))("Highground", ns)
  assert(loadfile("libs/config/Options.lua"))("Highground", ns)
  for _, part in ipairs({ "Battlegrounds", "Nearby", "Bounties", "Arena", "Macros" }) do
    assert(loadfile("libs/config/catalog/" .. part .. ".lua"))("Highground", ns)
  end
  local noop = function() end
  local function frame(kind)
    local f = { kind = kind, scripts = {} }
    local methods = {
      SetText = function(self, text) self.text = tostring(text) end,
      GetText = function(self) return self.text end,
      GetStringWidth = function(self) return #(self.text or "") * 6 end,
      GetStringHeight = function() return 14 end,
      SetScript = function(self, event, fn) self.scripts[event] = fn end,
      SetSize = function(self, width, height) self.width, self.height = width, height end,
      GetWidth = function(self) return self.width or 84 end,
      GetHeight = function(self) return self.height or 24 end,
      SetHeight = function(self, height) self.height = height end,
      SetScale = function(self, scale)
        assert(not s.combat, "main panel must not resize in combat")
        self.scale = scale
      end,
      ClearFocus = function(self)
        if self.scripts.OnEditFocusLost then self.scripts.OnEditFocusLost(self) end
      end,
      CreateFontString = function() return frame("FontString") end,
      CreateTexture = function() return frame("Texture") end,
    }
    setmetatable(f, { __index = function(_, key)
      return methods[key] or (key:match("^%u") and noop)
    end })
    s.controls[#s.controls + 1] = f
    return f
  end
  local main, options = frame("Main"), frame("Options")
  local env = setmetatable({
    HighgroundDB = saved, ADDON = "Highground", IS_RETAIL = false, API_USED = {},
    CreateFrame = frame, InCombatLockdown = function() return s.combat end,
    BuildSpecLookup = noop, BuildKits = noop, RegisterOptions = noop,
    BuildCurve = noop, UpdateTargetButton = noop,
    specInfo = {}, profileCache = {}, wipe = function(t) for k in pairs(t) do t[k] = nil end end,
  }, { __index = _G })
  env._G = env
  ns.ProximityBonus = {}
  ns.Alerts = { categories = {}, Upgrade = function() return true end }
  ns.PvPEvents = { Listen = noop } -- match listeners register nothing here
  setfenv(assert(loadfile("core/Modules.lua")), env)("Highground", ns)
  for path in io.lines("Highground_Cata.toc") do
    if path:match("^libs/locale/") then setfenv(assert(loadfile(path)), env)("Highground", ns) end
  end
  setfenv(assert(loadfile("libs/core/Util.lua")), env)("Highground", ns)
  setfenv(assert(loadfile("libs/core/Text.lua")), env)("Highground", ns)
  setfenv(assert(loadfile("libs/core/Events.lua")), env)("Highground", ns)
  setfenv(assert(loadfile("libs/core/Saved.lua")), env)("Highground", ns)
  setfenv(assert(loadfile("libs/core/Router.lua")), env)("Highground", ns)
  setfenv(assert(loadfile("libs/core/RouterNavigation.lua")), env)("Highground", ns)
  setfenv(assert(loadfile("features/battlegrounds/core/State.lua")), env)("Highground", ns)
  setfenv(assert(loadfile("libs/core/Names.lua")), env)("Highground", ns)
  local core = ns.Core
  for key, value in pairs(env) do core[key] = value end
  core.frame, core.optionsPanel, core.THEME = main, options, ns.UIConfig
  core.Text = function() return frame("FontString") end
  core.SetFace = noop
  core.PlaceDockHead = noop -- placement is covered by the full-addon geometry scenarios
  core.OnFontScaleChange = noop
  core.ReducedMotion = function() return true end
  for _, path in ipairs({ "libs/ui/Theme.lua", "libs/ui/Motion.lua", "libs/ui/kit/Controls.lua", "libs/ui/kit/Feedback.lua", "libs/ui/kit/Effects.lua", "libs/ui/kit/Fields.lua", "libs/ui/kit/Layout.lua", "libs/ui/kit/Workspace.lua", "libs/ui/Locale.lua", "options/State.lua", "options/Controls.lua" }) do
    setfenv(assert(loadfile(path)), env)("Highground", ns)
  end
  ns.Options.Register = noop
  setfenv(assert(loadfile("libs/ui/kit/Dialog.lua")), env)("Highground", ns)
  for _, path in ipairs({ "features/battlegrounds/core/ScoreSettings.lua", "features/battlegrounds/core/Settings.lua", "features/battlegrounds/ui/Scale.lua", "options/AddonPages.lua", "options/General.lua", "features/battlegrounds/core/Migrations.lua", "features/battlegrounds/core/Events.lua" }) do
    setfenv(assert(loadfile(path)), env)("Highground", ns)
  end
  -- Core splits its events over several frames: deliver to each one.
  local function fire(...)
    for _, f in ipairs(s.controls) do
      if f.scripts and f.scripts.OnEvent then f.scripts.OnEvent(f, ...) end
    end
  end
  ns.TimersApplyScale = function()
    assert(not s.combat, "timer scale must not apply in combat")
    s.timerScale = env.HighgroundDB.scale
  end
  fire("ADDON_LOADED", "Highground")
  ns.Options.BuildPage("general") -- settings pages build on first open
  s.ns, s.main, s.db = ns, main, env.HighgroundDB
  function s:regen()
    self.combat = false
    fire("PLAYER_REGEN_ENABLED")
  end
  function s:control(kind, text)
    for _, f in ipairs(self.controls) do
      if f.kind == kind and (not text or f.text == text) then return f end
    end
    error("Missing control: " .. kind .. " " .. tostring(text))
  end
  return s
end

local fresh = client()
equal(fresh.db.scale, 0.8, "new installation uses the smaller default")
equal(fresh.main.scale, 0.8, "main frame applies its default on load")
equal(fresh.timerScale, 0.8, "timer panels receive the same scale")
local old = client({ scale = 1 })
equal(old.db.scale, 0.8, "previous default migrates to 80 percent")
equal(client({ scale = 0.65 }).db.scale, 0.65, "custom scale survives the upgrade")
old.ns.SetUIScale(1)
equal(client(old.db).db.scale, 1, "later choice of 100 percent survives reload")
local legacy = client({ points = { kit42292 = 0, trinketDown = 8 },
  profiles = { Saved = { points = { kit42292 = 14, trinketDown = 5 } } } })
equal(legacy.db.points.trinketDown, 0, "login migrates the effective trinket setting, including zero")
equal(legacy.db.points.kit42292, nil, "login removes the duplicate trinket key")
equal(legacy.db.profiles.Saved.points.trinketDown, 14, "login also normalizes saved profiles")
equal(legacy.db.profiles.Saved.points.kit42292, nil, "saved profiles cannot restore a hidden duplicate")

local plus = fresh:control("Button", "+")
plus.scripts.OnClick(plus)
equal(fresh.db.scale, 0.85, "plus adjusts scale in five-percent steps")
local minus = fresh:control("Button", "-")
minus.scripts.OnClick(minus)
equal(fresh.db.scale, 0.8, "minus restores the previous scale")
local box = fresh:control("EditBox")
box:SetText("65")
box.scripts.OnEnterPressed(box)
equal(fresh.main.scale, 0.65, "entered percentage resizes main panel")
equal(fresh.timerScale, 0.65, "entered percentage resizes auxiliary panels")
box:SetText("invalid")
box.scripts.OnEnterPressed(box)
equal(fresh.db.scale, 0.65, "invalid text does not alter saved scale")
equal(box:GetText(), "65%", "invalid text restores current percentage")
box:SetText("150")
box.scripts.OnEscapePressed(box)
equal(box:GetText(), "65%", "Escape discards unsubmitted edits")
fresh.ns.SetUIScale(0.1)
equal(fresh.db.scale, 0.5, "scale cannot fall below the readable lower bound")
fresh.ns.SetUIScale(4)
equal(fresh.db.scale, 2, "scale cannot exceed the upper bound")
fresh.ns.SetUIScale(0/0)
fresh.ns.SetUIScale(math.huge)
equal(fresh.db.scale, 2, "invalid numeric scales cannot enter saved settings")
local reset = fresh:control("Button", "Default scale")
reset.scripts.OnClick(reset)
equal(fresh.db.scale, 0.8, "reset restores the smaller default")

fresh.combat = true
box:SetText("70")
box.scripts.OnEnterPressed(box)
equal(fresh.db.scale, 0.7, "combat change is saved")
equal(fresh.main.scale, 0.8, "main panel remains stable in combat")
equal(fresh.timerScale, 0.8, "auxiliary panels remain stable in combat")
equal(fresh:control("FontString", "Applies after combat").text, "Applies after combat", "options explain the deferred change")
box:SetText("60")
box.scripts.OnEnterPressed(box)
fresh:regen()
equal(fresh.main.scale, 0.6, "combat exit applies the latest request")
equal(fresh.timerScale, 0.6, "combat exit updates all auxiliary panels")
equal(box:GetText(), "60%", "options reflect the applied setting")
t.finish("UI scale: " .. t.checks .. " checks passed")
