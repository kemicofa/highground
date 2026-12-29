local _, ns = ...
local Core, Theme, Options, U = ns.Core, ns.Theme, ns.Options, ns.Util

-- These methods often return nothing on success. A rejected or unavailable
-- call must not interrupt addon startup or silently swallow a command.
local function Invoke(fn, ...)
  if type(fn) ~= "function" then return false end
  local ok, result = pcall(fn, ...)
  return ok and not U.secret(result) and result ~= false
end

local function ReturnPages()
  local hub = ns.Hub
  if not (hub and hub.win) then return end
  hub.win:Hide()
  hub.Return() -- a second window may already have hidden the hub
end

local watched = setmetatable({}, { __mode = "k" })
local function Watch(panel)
  if type(panel) == "table" and not watched[panel] then
    watched[panel] = Invoke(panel.HookScript, panel, "OnShow", ReturnPages)
  end
end

local function WatchPanels()
  Watch(SettingsPanel)
  Watch(InterfaceOptionsFrame)
end

-- Keep the game's unapplied-settings confirmation in charge of closing.
local function Shown(panel)
  return type(panel) == "table" and U.read(panel.IsShown, panel)
end

local function Close(panel)
  if not Shown(panel) then return true end
  if type(panel.Close) == "function" then Invoke(panel.Close, panel, true)
  else Invoke(HideUIPanel, panel) end
  return not Shown(panel)
end

function Options.LeaveNative()
  return Close(SettingsPanel) and Close(InterfaceOptionsFrame)
end

-- Slash commands and guides can also ask to borrow a native settings page.
-- Leave other addons' settings alone.
function Options.CanBorrow()
  if not (Shown(SettingsPanel) or Shown(InterfaceOptionsFrame)) then return true end
  if Options.panel:IsVisible() then return Options.LeaveNative() end
  for _, page in ipairs(Options.pages) do
    if page.frame:IsVisible() then return Options.LeaveNative() end
  end
  return true
end

local function Category(fn, ...)
  local category = U.read(fn, ...)
  if type(category) == "table" and type(category.GetID) == "function" then return category end
end

local registered, legacy
function Options.Register()
  WatchPanels()
  if registered then return true end
  local api = type(Settings) == "table" and Settings
  if api and type(api.RegisterAddOnCategory) == "function"
      and (type(api.RegisterCanvasLayoutSubcategory) == "function" or not InterfaceOptions_AddCategory) then
    Options.category = Options.category or Category(api.RegisterCanvasLayoutCategory, Options.panel, Options.panel.name)
    if Options.category then
      for _, page in ipairs(Options.pages) do
        page.category = page.category or Category(api.RegisterCanvasLayoutSubcategory, Options.category, page.frame, page.name)
      end
      registered = Invoke(api.RegisterAddOnCategory, Options.category)
      return registered
    end
  end
  if not Invoke(InterfaceOptions_AddCategory, Options.panel) then return false end
  for _, page in ipairs(Options.pages) do
    page.frame.name, page.frame.parent = page.name, Options.panel.name
    page.legacy = Invoke(InterfaceOptions_AddCategory, page.frame)
  end
  registered, legacy = true, true
  return true
end

-- Blizzard's frames and APIs can arrive after Highground.
U.Events({ PLAYER_LOGIN = Options.Register, ADDON_LOADED = function(_, name)
  if name == "Blizzard_Settings" or name == "Blizzard_Settings_Shared" or name == "Blizzard_Options" then
    Options.Register()
  end
end }, "native settings")

local function OpenNative(page)
  if not Options.Register() then return false end
  if legacy then
    if page and not page.legacy then return false end
    ReturnPages()
    local frame = page and page.frame or Options.panel
    -- Older clients may only scroll the category list on the first call.
    local opened = Invoke(InterfaceOptionsFrame_OpenToCategory, frame)
    return Invoke(InterfaceOptionsFrame_OpenToCategory, frame) or opened
  end
  local category = (page or Options).category
  local id = category and U.read(category.GetID, category)
  if not ((type(id) == "number" and U.Number(id)) or (type(id) == "string" and id ~= "")) then return false end
  if type(Settings) ~= "table" then return false end
  ReturnPages()
  return Invoke(Settings.OpenToCategory, id)
end

function Options.OpenPage(key)
  local page = Options.byKey[key]
  if Shown(SettingsPanel) and U.read(SettingsPanel.HasUnappliedSettings, SettingsPanel)
      and not Options.LeaveNative() then return end
  local opened = OpenNative(page)
  WatchPanels()
  if opened then return end
  U.Say(ns.Locale:Get("settings.native.unavailable"))
  if ns.Hub and Options.LeaveNative() then ns.Hub.Open(page and page.key or "profiles") end
end

function Options.Open() Options.OpenPage() end

-- Gear in the panel header.
do
  local gear = ns.PanelControls.Register(Core.frame, "enemies")
  Core.gear = gear
  Core.LayoutHead(Core.compact)
  Core.subtitle:ClearAllPoints()
  Core.subtitle:SetPoint("RIGHT", gear, "LEFT", -(Theme.Space("sm") + 1), 0)
end
