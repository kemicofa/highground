local _, ns = ...
local Intel = ns.Intel
local Util = ns.Util

---------------------------------------------------------------------------
-- Areas: sub-zone names and where they are on the map
---------------------------------------------------------------------------
Intel.poiCache = {}
-- Maps without landmarks (Silvershard, some Retail maps) are asked again
-- after a short wait instead of on every lookup; AREA_POIS_UPDATED clears it.
local EMPTY, EMPTY_RETRY = {}, 2
function Intel.Landmarks(mapID)
  local cached = Intel.poiCache[mapID]
  if cached == EMPTY then
    if GetTime() < (Intel.poiEmptyUntil or 0) then return EMPTY end
  elseif cached then
    return cached
  end
  local list = {}
  if C_AreaPoiInfo and C_AreaPoiInfo.GetAreaPOIForMap and C_AreaPoiInfo.GetAreaPOIInfo then
    local ids = Util.call(C_AreaPoiInfo.GetAreaPOIForMap, mapID)
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
      local info = Util.call(C_AreaPoiInfo.GetAreaPOIInfo, mapID, id)
      if type(info) == "table" and Intel.plain(info.name) and type(info.name) == "string" and info.name ~= "" and info.position
        and Intel.ValidXY(info.position.x, info.position.y) then
        list[#list + 1] = { name = info.name, x = info.position.x, y = info.position.y }
      end
    end
  end
  if #list > 0 then
    Intel.poiCache[mapID] = list
  else
    Intel.poiCache[mapID], Intel.poiEmptyUntil = EMPTY, GetTime() + EMPTY_RETRY
  end
  return list
end

-- Positions belong to the active client's battleground configuration.
-- Do not reuse them while a different map is open or loading.
function Intel.RulesForMap(mapID)
  local bg = ns.GetBG()
  if not bg then return nil end
  local matches = false
  for _, id in ipairs(bg.ui or {}) do
    if id == mapID then matches = true; break end
  end
  if not matches then return nil end
  return ns.GetBGRules() or bg.rules
end

-- Lower-case names that mean "the battleground in general" (no sub-zone): the open
-- middle in Eye of the Storm / Warsong Gulch, roads elsewhere -> centre.
-- Checked for every sighting: compare each name as it is read, without a
-- list, and ask for the map info (a new table) last.
local function ZoneMatch(name, key)
  if not Intel.plain(name) or type(name) ~= "string" or name == "" then return false end
  name = name:lower()
  return name == key or name:find(key, 1, true) ~= nil or key:find(name, 1, true) ~= nil
end
local function ZoneKey(mapID, key, bg)
  if ZoneMatch(bg and (bg.gameName or bg.name), key) or ZoneMatch(GetZoneText and GetZoneText(), key)
    or ZoneMatch(GetRealZoneText and GetRealZoneText(), key) or ZoneMatch((Util.call(GetInstanceInfo)), key) then
    return true
  end
  local info = mapID and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
  return ZoneMatch(info and info.name, key) or key == ""
end
-- Sightings and timers ask about the same few names several times a
-- second. Answers are kept per map and battleground, once both are known.
local zoneKeys, zoneMap, zoneBG, zoneCount = {}, nil, nil, 0
function Intel.IsZoneKey(mapID, key)
  local bg = ns.GetBG()
  if mapID ~= zoneMap or bg ~= zoneBG or zoneCount >= 256 then
    wipe(zoneKeys)
    zoneMap, zoneBG, zoneCount = mapID, bg, 0
  end
  local cached = mapID and bg and type(key) == "string" and not Util.secret(key)
  if cached and zoneKeys[key] ~= nil then return zoneKeys[key] end
  local answer = ZoneKey(mapID, key, bg)
  if cached then zoneKeys[key], zoneCount = answer, zoneCount + 1 end
  return answer
end
-- IsZoneKey for an area name in any case (nil is not a zone name).
function Intel.IsZoneName(mapID, area)
  return area ~= nil and Intel.IsZoneKey(mapID, area:lower())
end
ns.IsZoneName = Intel.IsZoneName

-- The spirit healer you would release to, from the death system: your
-- graveyard when dead, the nearest one while alive if the client answers.
Intel.src = { releaseAlive = 0, releaseDead = 0 }
function Intel.DeathPos(fn, mapID)
  local f = C_DeathInfo and C_DeathInfo[fn]
  if not (f and mapID) then
    return nil
  end
  local pos = Util.call(f, mapID)
  if type(pos) == "table" then
    local x, y = pos.x, pos.y
    if type(x) == "nil" and pos.GetXY then
      x, y = Util.call(pos.GetXY, pos)
    end
    if Intel.ValidXY(x, y) then
      return x, y
    end
  end
end
function Intel.ReleaseXY(mapID)
  local x, y = Intel.DeathPos("GetDeathReleasePosition", mapID)
  if x then
    local k = UnitIsDeadOrGhost("player") and "releaseDead" or "releaseAlive"
    Intel.src[k] = Intel.src[k] + 1
  end
  return x, y
end
ns.ReleaseXY = Intel.ReleaseXY

-- Exact landmarks take priority. A partial place name (Mine / Mines) may
-- identify one point, never the first of several different matches.
local function MatchPoint(key, points, nodes)
  local match
  for _, point in ipairs(points) do
    local node = point
    if nodes then node = point.node end
    if node and node.name and Intel.ValidXY(node.x, node.y) then
      local n = node.name:lower()
      if key == n then return node.x, node.y end
      if key:find(n, 1, true) or n:find(key, 1, true) then
        if match == nil then match = node
        elseif match and (match.x ~= node.x or match.y ~= node.y) then match = false end
      end
    end
  end
  if match then return match.x, match.y end
end

-- A bad saved bucket must not interrupt the scan. Reads never create data.
function Intel.SavedAreas(field, mapID, create)
  local db = Intel.DB()
  if not db or not mapID then return end
  local maps = db[field]
  if type(maps) ~= "table" or maps == db then
    if not create then return end
    maps = {}
    db[field] = maps
  end
  local entries = maps[mapID]
  if type(entries) ~= "table" or entries == maps or entries == db then
    if not create then return end
    entries = {}
    maps[mapID] = entries
  end
  return entries
end

local function Anchor(entries, key)
  local a = entries and entries[key]
  if type(a) == "table" and Intel.ValidXY(a[1], a[2]) then return a end
end

function Intel.SampleCount(n)
  return type(n) == "number" and n > 0 and n % 1 == 0 and n or nil
end

function Intel.AreaXY(mapID, area)
  if not mapID or not Intel.plain(area) or type(area) ~= "string" or area == "" then
    return nil
  end
  local key = area:lower()
  -- Legacy anchors included guessed flag-room samples from dropped-flag
  -- pickups. Keep that saved data untouched, but do not reuse its positions.
  local l = Anchor(Intel.SavedAreas("observedAnchors", mapID), key)
  if l then
    return l[1], l[2], "learned"
  end
  local x, y = MatchPoint(key, Intel.Landmarks(mapID))
  if x then return x, y, "landmark" end
  local rules = Intel.RulesForMap(mapID)
  local map = rules and rules.map
  local r = map and map.anchors and map.anchors[key]
  if r then
    return r[1], r[2], "rough"
  end
  -- Reuse configured capture points when live landmarks are unavailable.
  -- Only the control node locates the area; the graveyard itself does not.
  -- Use the same name matching as live POIs (e.g. Mine / Mines).
  local nodes = rules and rules.graveyards and rules.graveyards.nodes
  if nodes then
    x, y = MatchPoint(key, nodes, true)
    if x then return x, y, "rough" end
  end
  if map and map.zoneCenter and Intel.IsZoneKey(mapID, key) then
    return map.zoneCenter[1], map.zoneCenter[2], "centre"
  end
end
ns.AreaXY = Intel.AreaXY

-- Learned spots are running averages of the player's known flag position
-- in that area. A pickup anywhere on the map cannot locate a flag room.
function Intel.LearnAnchor(mapID, area, x, y)
  if not Intel.plain(area) or type(area) ~= "string" or area == "" or not Intel.ValidXY(x, y) then return end
  local entries = Intel.SavedAreas("observedAnchors", mapID, true)
  if not entries then return end
  local key = area:lower()
  local a = Anchor(entries, key)
  if a then
    local n = math.min(Intel.SampleCount(a[3]) or 1, 30)
    a[1], a[2], a[3] = (a[1] * n + x) / (n + 1), (a[2] * n + y) / (n + 1), n + 1
  else
    entries[key] = { x, y, 1 }
  end
  Intel.stats.learned = Intel.stats.learned + 1
end

function Intel.MyArea()
  local a = Util.read(GetSubZoneText)
  if type(a) ~= "string" or a == "" then a = Util.read(GetMinimapZoneText) end
  return type(a) == "string" and a ~= "" and a or nil
end
ns.MyArea = Intel.MyArea

Intel.myName = UnitName("player")
Intel.allyArea = {} -- [character key] = { area, t } from their broadcasts
function Intel.AllyArea(name, unit)
  if not next(Intel.allyArea) then return end
  Intel.RebuildAllies(1)
  local key
  if unit then key = Intel.allyKeys[unit] else key = Intel.ObserverKey(name) end
  local a = key and Intel.allyArea[key]
  local age = a and GetTime() - a.t
  return age and age >= 0 and age < 15 and a.area or nil
end

-- Where a unit is: coordinates if available, else its area (+ anchor).
-- A resurrection destination is not the unit's current location. Timers
-- query ReleaseXY separately when they actually need a spirit guide.
function Intel.Locate(mapID, unit, name)
  local x, y = Intel.UnitXY(mapID, unit)
  if x then
    return x, y, nil, "coords"
  end
  local area
  if unit == "player" then area = Intel.MyArea() else area = Intel.AllyArea(name, unit) end
  local ax, ay
  if area then
    ax, ay = Intel.AreaXY(mapID, area)
  end
  return ax, ay, area, ax and "area" or "unknown"
end
ns.Locate = Intel.Locate

-- Map-only inference on top of Locate. Timers keep using Locate: a guess
-- here must never pass for a resurrection graveyard.
--   * A teammate without Highground (no area broadcast) who is in group range
--     of you is in your area.
--   * An observer in a broad or unanchored area (roads, "Arathi Basin",
--     "Twin Peaks") just left the last anchored area they were in; for a
--     few seconds that anchor is a fair guess, with a growing radius.
Intel.RECENT = 15 -- seconds a left anchor still locates its observer
Intel.lastAnchor = {} -- [observer name] = { x, y, area, t }

function Intel.NearPlayer(unit)
  if not unit or unit == "player" then
    return false
  end
  if UnitInRange then
    local inRange, checked = Util.call(UnitInRange, unit)
    if Intel.plain(inRange) and Intel.plain(checked) and checked then
      return inRange and true or false
    end
  end
  if CheckInteractDistance then
    if Util.read(CheckInteractDistance, unit, 4) then -- ~28 yards
      return true
    end
  end
  return false
end

function Intel.Guess(mapID, unit, name, now)
  local x, y, area, how = Intel.Locate(mapID, unit, name)
  local radius = 0
  if not area and how == "unknown" and Intel.NearPlayer(unit) then
    x, y, area, how = Intel.Locate(mapID, "player", Intel.myName)
    unit, name, radius = "player", Intel.myName, 40
  end
  if Util.read(UnitIsDeadOrGhost, unit) then
    Intel.lastAnchor[name or ""] = nil -- a resurrection breaks the trail
  elseif how == "area" and area and not Intel.IsZoneName(mapID, area) then
    local last = Intel.lastAnchor[name or ""] or {}
    last.x, last.y, last.area, last.t = x, y, area, now
    Intel.lastAnchor[name or ""] = last
  elseif not x and name then
    local last = Intel.lastAnchor[name]
    local age = last and now - last.t
    if age and age >= 0 and age <= Intel.RECENT then
      return last.x, last.y, area, "recent", radius + 80 + 7 * age, last.area
    end
  end
  return x, y, area, how, radius
end

-- Text for a spot: its area name, else nearest landmark, else compass.
-- Compass tokens are also used by graveyard matching and v3 timing reports.
-- Translate only when rendering them.
local DIRECTIONS = ns.Localization.Define({}, {
  north = "battlegrounds.map.north", ["north-east"] = "battlegrounds.map.northeast",
  east = "battlegrounds.map.east", ["south-east"] = "battlegrounds.map.southeast",
  south = "battlegrounds.map.south", ["south-west"] = "battlegrounds.map.southwest",
  west = "battlegrounds.map.west", ["north-west"] = "battlegrounds.map.northwest", mid = "battlegrounds.map.mid",
})
function Intel.PlaceLabel(name)
  return DIRECTIONS[name] or name
end
local COMPASS = { "north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west" }
function Intel.Place(x, y)
  if not x then
    return "?"
  end
  local mapID = Intel.MapID()
  local best, bestD
  for _, l in ipairs(mapID and Intel.Landmarks(mapID) or {}) do
    local d = (l.x - x) ^ 2 + (l.y - y) ^ 2
    if not bestD or d < bestD then
      best, bestD = l.name, d
    end
  end
  if best and bestD < 0.15 ^ 2 then
    return best
  end
  local dx, dy = x - 0.5, 0.5 - y
  if dx * dx + dy * dy < 0.1 ^ 2 then
    return "mid"
  end
  local angle = math.deg(math.atan2(dx, dy)) % 360
  return COMPASS[math.floor((angle + 22.5) / 45) % 8 + 1]
end
ns.Place = Intel.Place
