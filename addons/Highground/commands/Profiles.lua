local _, ns = ...
local Options, Commands = ns.Options, ns.Commands

-- Addon names in profile commands; general is the shared preferences.
local ADDONS = { battlegrounds = "battlegrounds", arena = "arena", nearby = "nearby", bounties = "bounties",
  macros = "macros", general = "shared" }
local function Addon(word) return ADDONS[word or ""] end

-- Match the choices on the Profiles page, including a disabled module's
-- settings link and Forever's lack of Arena.
local function Require(addon, say)
  if addon == "shared" then return true end
  if not ns.Modules.byKey[addon] then say(ns.Locale:Get("profiles.commands.usage")); return false end
  return ns.Modules.Require(addon)
end

-- /hg export [ADDON]: this character's settings for an addon as a code.
function Commands.export(arg, msg, say)
  local addon = arg == "" and "battlegrounds" or Addon(arg)
  if not Require(addon, say) then return end
  Options.Profiles.ShowExport(addon)
end

-- /hg import [CODE]: keep a code in the profile list (opens the window
-- without one). The slash parser lowercases arg: read the raw code.
function Commands.import(arg, msg, say)
  local raw = (msg or ""):match("^%S+%s+(.+)$")
  if not raw then return Options.Profiles.ShowImport() end
  local _, message = ns.CharacterSettings.Import(raw)
  say(message)
end

-- Copy is scoped to one addon. Delete removes a whole profile, so
-- include all addons when checking the name for collisions.
local function Find(addon, name, say)
  if not name then say(ns.Locale:Get("profiles.commands.usage")); return end
  local found, lower = nil, name:lower()
  for _, item in ipairs(ns.CharacterSettings.Profiles(addon)) do
    if item.kind ~= "self" and (item.name:lower() == lower or item.full and item.full:lower() == lower) then
      if found then
        local choice = addon or found.addon
        if not (choice == "shared" or ns.Modules.Active(choice)) then choice = item.addon end
        Options.ShowProfiles(choice)
        say(ns.Locale:Get("profiles.list.ambiguous"))
        return
      end
      found = item
    end
  end
  if not found then say(ns.Locale:Get("profiles.list.missing")) end
  return found
end

-- /hg profile [ADDON] | copy ADDON NAME | delete NAME | share [ADDON]
function Commands.profile(arg, msg, say)
  local CS = ns.CharacterSettings
  local sub, rest = arg:match("^(%S*)%s*(.-)$")
  if sub == "copy" then
    local addon, name = Addon(rest:match("^%S+")), (msg or ""):match("^%S+%s+%S+%s+%S+%s+(.+)$") -- keep the name's case
    if not Require(addon, say) then return end
    local item = Find(addon, name, say)
    if not item then return end
    local ok, problem = CS.Copy(item.source, addon)
    return say(ok and ns.Locale:Format("profiles.list.copied", { name = item.label, addon = Options.Profiles.AddonLabel(addon) }) or problem)
  elseif sub == "delete" then
    local name = (msg or ""):match("^%S+%s+%S+%s+(.+)$")
    local item = Find(nil, name, say)
    if not item then return end
    if not Require(item.addon, say) then return end
    if CS.Delete(item.source) then return say(ns.Locale:Format("profiles.list.deleted", { name = item.label })) end
    return say(ns.Locale:Get("profiles.list.missing"))
  elseif sub == "share" then
    local addon = rest == "" and "battlegrounds" or Addon(rest)
    if not Require(addon, say) then return end
    return ns.Chat.AfterCommand(function()
      if not Require(addon, say) then return end
      local _, message = Options.Profiles.Chat.ToChat(addon)
      say(message)
    end, say)
  end
  if rest ~= "" then return say(ns.Locale:Get("profiles.commands.usage")) end
  local addon = sub == "" and (ns.Modules.Active("battlegrounds") and "battlegrounds" or "shared") or Addon(sub)
  if not Require(addon, say) then return end
  local names = {}
  for _, item in ipairs(CS.Profiles(addon)) do
    if item.kind ~= "self" then names[#names + 1] = item.label end
  end
  say(#names > 0 and ns.Locale:Format("profiles.commands.list", { addon = Options.Profiles.AddonLabel(addon), names = table.concat(names, ", ") })
    or ns.Locale:Format("profiles.commands.none", { addon = Options.Profiles.AddonLabel(addon) }))
  if Options.ShowProfiles then Options.ShowProfiles(addon) end
end
