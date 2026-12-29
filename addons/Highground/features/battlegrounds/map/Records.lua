local _, ns = ...
local Intel = ns.Intel

---------------------------------------------------------------------------
-- Intel records
---------------------------------------------------------------------------

-- One record per enemy, rewritten in place on each sighting or death.
local function Store(key, x, y, r, t, by, area, how, near, dead, observerKey)
  local it = Intel.intel[key] or {}
  Intel.intel[key] = it
  it.observerKey = observerKey
  it.x, it.y, it.r, it.t, it.by, it.area, it.how, it.near, it.dead = x, y, r, t, by, area, how, near, dead
end

-- Keep the best info per enemy: newer wins; at about the same moment a
-- located sighting wins, then the tighter radius. A melee range to an
-- unlocated observer gives no map accuracy. Death needs a later sighting.
-- near: for how == "recent", the anchored area the observer just left.
function Intel.Record(key, x, y, r, by, seenAt, area, how, near, observerKey)
  if not (x or area or how == "unknown") then
    return
  end
  local cur = Intel.intel[key]
  local latest = seenAt
  if cur then
    if cur.dead and seenAt <= cur.t then
      return
    end
    if not cur.dead then
      -- A fresher but less precise report still proves the enemy was alive.
      latest = math.max(cur.aliveAt or cur.t, seenAt)
      cur.aliveAt = latest
      if latest > seenAt + 1 then
        return
      end
      if math.abs(cur.t - seenAt) <= 1 then
        local currentRadius = cur.x and cur.r or math.huge
        local radius = x and r or math.huge
        if currentRadius < radius or (currentRadius == radius and cur.t > seenAt) then return end
        -- A teammate targeting the same enemy must not cancel our direct
        -- report in this scan. A newer or more precise report still wins.
        if currentRadius == radius and cur.t == seenAt and observerKey and Intel.mine[key] then return end
      end
    end
  end
  local wasDead = cur and cur.dead
  Store(key, x, y, r, seenAt, by, area, how, near, nil, observerKey)
  Intel.intel[key].aliveAt = latest
  if observerKey or by ~= Intel.myName then Intel.mine[key] = nil end
  if how == "recent" then
    Intel.stats.recent = (Intel.stats.recent or 0) + 1
  end
  -- Clicking a banner after resurrection does not locate the spirit guide.
  -- Unlocated sightings go too: with one graveyard per faction the timers
  -- need no position.
  if ns.OnEnemySighted and how ~= "objective" then
    -- zone-wide area names don't identify a graveyard
    local named = area and not Intel.IsZoneName(Intel.lastMapForRecord, area) and area or nil
    -- A recently left anchor is a guess, not evidence of a graveyard.
    if how == "recent" then x, y, named = nil, nil, nil end
    ns.OnEnemySighted(key, x, y, seenAt, wasDead, named)
  end
  return true
end
ns.Test = ns.Test or {}
ns.Test.RecordSighting = Intel.Record

-- Reports of one death within this many seconds are the same death.
Intel.SAME_DEATH = 5
function Intel.Died(key, t)
  local cur = Intel.intel[key]
  local e = ns.enemies and ns.enemies[key]
  local alive = cur and (cur.aliveAt or (not cur.dead and cur.t))
  if alive and t < alive then return end
  -- The group may have missed the revival between two separate deaths.
  if not (cur and cur.dead) or t - cur.t > Intel.SAME_DEATH then
    Store(key, nil, nil, nil, t, nil, nil, nil, nil, true)
    Intel.mine[key] = nil
    if e and (not e.lastDeath or t - e.lastDeath > Intel.SAME_DEATH) then
      e.lastDeath = t -- resurrection-wave estimation
    end
    return true
  elseif t < cur.t and cur.t - t <= Intel.SAME_DEATH then
    -- The same death, reported earlier than first heard (a teammate's exact
    -- time after an older client's arrival time): waves count from the
    -- earliest, unless a wave was already voted from the later one.
    cur.t = t
    if e and e.lastDeath and e.lastDeath > t and e.lastDeath - t <= Intel.SAME_DEATH and e.voted ~= e.lastDeath then
      e.lastDeath = t
    end
  end
end

-- Read each member once. Use their identity for locations and the current
-- token for game APIs. A false alias means more than one teammate fits.
Intel.allyUnit, Intel.allyKeys = {}, {}
local firstUnits, labels = {}, {}
local function Alias(index, name, unit)
  if not name then return end
  if index[name] == nil then index[name] = unit
  elseif index[name] ~= unit then index[name] = false end
end

function Intel.RebuildAllies(maxAge)
  local now = GetTime()
  if maxAge and Intel.alliesAt and now >= Intel.alliesAt and now - Intel.alliesAt < maxAge then return end
  Intel.alliesAt = now
  local index, keys = Intel.allyUnit, Intel.allyKeys
  wipe(index)
  wipe(keys)
  wipe(firstUnits)
  wipe(labels)
  local units, n = ns.UnitTokens.Group()
  for i = 0, n do
    local unit = i == 0 and "player" or units[i]
    local key = ns.UnitTokens.UnitKey(unit)
    -- In a raid the player's own character has a second token.
    if key and not index[key] then
      keys[unit], index[key] = key, unit
      local short = key:match("^[^-]+")
      Alias(index, short, unit)
      if ns.GAME == "forever" then Alias(firstUnits, ns.Core.FirstName(short), unit) end
    end
  end
  -- A complete character name takes priority over a Forever first name.
  for name, unit in pairs(firstUnits) do
    if index[name] == nil then index[name] = unit end
  end
end

function Intel.AllyUnits(maxAge)
  if maxAge then Intel.RebuildAllies(maxAge) end
  return Intel.allyUnit
end
ns.AllyUnits = Intel.AllyUnits

-- Group messages can precede the roster. A known alias must be unique.
function Intel.ObserverKey(name)
  if type(name) ~= "string" or not Intel.plain(name) or name == "" or name:sub(1, 1) == "-" then return end
  local unit = Intel.allyUnit[name]
  if unit == false then return end
  return unit and Intel.allyKeys[unit] or ns.Core.Canon(name)
end

function Intel.ObserverLabel(key)
  if not Intel.alliesAt then Intel.RebuildAllies() end
  local label = labels[key]
  if label then return label end
  local short = key:match("^[^-]+")
  local unit = Intel.allyUnit[short]
  if unit == false or unit and Intel.allyKeys[unit] ~= key then label = ns.Core.DisplayName(key, true)
  else label = short end
  labels[key] = label
  return label
end

-- Cache only unambiguous aliases from a complete, live scoreboard. While
-- it is loading, resolve each name against what is available right now.
local keyCache, enemyNames, hasRoster = {}, {}, false
function ns.MapRosterChanged()
  if ns.Flags then ns.Flags.RosterChanged() end
  wipe(keyCache)
  wipe(enemyNames)
  hasRoster = ns.enemies and next(ns.enemies) ~= nil
  if hasRoster then
    for key in pairs(ns.enemies) do
      local short = key:match("^[^-]+")
      if short then enemyNames[short] = true end
      local first = ns.GAME == "forever" and ns.Core.FirstName(short)
      if first then enemyNames[first] = true end
    end
  end
  for key in pairs(Intel.intel) do
    if not hasRoster or not ns.enemies[key] then Intel.intel[key], Intel.mine[key] = nil, nil end
  end
end

-- Roster membership can change between two events. A full name must match
-- that realm. Resolve a short name only when it is still unambiguous.
function Intel.EnemyKey(name)
  local e = ns.enemies
  if not e or not Intel.plain(name) or type(name) ~= "string" or name == "" then return end
  if e[name] then return name end
  if keyCache[name] and e[keyCache[name]] then return keyCache[name] end
  if name:find("-", 1, true) then
    local k = ns.Core.Canon and ns.Core.Canon(name)
    return k and e[k] and k or nil
  end
  local found, first
  for key, v in pairs(e) do
    if v.display == name or key:match("^[^-]+") == name then
      if found then return nil, true end
      found = key
    elseif ns.GAME == "forever" and ns.Core.FirstName(v.display) == name then
      first = first == nil and key or false
    end
  end
  if found then
    if hasRoster then keyCache[name] = found end
    return found
  end
  if first == false then return nil, true end
  if first then
    local member, ambiguous = ns.UnitTokens.Member(name)
    if not member and not ambiguous then return first end
    return nil, true
  end
end
ns.EnemyKeyByName = Intel.EnemyKey

-- A combat name may belong to either side. Do not assign a position if
-- both teams could match. Keep the usual lookup constant-time mid-fight.
function Intel.CombatAlly(name)
  local unit = Intel.allyUnit[name]
  if unit == nil then
    if ns.enemies[name] or not name:find("%-.*%s") then return end
    name = ns.Core.Canon(name)
    unit = Intel.allyUnit[name]
  end
  if unit and (ns.enemies[name] or enemyNames[name]) then return false end
  if unit and not hasRoster then
    local key, ambiguous = Intel.EnemyKey(name)
    if key or ambiguous then return false end
  end
  return unit
end
