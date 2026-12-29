local _, ns = ...
local Core, Commands = ns.Core, ns.Commands

-- Team icon commands (core/TeamIcons.lua, ui/TeamIcons.lua).
-- /hg icon [NAME] [ICON|none|clear]: give a group member an icon; none
-- hides it, automatic icon too; clear gives back the automatic icon.
-- Without an icon, open the picker. The member is the one named, else
-- under the mouse, else your target.
function Commands.icon(arg, msg, say)
  local rest = msg:match("^%S+%s+(.-)%s*$") or ""
  local last = rest:match("(%S+)$")
  local icon = Core.TeamIconFromText(last)
  local clear = last ~= nil and last:lower() == "clear"
  local name = (icon or clear) and rest:sub(1, #rest - #last):match("^(.-)%s*$") or rest
  local quoted = name:match('^"([^"]+)"$')
  if quoted then name = quoted end
  local unit, problem
  -- A Forever surname can itself be an icon, e.g. "Luna Tank". A full
  -- name alone opens the picker. Append a code to make an assignment.
  if not quoted and ns.GAME == "forever" and name ~= "" and (icon or clear) then
    unit, problem = Core.TeamUnitByName(rest)
    if problem == "ambiguous" then return say(ns.Locale:Get("team.name.ambiguous")) end
    if unit then return ns.TeamIcons.PickFor(unit, say) end
  end
  if name ~= "" then
    unit, problem = Core.TeamUnitByName(name)
    if problem == "ambiguous" then return say(ns.Locale:Get("team.name.ambiguous")) end
    if not unit then
      say(ns.Locale:Format("highground.display.no_teammate_named_name.0a00e4", { name = name }))
      if name:find("%s") then say(ns.Locale:Format("highground.display.icons_icons.0c96a5", { icons = table.concat(Core.TeamIconChoices(), ", ") .. ", none, clear" })) end
      return
    end
  end
  if not (icon or clear) then
    if unit then return ns.TeamIcons.PickFor(unit, say) end
    return ns.TeamIcons.PickHovered(say)
  end
  unit = unit or ns.TeamIcons.Hovered()
  local ok, why = Core.SetTeamIcon(unit, icon)
  if not ok then return say(ns.TeamIcons.WhyText(why)) end
  local who = Core.DisplayName(Core.FullUnitName(unit))
  if icon and icon ~= "none" then
    say(ns.Locale:Format("highground.display.name_now_has_the_icon_team_icon.f55bd4", { name = who, icon = Core.TeamIconName(icon) }))
  elseif clear and Core.On("teamIconAuto") then
    say(ns.Locale:Format("highground.display.name_gets_the_automatic_team_icon_now.aa0688", { name = who }))
  else
    say(ns.Locale:Format("highground.display.name_has_no_team_icon_now.17a3a9", { name = who }))
  end
end

-- Your automatic icon switches (Battlegrounds > Settings > Targets).
local SWITCHES = {
  auto = { key = "teamIconAuto", value = "highground.display.automatic_role_icons_value.9ec931", usage = "highground.display.use_hg_icons_auto_on_or_off.14f8a2" },
  dungeons = { key = "teamIconPvE", value = "highground.display.automatic_icons_in_dungeons_and_raids_value.29e064", usage = "highground.display.use_hg_icons_dungeons_on_or_off.33be55" },
  everyone = { key = "teamIconStrangers", value = "highground.display.icons_for_the_whole_battleground_team_value.fa9157", usage = "highground.display.use_hg_icons_everyone_on_or_off.e84367" },
}

local function Switch(name, value, say)
  local s = SWITCHES[name]
  if value == "on" or value == "off" then
    Core.SetFeature(s.key, value == "on")
  elseif value ~= "" then
    return say(ns.Locale:Get(s.usage))
  end
  local on = Core.On(s.key)
  say(ns.Locale:Format(s.value, { value = ns.Locale:Get(on and "shared.copy.on.db3d40" or "shared.copy.off.ad5048") }))
end

-- /hg icons: the Team icons window; test: its sample; clear: every icon
-- from the leader; auto, everyone and dungeons on|off: your automatic icon
-- switches; panel: show or hide the quick panel (ui/TeamIconPanel.lua).
function Commands.icons(arg, msg, say)
  if arg == "test" then
    if ns.TeamIcons.IsSample() then
      ns.TeamIcons.Close()
      return say(ns.Locale:Get("highground.display.team_icons_sample_off.50c06c"))
    end
    ns.TeamIcons.Open(true)
    return say(ns.Locale:Get("highground.display.team_icons_sample_on.66a89f"))
  elseif arg == "clear" then
    local ok, why = Core.ClearTeamIcons()
    return say(ok and ns.Locale:Get("highground.display.team_icons_cleared.7f5c5a") or ns.TeamIcons.WhyText(why))
  elseif arg == "panel" then
    local shown = ns.TeamIconPanel.Toggle()
    return say(ns.Locale:Get(shown and "highground.display.team_icons_quick_panel_shown.8bddaf" or "highground.display.team_icons_quick_panel_hidden.18714a"))
  end
  local name, value = arg:match("^(%S*)%s*(.-)$")
  if SWITCHES[name] then return Switch(name, value, say) end
  if name ~= "" then return say(ns.CommandCatalog.Usage("icons")) end
  ns.TeamIcons.Open()
end
