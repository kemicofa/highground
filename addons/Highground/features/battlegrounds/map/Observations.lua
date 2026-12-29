local _, ns = ...
local Intel = ns.Intel

-- Local sightings (1/s), combat log, sharing (every 2s)
---------------------------------------------------------------------------
Intel.mine = {} -- [key] = true: direct sightings / deaths to broadcast
local lastMap

function Intel.ResetIntel(mapID)
  wipe(Intel.intel)
  wipe(Intel.mine)
  wipe(Intel.retry)
  wipe(Intel.allyArea)
  wipe(Intel.allyUnit)
  wipe(Intel.allyKeys)
  wipe(Intel.poiCache)
  wipe(Intel.corners)
  wipe(Intel.lastAnchor)
  Intel.cachedMap, lastMap, Intel.lastMapForRecord = mapID, mapID, mapID
  Intel.alliesAt = nil
end

function Intel.EnsureMap(mapID)
  if mapID ~= lastMap then Intel.ResetIntel(mapID) end
end

-- Which area names this battleground reports (for /hg intel and tuning).
function Intel.LogArea(mapID, area)
  if not area then return end
  local m = Intel.SavedAreas("areasSeen", mapID, true)
  if not m then return end
  if not m[area] then
    local n = 0
    for label, count in pairs(m) do
      if type(label) == "string" and Intel.SampleCount(count) then n = n + 1
      else m[label] = nil end
    end
    if n >= 60 then
      return
    end
  end
  m[area] = math.min((Intel.SampleCount(m[area]) or 0) + 1, 1e6)
end

-- When e died: the 0.25 s tick or combat log that saw it, not this scan,
-- which runs once a second. Resurrection waves are timed from it.
local function DiedAt(e, now)
  local at = e.diedAt
  if type(at) == "number" and at <= now and now - at < 35 then return at end
  return now
end

function Intel.Scan()
  local mapID = Intel.MapID()
  Intel.EnsureMap(mapID)
  Intel.RebuildAllies()
  if not mapID or not ns.enemies then
    return
  end
  local now = GetTime()
  Intel.lastMapForRecord = mapID
  local mx, my, marea, mhow, mextra, mnear = Intel.Guess(mapID, "player", Intel.myName, now)
  Intel.LogArea(mapID, Intel.MyArea())
  for key, e in pairs(ns.enemies) do
    if e.dead then
      local cur = Intel.intel[key]
      if cur and not cur.dead and Intel.Died(key, DiedAt(e, now)) then
        Intel.mine[key] = true
      end
    elseif e.unit then
      local x, y = Intel.UnitXY(mapID, e.unit)
      local yards = Intel.plain(e.yards) and type(e.yards) == "number" and e.yards >= 0 and e.yards or nil
      local recorded
      if x then
        recorded = Intel.Record(key, x, y, 3, Intel.myName, now, nil, "coords")
      elseif yards and yards <= 40 then
        -- Only a spell range proves how close the enemy is. Where it can be:
        -- your own position's uncertainty plus that distance.
        local how = mhow == "coords" and "nearby" or mhow
        local own = how == "recent" and mextra or how == "area" and 80 or 0
        recorded = Intel.Record(key, mx, my, own + yards, Intel.myName, now, marea, how, mnear)
      elseif e.plateUnit then
        -- A nameplate alone can be 60 yards or more away, beyond your own
        -- area: seen now, but no position.
        recorded = Intel.Record(key, nil, nil, 0, Intel.myName, now, nil, "unknown")
      end
      if recorded then
        Intel.mine[key] = true
        Intel.stats.mine = Intel.stats.mine + 1
      end
    end
  end
  -- A teammate may keep a distant enemy targeted. Only that enemy's own
  -- coordinates justify a position; the teammate's location does not.
  for unit, identity in pairs(Intel.allyKeys) do
    if unit ~= "player" then
      local target = ns.UnitTokens.target[unit]
      local key = ns.CanonUnit and ns.CanonUnit(target)
      local e = key and ns.enemies[key]
      if e and not e.dead then
        local ax, ay = Intel.UnitXY(mapID, target)
        if ax and Intel.Record(key, ax, ay, 3, Intel.ObserverLabel(identity), now, nil, "coords", nil, identity) then
          Intel.stats.ally = Intel.stats.ally + 1
        end
      end
    end
  end
  Intel.ScanFlags(mapID, now)
end

-- Named banner interactions prove the player was at that node when the
-- announcement arrived. The later faction-only ownership message does not.
-- English templates: Firelands broadcast_text 10199-10202, 10284-10287,
-- 45887-45894 and 45903-45910 (Arathi / Gilneas).
local NODE_ACTIONS = {
  "^(.+) has assaulted the (.-)!$",
  "^(.+) has defended the (.-)!$",
  "^(.+) claims the (.-)!",
}

function Intel.OnNodeChat(event, message)
  -- Only named enemies are recorded. The channel is the character's faction,
  -- which in cross-faction games is not the team, so it is not a filter.
  if not (event == "CHAT_MSG_BG_SYSTEM_ALLIANCE" or event == "CHAT_MSG_BG_SYSTEM_HORDE")
    or not Intel.plain(message) or type(message) ~= "string" or not ns.enemies then return end
  local mapID = Intel.MapID()
  local rules = Intel.RulesForMap(mapID)
  if not (rules and rules.capture and rules.capture.seconds) then return end
  local fallback
  if ns.LocalizedChat then message, fallback = ns.LocalizedChat(message, mapID) end
  local clean = message:gsub("|H[^|]+|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  local who, area
  for _, pattern in ipairs(NODE_ACTIONS) do
    who, area = clean:match(pattern)
    if who then break end
  end
  if not who or not area or area == "" then return end
  Intel.EnsureMap(mapID)
  Intel.RebuildAllies()
  if Intel.CombatAlly(who) ~= nil then return end
  local key = Intel.EnemyKey(who)
  if not key then return end
  local x, y = Intel.AreaXY(mapID, area)
  if not x and fallback and fallback ~= area then x, y = Intel.AreaXY(mapID, fallback) end
  if not Intel.ValidXY(x, y) then return end
  if Intel.Record(key, x, y, 10, ns.Locale:Get("battlegrounds.observations.battleground_announcement.632533"), GetTime(), area, "objective") then
    ns.enemies[key].dead = false
    Intel.stats.node = (Intel.stats.node or 0) + 1
  end
end

-- Swings and configured targeted casts prove proximity at the event time.
-- Periodic damage, projectiles and aura events can continue after the enemy
-- leaves, so arbitrary damage events cannot refresh intel.
local MELEE = { SWING_DAMAGE = true, SWING_MISSED = true }
-- The subevents that place a fighter (ns.CombatSightRadius); others skip
-- the guarded call (map/Driver.lua).
Intel.LOG_SUBEVENTS = { SWING_DAMAGE = true, SWING_MISSED = true, SPELL_CAST_SUCCESS = true,
  SPELL_DAMAGE = true, SPELL_MISSED = true }
function Intel.OnCombatLog()
  local _, sub, _, _, srcName, _, _, _, dstName, _, _, spellID = ns.PvPEvents.Log()
  local radius = MELEE[sub] and 8 or (ns.CombatSightRadius and ns.CombatSightRadius(sub, spellID))
  if not radius or not ns.enemies or not Intel.plain(srcName) or type(srcName) ~= "string"
    or not Intel.plain(dstName) or type(dstName) ~= "string" then
    return
  end
  Intel.RebuildAllies(1)
  local source, target = Intel.CombatAlly(srcName), Intel.CombatAlly(dstName)
  if source == false or target == false then return end -- an ambiguous participant
  if source and target or not (source or target) then return end -- need one teammate
  local unit = source or target
  local key = Intel.EnemyKey(source and dstName or srcName)
  local e = key and ns.enemies[key]
  if not e or e.dead then return end
  local mapID = Intel.MapID()
  if not mapID then return end
  local identity = Intel.allyKeys[unit]
  if mapID ~= Intel.lastMapForRecord then
    Intel.EnsureMap(mapID)
    Intel.RebuildAllies()
    if Intel.allyKeys[unit] ~= identity then return end
  end
  local observer = unit ~= "player" and identity or nil
  local label = observer and Intel.ObserverLabel(observer) or Intel.myName
  local now = GetTime()
  local x, y, area, how, extra, near = Intel.Guess(mapID, unit, observer or Intel.myName, now)
  if how == "recent" then
    radius = extra
  elseif how == "area" then
    radius = 80 + extra
  elseif how == "coords" then
    radius = radius + extra
  end
  local ex, ey
  if e.unit then ex, ey = Intel.UnitXY(mapID, e.unit) end
  if ex then
    x, y, area, how, radius, near = ex, ey, nil, "coords", 3, nil
  else
    how = how == "coords" and "nearby" or how
  end
  if Intel.Record(key, x, y, radius, label, now, area, how, near, observer) then
    Intel.stats.log = Intel.stats.log + 1
    if unit == "player" then
      Intel.mine[key] = true
    end
  end
end
