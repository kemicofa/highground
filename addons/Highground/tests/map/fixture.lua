-- Run from the addon directory: luajit tests/map_test.lua
-- Loads the complete map module with client APIs stubbed at its boundary.
local root = arg[1] or "."
local key = "Enemy-Realm"
local checks = 0
local function check(condition, message)
  assert(condition, message)
  checks = checks + 1
end

local function client(options)
  options = options or {}
  local state = {
    now = 100, active = true, mapID = 1460, area = "Silverwing Hold", db = {},
    positions = { player = { x = 0.1, y = 0.1 } }, worldPositions = {}, pois = {}, flags = {}, frames = {}, messages = {},
  }
  local enemy = { key = key, display = "Enemy", class = "MAGE", unit = options.unit }
  local ns = {
    Caps = { combatLog = true }, -- a client that delivers the combat log (Cata)
    GetDB = function() return state.db end,
    IsActive = function() return state.active end,
    GetBG = function() return state.bg end,
    GetBGRules = function() return state.bg.rules end,
    enemies = { [key] = enemy },
    MapPins = { Add = function(fn) state.layer = fn end, stats = { draws = 0, pins = 0 }, Providers = function() return 0 end },
    Core = { myRealm = "Realm", On = function(option) return not (state.db and state.db[option] == false) end,
      ShareOn = function() return not (state.db and state.db.intelShare == false) end },
    -- Core.UnitShort / Core.IsMe (core/State.lua) need the client; see below.
    CanonUnit = function(unit) return unit == "party1target" and key or nil end,
  }
  dofile("../../tests/locale_fixture.lua")(ns)
  for _, path in ipairs({ "libs/config/Theme.lua", "libs/ui/Theme.lua", "features/battlegrounds/config/Shared.lua", "features/battlegrounds/config/cata/Classes.lua", "features/battlegrounds/config/Battlegrounds.lua",
    "features/battlegrounds/config/battlegrounds/WarsongGulch.lua", "features/battlegrounds/config/battlegrounds/TwinPeaks.lua",
    "features/battlegrounds/config/battlegrounds/ArathiBasin.lua", "features/battlegrounds/config/battlegrounds/BattleForGilneas.lua", "features/battlegrounds/rules/Combat.lua" }) do
    assert(loadfile(root .. "/" .. path))("Highground", ns)
  end
  state.bg = assert(ns.ResolveBattleground(1460, 489, "cata", "standard"))
  local env = setmetatable({}, { __index = _G })
  env._G = env
  env.RAID_CLASS_COLORS = { MAGE = { r = 0.3, g = 0.8, b = 1 }, PALADIN = { r = 1, g = 0.5, b = 0.7 } }
  env.LOCALIZED_CLASS_NAMES_MALE = { MAGE = "Mage", PALADIN = "Paladin" }
  env.wipe = function(t) for k in pairs(t) do t[k] = nil end end
  env.CreateFrame = function()
    local f = { scripts = {} }
    function f:SetScript(name, fn) self.scripts[name] = fn end
    function f:RegisterEvent() end
    state.frames[#state.frames + 1] = f
    return f
  end
  env.UnitName = function(unit)
    return unit == "player" and "Me" or unit == "party1" and "Ally" or "Enemy"
  end
  env.UnitFactionGroup = function() return "Alliance" end
  ns.Core.UnitShort = function(unit) return env.UnitName(unit) end
  ns.Core.IsMe = function(name) return type(name) == "string" and name:match("^[^-]+") == "Me" end
  env.UnitIsDeadOrGhost = function(unit) return state.dead and state.dead[unit] or false end
  env.UnitInRange = function(unit)
    local near = state.inRange and state.inRange[unit]
    if near == nil then return false, false end
    return near, true
  end
  env.GetNumGroupMembers = function() return options.ally and 2 or 0 end
  env.IsInRaid = function() return false end
  env.IsInGroup = function() return state.group or false end
  env.LE_PARTY_CATEGORY_INSTANCE = 1
  env.GetTime = function() return state.now end
  env.GetSubZoneText = function() return state.area end
  env.GetInstanceInfo = function() return state.bg.name end
  env.date = function() return "test" end
  env.CreateVector2D = function(x, y)
    return { x = x, y = y, GetXY = function() return x, y end }
  end
  env.UnitPosition = function(unit)
    local pos = state.worldPositions[unit]
    if pos then return unpack(pos) end
  end
  env.C_Map = {
    GetBestMapForUnit = function() return state.mapID end,
    GetPlayerMapPosition = function(_, unit) return state.positions[unit] end,
    GetMapInfo = function() return { name = state.bg.name } end,
    GetWorldPosFromMapPos = function(_, pos)
      state.cornerCalls = (state.cornerCalls or 0) + 1
      if (state.cornerFailures or 0) > 0 then
        state.cornerFailures = state.cornerFailures - 1
        return nil
      end
      local p = state.projection
      if p then
        return p.instance, env.CreateVector2D(p.north + p.height * pos.y, p.west + p.width * pos.x)
      end
    end,
  }
  env.C_ChatInfo = { SendAddonMessage = function(prefix, message, channel)
    state.messages[#state.messages + 1] = { prefix = prefix, message = message, channel = channel }
  end }
  env.C_AreaPoiInfo = {
    GetAreaPOIForMap = function()
      local ids = {}; for i in ipairs(state.pois) do ids[#ids + 1] = i end; return ids
    end,
    GetAreaPOIInfo = function(_, id)
      if state.poiError then error("landmarks not ready") end
      return state.pois[id]
    end,
  }
  env.C_Timer = { After = function(_, callback) callback() end }
  env.C_UnitAuras = { GetAuraDataByIndex = function(unit, index)
    if unit == "player" and index == 1 and state.flagAura then return { spellId = state.flagAura } end
  end }
  env.C_DeathInfo = { GetDeathReleasePosition = function() return state.releasePosition end }
  env.GetNumBattlefieldFlagPositions = function() return #state.flags end
  env.GetBattlefieldFlagPosition = function(index) return unpack(state.flags[index]) end
  -- Modern clients (options.modernFlags): positions need the map and the
  -- old global is gone, as on the Midnight client.
  if options.modernFlags then
    env.GetBattlefieldFlagPosition = nil
    env.C_PvP = { GetBattlefieldFlagPosition = function(index, mapID)
      state.flagMap = mapID
      return unpack(state.flags[index])
    end }
  end
  env.CombatLogGetCurrentEventInfo = function() return unpack(state.event) end
  dofile("tests/support/load_modules.lua")("map", env, ns)
  ns.PvPEvents.Refresh() -- the fixture starts in an active match
  local ticker = ns.Intel.ticker.frame
  local driver = ns.Intel.events
  state.tick = function()
    ns.PvPEvents.Refresh() -- the ticker follows state.active, as after Core.SetActive
    if ticker.scripts.OnUpdate then ticker.scripts.OnUpdate(ticker, 1) end
  end
  local hot = ns.PvPEvents.frame
  state.combat = function(event, spellID, source)
    state.event = { state.now, event, false, "Player-Source", source or "Me", 0, 0,
      "Player-Enemy", key, 0, 0, spellID or 589 }
    ns.PvPEvents.Refresh() -- live listeners follow state.active, as after Core.SetActive
    hot.scripts.OnEvent(hot, "COMBAT_LOG_EVENT_UNFILTERED")
  end
  state.enterWorld = function() driver.scripts.OnEvent(driver, "PLAYER_ENTERING_WORLD") end
  state.poiUpdated = function() driver.scripts.OnEvent(driver, "AREA_POIS_UPDATED") end
  -- Enemy pins; the circles of approximate sightings come from zones().
  local function Split(width, height, circles)
    local out = {}
    for _, item in ipairs(state.layer(state.mapID, width, height)) do
      if (item.radius ~= nil) == circles then out[#out + 1] = item end
    end
    return out
  end
  state.items = function(width, height) return Split(width, height, false) end
  state.zones = function(width, height) return Split(width, height, true) end
  state.receive = function(message, channel)
    ns.Comms.frame.scripts.OnEvent(ns.Comms.frame, "CHAT_MSG_ADDON", "HighgroundI", message, channel or "PARTY", "Ally-Realm")
  end
  state.flagPickup = function(message)
    driver.scripts.OnEvent(driver, "CHAT_MSG_BG_SYSTEM_HORDE", message)
  end
  state.nodeChat = function(message, event)
    driver.scripts.OnEvent(driver, event or "CHAT_MSG_BG_SYSTEM_HORDE", message)
  end
  return state, ns, enemy
end

local function tooltip(item)
  local lines = {}
  item.tooltip({ AddLine = function(_, text) lines[#lines + 1] = text end }, item)
  return table.concat(lines, " "):lower()
end

local function checkUnknown(s, ns, message)
  local sight = ns.Test.intel[key]
  check(sight and sight.t == s.now and sight.x == nil and sight.y == nil and sight.how == "unknown", message)
  check(#s.items() == 0, "an unknown position gets no map pin")
  local where, placed = ns.MapWhere(key)
  check((where or ""):find("position unknown", 1, true) and placed == false,
    "the target card says the position is unknown; row tooltips leave it out")
end

return {
  key = key,
  check = check,
  client = client,
  tooltip = tooltip,
  checkUnknown = checkUnknown,
  count = function() return checks end,
}
