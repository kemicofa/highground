local _, ns = ...
local Core, Bounty = ns.Core, ns.Bounty

---------------------------------------------------------------------------
-- Bounty wiring: game events, guild messages (core/Comms.lua), the
-- nameplate and roster scans, tooltip lines and right-click menu entries.
---------------------------------------------------------------------------
local Util = ns.Util
local Call, Plain = Util.call, Util.value

-- Each step guarded on its own, once saved variables are loaded.
local function Try(fn, ...)
  if Core.db then Util.Guard("bounty", fn, ...) end
end

-- Unit tooltips name the reward on a bounty target.
local function TooltipLine(tip)
  if not (Bounty.Enabled() and tip and tip.GetUnit) then return end
  local _, unit = tip:GetUnit()
  if not unit or not Plain(Call(UnitIsPlayer, unit)) then return end
  local key = Core.CanonUnit(unit)
  local b = key and Bounty.Find(key)
  if b then
    if b.state == "public" then
      ns.Theme.TipLine(tip, ns.Locale:Format("shared.driver.shared_bounty_value2_with_funds_reported_available.821b9d", { value2 = Bounty.GoldText(b) }), "gold")
      ns.Theme.TipLine(tip, Bounty.Contributions(#b.contributions,
        ns.Locale:Format("bounty.contribution.pledged", { gold = ns.Util.Gold(b.pledgedGold) })), "textMuted")
    else ns.Theme.TipLine(tip, ns.Locale:Format("shared.driver.bounty_value2_from_value4.19669f", { value2 = Bounty.GoldText(b), value4 = Core.DisplayName(b.by or "?") }), "gold") end
  end
end

local function HookTooltip()
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Unit, function(tip) Try(TooltipLine, tip) end)
  elseif GameTooltip and GameTooltip.HookScript then
    pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", function(tip) Try(TooltipLine, tip) end)
  end
end

-- Chat and roster entries can have a player name but no unit. If a unit
-- was supplied, require its own readable identity, never a fallback name.
local MENUS = { TARGET = true, ENEMY_PLAYER = true, FOCUS = true, PLAYER = true,
  PARTY = true, RAID_PLAYER = true, FRIEND = true, FRIEND_OFFLINE = true, GUILD = true, CHAT_ROSTER = true }
local function Available()
  return Core.db and Util.ModuleEnabled("bounties") and not InCombatLockdown() and not Util.Restricted()
end
local function MenuPlayer(context)
  if type(context) ~= "table" or Util.secret(context.unit) then return end
  local unit = context.unit
  if unit then
    if type(unit) ~= "string" or not Bounty.IsOtherPlayer(unit) then return end
    return Core.CanonUnit(unit)
  end
  if Util.secret(context.server) or Util.secret(context.guid) then return end
  local name, realm, guid = Plain(context.name), context.server, context.guid
  if type(name) ~= "string" or name == UNKNOWNOBJECT or name == UNKNOWNBEING then return end
  if guid and (type(guid) ~= "string" or not guid:match("^Player%-%w[%w%-]*$")) then return end
  if ns.Caps.hideRealmNames and not guid and not name:match("%S%s+%S") then return end
  if realm and realm ~= "" and not name:find("-", 1, true) then
    if type(realm) ~= "string" then return end
    name = name .. "-" .. realm
  end
  return Bounty.Public.Name(name)
end
local function MenuAction(context)
  if not Available() then return end
  local name = MenuPlayer(context)
  if not name or Bounty.IsMe(name) then return end
  local scope = Bounty.Scope.Key()
  -- Keep the player whose menu was opened even if the target has changed.
  return ns.Locale:Format("shared.driver.value1_put_a_bounty.ef359c", { value1 = ns.LABEL or "Highground" }), function()
    if Available() and scope == Bounty.Scope.Key() then Bounty.Board.Open(name) end
  end
end
local function HookMenus()
  if Menu and Menu.ModifyMenu then
    for tag in pairs(MENUS) do
      pcall(Menu.ModifyMenu, "MENU_UNIT_" .. tag, function(_, root, context)
        local label, open = MenuAction(context)
        if not open then return end
        root:CreateDivider()
        root:CreateButton(label, open)
      end)
    end
  elseif UnitPopup_ShowMenu and hooksecurefunc and UIDropDownMenu_CreateInfo and UIDropDownMenu_AddButton then
    hooksecurefunc("UnitPopup_ShowMenu", function(dropdown, which, unit, name)
      if not MENUS[which] or UIDROPDOWNMENU_MENU_LEVEL and UIDROPDOWNMENU_MENU_LEVEL ~= 1 then return end
      if not Available() then return end
      local label, open = MenuAction({ unit = unit, name = name or dropdown and dropdown.name,
        server = dropdown and dropdown.server, guid = dropdown and dropdown.guid })
      if not open then return end
      local info = UIDropDownMenu_CreateInfo()
      info.text, info.notCheckable, info.func = label, true, open
      UIDropDownMenu_AddButton(info, 1)
    end)
  end
end

local synced
local function SyncOnce()
  local guild = Bounty.GuildKey()
  if not guild then synced = nil; return end
  if synced == guild then return end
  synced = guild
  ns.Guild.RequestRoster()
  Bounty.Expire()
  Bounty.syncing = GetTime()
  Bounty.RequestSync()
end

-- Single-step handlers run inside Util.Events' guard already; a second guard
-- would pack arguments for every nameplate and combat-log event.
local handlers = {
  PLAYER_LOGIN = function()
    Bounty.Scope.Start()
    HookTooltip()
    Bounty.Share.Install()
    Try(HookMenus)
    Try(SyncOnce)
  end,
  PLAYER_GUILD_UPDATE = function(_, unit)
    if unit and unit ~= "player" then return end
    Try(SyncOnce)
    Try(Bounty.Board.Refresh)
  end,
  GUILD_ROSTER_UPDATE = function() if Core.db then Bounty.Board.Refresh() end end,
  UPDATE_MOUSEOVER_UNIT = function() if Core.db then Bounty.SpotUnit("mouseover") end end,
  PLAYER_TARGET_CHANGED = function() if Core.db then Bounty.SpotUnit("target") end end,
  PLAYER_FOCUS_CHANGED = function() if Core.db then Bounty.SpotUnit("focus") end end,
  NAME_PLATE_UNIT_ADDED = function(_, unit) if Core.db then Bounty.SpotUnit(unit) end end,
}
Bounty.Listen("scope", function() synced = false; Try(SyncOnce) end)
if ns.Caps.combatLog and CombatLogGetCurrentEventInfo then
  handlers.COMBAT_LOG_EVENT_UNFILTERED = function() if Core.db then Bounty.OnCombatLog() end end
else
  handlers.CHAT_MSG_COMBAT_HONOR_GAIN = function(...) if Core.db then Bounty.Kills.Honor(...) end end
end
Util.Events(handlers, "bounty", "bounties")
ns.Comms.Listen(Bounty.PREFIX, function(text, channel, sender)
  if channel == "GUILD" and Core.db then Bounty.Receive(text, sender) end
end, "bounty", "bounties")

-- Timer callbacks need no returned values. Keep each step independently
-- guarded without packing arguments/results on every idle tick.
local function Tick() Bounty.Tick(GetTime()) end
Util.Every(Bounty.SCAN, function()
  if not Core.db then return end
  local now = GetTime()
  Bounty.SummarizeSync(now)
  Util.RunGuarded("bounty", Tick)
  Util.RunGuarded("bounty", Bounty.UpdatePlates)
end, "bounty", "bounties")

Util.Every(1, function()
  if not Core.db then return end
  Util.RunGuarded("bounty", Bounty.ScanRosters)
  Util.RunGuarded("bounty", Bounty.Board.Tick) -- age labels; changes refresh through events
end, "bounty", "bounties")
