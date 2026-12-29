local _, ns = ...

-- What each game's API allows. The class configuration sets ns.CLIENT
-- ("retail" or "cata", selects data) and, on WoW Forever, ns.GAME. Classic
-- Era ("classic") and The Burning Crusade ("tbc") run only Highground Macros,
-- whose client detection lives in libs/standalone/Bootstrap.lua.
-- Runtime code checks ns.Caps, not client names.
ns.GAME = ns.GAME or ns.CLIENT

local GAMES = {
  -- Midnight: enemy health, power, auras and casts are secret; no combat log.
  retail = {
    addonChannel = true,    -- addon messages can use a custom realm channel
    combatLog = false,       -- COMBAT_LOG_EVENT_UNFILTERED reaches addons
    enemyAuras = true,       -- enemy auras are readable in a match (unverified on Retail)
    enemyStats = false,      -- enemy health and power are readable numbers
    classicSpecs = false,    -- specs are classic talent trees (IDs from the client)
    pings = true,            -- team pings can mark the kill target
    enemyMarks = true,       -- raid target icons can go on enemy players (unverified on Retail)
    matchSharing = true,     -- addon messages reach teammates during a battleground match (unverified on Retail)
    rated = true,            -- rated battlegrounds exist
    blitz = true,            -- solo rated battlegrounds exist
    allBattlegrounds = true, -- track every battleground by default, not only rated ones
    orbs = true,             -- Temple of Kotmogu's orbs exist
    spellRanks = false,      -- spells have ranks (each rank its own spell ID)
    inspectTalents = false,  -- inspected teammates' talent points name their healers
    layers = false,          -- open-world layers: SHARD_TRANSFER moves, group phase marks (world/Layer.lua)
  },
  -- Midnight client, classic content, no rated play.
  forever = {
    addonChannel = true,
    -- Forever reports outgoing messages restricted even when they send.
    -- Treat that flag as diagnostic; chat lockdown still blocks sending.
    addonRestrictionAdvisory = true,
    rulesetRealms = true,   -- economies and bounty lists follow the active ruleset
    hideRealmNames = true, -- retain internal suffixes, omit them from player-facing names
    -- Some Forever builds omit the compiler used by RestrictedExecution.
    -- WrapScript still succeeds there, but its first click fails before
    -- SecureActionButton can run. Re-enable snippets if the client fixes it.
    secureSnippets = type(loadstring_untainted) == "function",
    combatLog = false,
    -- Reading enemy auras in a match errors: "Auras cannot be accessed when
    -- secret while tainted" (live, 2026-11-24).
    enemyAuras = false,
    enemyStats = false,
    classicSpecs = true,
    pings = true,
    -- Players can mark teammates but not enemy players (live, 2026-11-24).
    enemyMarks = false,
    -- Chat lockdown for the whole match (bg profiler, three matches 2026-11-23/24).
    matchSharing = false,
    rated = false,
    blitz = false,
    allBattlegrounds = true,
    orbs = false,
    spellRanks = true,
    -- Every teammate's group role is DAMAGER in a match; an inspect reads
    -- their talent points there (live, 2026-11-24).
    inspectTalents = true,
    -- Layers since launch; creature GUIDs stopped naming them in build 71037
    -- (LayerSwap's measurements, docs/forever-api.md).
    layers = true,
  },
  cata = {
    addonChannel = false,   -- discover on custom chat, send data by whisper
    combatLog = true,
    enemyAuras = true,
    enemyStats = true,
    classicSpecs = true,
    pings = false,
    enemyMarks = true,
    matchSharing = true,
    rated = true,
    blitz = false,
    allBattlegrounds = true,
    orbs = false,
    spellRanks = false, -- ranks were removed in 4.0
    inspectTalents = false,
    layers = false,
  },
  classic = {
    addonChannel = false,
    combatLog = true,
    enemyAuras = true,
    enemyStats = true,
    classicSpecs = true,
    pings = false,
    enemyMarks = true,
    matchSharing = true,
    rated = false,
    blitz = false,
    allBattlegrounds = true,
    orbs = false,
    spellRanks = true,
    inspectTalents = false,
    layers = false,
  },
}
GAMES.tbc = GAMES.classic

ns.Caps = assert(GAMES[ns.GAME], "no capabilities for this game: " .. tostring(ns.GAME))
ns.GameCaps = GAMES -- every game's, for checks about another game (macro compiler)

-- What each game is called and what it holds, for any addon of the
-- repository. name: in sentences; label: upper-case UI label; arenaSize:
-- largest arena bracket (nil: no arenas); contentOf: the game whose spells
-- and presets it shares when it has none of its own.
ns.Games = {
  retail = ns.Localization.Define({ name = "Retail", label = ns.Locale:Get("shared.client.retail.325e08"), arenaSize = 3 }, { label = "shared.client.retail.325e08" }),
  forever = ns.Localization.Define({ name = "WoW Forever", label = ns.Locale:Get("shared.client.wow_forever.e388cd") }, { label = "shared.client.wow_forever.e388cd" }),
  cata = ns.Localization.Define({ name = "Cataclysm", label = ns.Locale:Get("shared.client.cataclysm.d66e99"), arenaSize = 5 }, { label = "shared.client.cataclysm.d66e99" }),
  classic = ns.Localization.Define({ name = "Classic Era", label = ns.Locale:Get("shared.client.classic_era.706f31"), contentOf = "forever" }, { label = "shared.client.classic_era.706f31" }),
  tbc = ns.Localization.Define({ name = "The Burning Crusade", label = ns.Locale:Get("shared.client.burning_crusade.3c962a"), arenaSize = 5, contentOf = "forever" }, { label = "shared.client.burning_crusade.3c962a" }),
}

---------------------------------------------------------------------------
-- Moved game APIs. Retail and WoW Forever (the Midnight client) moved many
-- globals into C_ namespaces and removed or deprecated the old names;
-- Cataclysm Classic has most namespaces too. ns.Api.Fn prefers the
-- namespaced function and falls back to the global, looked up per call so
-- late-loading clients and test stubs are honoured. Wrappers below also
-- even out argument differences. Hot paths may keep a direct local where
-- the capability (ns.Caps) already guarantees the function.
---------------------------------------------------------------------------
local Api = {}
ns.Api = Api
-- This file's global environment (the game's _G; a fixture's own table).
local G = getfenv and getfenv(1) or _G

-- Function space.name, else the global (default name); nil when neither.
function Api.Fn(space, name, global)
  local t = G[space]
  local fn = type(t) == "table" and t[name]
  if type(fn) ~= "function" then fn = G[global or name] end
  if type(fn) == "function" then return fn end
end

local function Call(fn, ...)
  if not fn then return end
  local ok, a, b, c, d, e, f, g = pcall(fn, ...)
  if ok then return a, b, c, d, e, f, g end
end

-- A scoreboard can be unavailable during zoning. Allow room for backfills
-- above a full 40 vs 40 match, but never iterate an invalid count.
function Api.ScoreCount()
  local n = ns.Util.read(GetNumBattlefieldScores)
  if type(n) == "number" and n > 0 and n <= 1024 and n % 1 == 0 then return n end
  return 0
end

-- The game supplies a table on modern clients. Keep restricted fields on
-- that row for the caller's display checks. The old API uses 16 returns,
-- so hot paths supply their own scratch row and consume it immediately.
function Api.ScoreInfo(index, scratch)
  local U = ns.Util
  local modern = C_PvP and C_PvP.GetScoreInfo
  if type(modern) == "function" then
    local ok, row = pcall(modern, index)
    if ok then
      if U.plain(row) and type(row) == "table" then return row end
      return
    end
  end
  local name, kills, honorKills, deaths, honor, faction, _, class, token, damage, healing, _, _, _, _, spec =
    U.call(GetBattlefieldScore, index)
  if type(name) == "nil" then return end
  local row = scratch or {}
  row.name, row.faction, row.className, row.classToken, row.talentSpec = name, faction, class, token, spec
  row.killingBlows, row.honorableKills, row.deaths, row.honorGained = kills, honorKills, deaths, honor
  row.damageDone, row.healingDone = damage, healing
  return row
end

-- The old UnitPopup dropdown has no submenu builder like Menu.ModifyMenu.
-- Each feature supplies one action for a supported top-level player menu.
function Api.LegacyUnitMenu(tags, action)
  local create, add = UIDropDownMenu_CreateInfo, UIDropDownMenu_AddButton
  if Menu and Menu.ModifyMenu or not (UnitPopup_ShowMenu and hooksecurefunc and create and add) then return end
  local allowed = {}
  for _, tag in ipairs(tags) do allowed[tag] = true end
  hooksecurefunc("UnitPopup_ShowMenu", function(dropdown, which, unit, name)
    if not allowed[which] or UIDROPDOWNMENU_MENU_LEVEL and UIDROPDOWNMENU_MENU_LEVEL ~= 1 then return end
    if ns.Util.Restricted() or ns.Util.secret(unit) or ns.Util.secret(name) then return end
    local text, open = action({ unit = unit, name = name or dropdown and dropdown.name,
      server = dropdown and dropdown.server, guid = dropdown and dropdown.guid })
    if not open then return end
    local info = create()
    info.text, info.notCheckable, info.func = text, true, open
    add(info, 1)
  end)
  return true
end

-- Add-ons (C_AddOns since 10.1; the globals are gone on Retail).
function Api.AddOnMetadata(addon, field) return Call(Api.Fn("C_AddOns", "GetAddOnMetadata"), addon, field) end
function Api.IsAddOnLoaded(addon) return Call(Api.Fn("C_AddOns", "IsAddOnLoaded"), addon) end
function Api.LoadAddOn(addon) return Call(Api.Fn("C_AddOns", "LoadAddOn"), addon) end
-- Modules takes its initial snapshot before core/Util.lua loads.
local function Public(v)
  if not G.issecretvalue or not G.issecretvalue(v) then return v end
end

-- Return the full build and its base version. A prerelease has a numeric
-- Version in the TOC, with its suffix in a separate X-Release-Type field.
-- Missing stages identify old stable releases. An unreadable or malformed
-- stage cannot establish that this is a release.
function Api.AddOnVersion(addon)
  local version = Public(Api.AddOnMetadata(addon, "Version"))
  if type(version) ~= "string" or #version > 64 or not version:match("^[%w%.%+_%-]+$") then return end
  local ok, stage = pcall(Api.Fn("C_AddOns", "GetAddOnMetadata"), addon, "X-Release-Type")
  if not ok or G.issecretvalue and G.issecretvalue(stage) then return end
  if stage == nil then return version, version end
  if type(stage) ~= "string" or #stage > 32 then return end
  stage = stage:lower()
  if stage == "release" then return version, version end
  if stage == "beta" or stage == "alpha" or stage:match("^beta%.[1-9]%d*$") or stage:match("^alpha%.[1-9]%d*$") then
    return version .. "-" .. stage, version
  end
end

-- Only readable names and GUIDs identify a character. A missing character
-- or the string "0" selects all characters in the native AddOn List.
local function Identifier(value)
  local v = Public(value)
  if type(v) == "string" and v ~= "0" and v ~= G.UNKNOWNOBJECT and v ~= G.UNKNOWNBEING
    and v:find("%S") and not v:find("%c") then return v end
end
local function Character(native)
  local guid = native and Identifier(Call(G.UnitGUID, "player"))
  if guid then return guid end
  local first, second = Call(G.UnitName, "player")
  local name = Identifier(first)
  if not name then return end
  if ns.GAME == "forever" then
    -- Forever's second result is a surname. Do not select by first
    -- name alone when that part of the name is still restricted.
    if G.issecretvalue and G.issecretvalue(second) then return end
    if type(G.GetUnitName) == "function" then return Identifier(Call(G.GetUnitName, "player", false)) end
    if Identifier(second) then name = name .. " " .. second end
  end
  return name
end

-- This character's enable state for an addon (0 off, 2 on, nil unknown).
-- State 1 means some characters and cannot describe this character.
function Api.AddOnEnableState(addon)
  local space = G.C_AddOns
  local native = type(space) == "table" and type(space.GetAddOnEnableState) == "function"
  local character = Character(native)
  if not character then return end
  local state
  if native then state = Public(Call(space.GetAddOnEnableState, addon, character))
  else state = Public(Call(G.GetAddOnEnableState, character, addon)) end
  if state == 0 or state == 2 then return state, character end
end

-- Return only the requested operation. A partial client can expose the
-- modern query but only the old name-based write function.
function Api.AddOnControl(enabled, character)
  local method = enabled and "EnableAddOn" or "DisableAddOn"
  local space = G.C_AddOns
  if type(space) == "table" and type(space[method]) == "function" then return space[method], character end
  if type(G[method]) ~= "function" then return end
  if type(space) == "table" and type(space.GetAddOnEnableState) == "function" then character = Character(false) end
  if character then return G[method], character end
end

-- Older clients can identify a bundled folder by its marker, or a
-- standalone installation by its title. Never compare a restricted value.
function Api.AddOnExists(addon, marker)
  local exists = Api.Fn("C_AddOns", "DoesAddOnExist")
  if exists then
    local result = Public(Call(exists, addon))
    if type(result) == "boolean" then return result end
  end
  local value = Public(Api.AddOnMetadata(addon, marker and "X-Highground-Module" or "Title"))
  if marker then return value == marker end
  return type(value) == "string" and value ~= ""
end

-- Enable, disable, save and reload normally return nothing.
function Api.AddOnAction(fn, ...)
  if type(fn) ~= "function" then return false end
  local ok, result = pcall(fn, ...)
  return ok and not (G.issecretvalue and G.issecretvalue(result)) and result ~= false
end

-- Game settings (C_CVar since 8.0). Values are strings; nil when this client
-- has no such setting. SetCVar returns whether the client accepted it.
function Api.GetCVar(name) return Call(Api.Fn("C_CVar", "GetCVar"), name) end
function Api.SetCVar(name, value) return Call(Api.Fn("C_CVar", "SetCVar"), name, value) end

-- Chat: C_ChatInfo.SendChatMessage replaces the deprecated global.
-- Returns whether the client accepted the call.
function Api.SendChatMessage(text, chatType, language, target)
  local fn = Api.Fn("C_ChatInfo", "SendChatMessage")
  if not fn then return false end
  local ok, result = pcall(fn, text, chatType, language, target)
  return ok and result ~= false
end


-- Items (C_Item since 11.0).
function Api.ItemCount(item) return tonumber((Call(Api.Fn("C_Item", "GetItemCount"), item))) or 0 end
function Api.IsEquippedItem(item) return Call(Api.Fn("C_Item", "IsEquippedItem"), item) == true end
function Api.ItemName(id)
  local byID = Api.Fn("C_Item", "GetItemNameByID")
  if byID then return (Call(byID, id)) end
  return (Call(Api.Fn("C_Item", "GetItemInfo"), id))
end

-- Spells. C_SpellBook.IsSpellKnown takes a spell bank instead of isPet.
-- Not checked in game on every client: if it errors or answers nil, the
-- isPet form (the global, else the namespaced one) answers instead.
function Api.IsSpellKnown(spellID, pet)
  local book = G.C_SpellBook
  local modern = type(book) == "table" and book.IsSpellKnown
  if type(modern) ~= "function" then modern = nil end
  local bank = G.Enum and G.Enum.SpellBookSpellBank
  if modern and type(bank) == "table" then
    local ok, known = pcall(modern, spellID, pet and bank.Pet or bank.Player)
    if ok and known ~= nil then return known and true or false end
  end
  local legacy = G.IsSpellKnown
  if type(legacy) ~= "function" then legacy = modern end
  return Call(legacy, spellID, pet and true or nil) == true
end

-- Your specialization index and its ID (C_SpecializationInfo on Midnight).
function Api.Specialization() return Call(Api.Fn("C_SpecializationInfo", "GetSpecialization")) end
function Api.SpecializationInfo(index)
  return Call(Api.Fn("C_SpecializationInfo", "GetSpecializationInfo"), index)
end
function Api.NumSpecializationsForClassID(classID)
  return Call(Api.Fn("C_SpecializationInfo", "GetNumSpecializationsForClassID"), classID)
end

-- Points spent per talent tree of your active loadout (or of the last
-- inspected player), in tree order: { { name = "Subtlety", spent = 30 }, ... }.
-- WoW Forever draws its three classic trees as groups of one trait tree.
-- Nil without such groups.
local INSPECT_CONFIG = -1 -- Constants.TraitConsts.INSPECT_TRAIT_CONFIG_ID
local function TalentTreePoints(inspect)
  local traits, secret = G.C_Traits, G.issecretvalue
  local config = inspect and INSPECT_CONFIG or Call(Api.Fn("C_ClassTalents", "GetActiveConfigID"))
  local info = config and traits.GetConfigInfo(config)
  local tree = info and info.treeIDs and info.treeIDs[1]
  local groups = tree and traits.GetGroupDisplayInfoByTreeID(tree)
  if not groups or #groups == 0 then return end
  table.sort(groups, function(a, b) return a.orderIndex < b.orderIndex end)
  local ids, spent, points = {}, {}, {}
  for i, group in ipairs(groups) do ids[i] = group.groupID end
  for _, group in ipairs(traits.GetGroupCurrencyInfo(config, ids)) do
    local currency = group.currencyInfos[1]
    spent[group.traitNodeGroupID] = currency and currency.spent
  end
  for i, group in ipairs(groups) do
    local n = spent[group.groupID] or 0
    if secret and secret(n) then return end
    points[i] = { name = group.displayName, spent = n }
  end
  return points
end
function Api.TalentTreePoints() return Call(TalentTreePoints) end
-- After INSPECT_READY: the inspected player's points, read the same way.
function Api.InspectTalentTreePoints() return Call(TalentTreePoints, true) end

-- Map names in the client's language: a UI map (C_Map) or an instance
-- (GetRealZoneText); nil when the client does not know the ID.
local function Name(value) if type(value) == "string" and value ~= "" then return value end end
function Api.MapName(uiMapID)
  local info = Call(Api.Fn("C_Map", "GetMapInfo"), uiMapID)
  return type(info) == "table" and Name(info.name) or nil
end
function Api.InstanceName(instanceID)
  local fn = G.GetRealZoneText
  return type(fn) == "function" and Name((Call(fn, instanceID))) or nil
end
