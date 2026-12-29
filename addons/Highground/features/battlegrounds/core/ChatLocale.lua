local _, ns = ...
-- Chat*.lua add recorded rows for every client language. The game's language
-- cannot change during a session, so only its rows are kept; the others go
-- into one shared table that keeps nothing.
local CLIENT = GetLocale and GetLocale() or "enUS"
local DISCARD = setmetatable({}, { __newindex = function() end })
ns.ChatLocaleData = setmetatable({}, { __index = function(_, locale)
  if locale ~= CLIENT then return DISCARD end
end })
local U = ns.Util
local patterns = {}
-- AreaTable identifiers let the client resolve nominative map names even
-- when an announcement uses a declined noun or a different plural form.
-- Source: jenascore/DBC-Maps-Vmaps-430, dbc/AreaTable.dbc (name field 11).
local AREAS = {
  ["irondeep mine"] = { 2957 }, ["coldtooth mine"] = { 2963 }, ["snowfall graveyard"] = { 3301 },
  farm = { 3420 }, blacksmith = { 3421 }, ["lumber mill"] = { 3422 }, mine = { 3423, 5452 }, stables = { 3424 },
  ["mage tower"] = { 3869 }, ["blood elf tower"] = { 3870 }, ["draenei ruins"] = { 3871 }, ["fel reaver ruins"] = { 3872 },
  workshop = { 4747 }, quarry = { 4748 }, docks = { 4749 }, hangar = { 4750 }, ["oil refinery"] = { 4751 },
  ["horde keep"] = { 4752 }, ["alliance keep"] = { 4753 }, lighthouse = { 5450 }, waterworks = { 5451 }, mines = { 5452 },
}

local function Clean(text)
  return text:gsub("|H[^|]+|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    :gsub("|3%-%d%((.-)%)", "%1"):gsub(" ", " "):gsub("%s+", " "):gsub("%s+([!！])", "%1")
end
local function Pattern(format)
  -- Korean grammatical suffixes can arrive unresolved or rendered as one
  -- of their alternatives. They never change the captured player's name.
  format = Clean(format)
  return "^" .. format:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    :gsub("%%%$n", "(.-)") .. "$"
end
local function Area(message, canonical, mapID)
  local nodes = ns.Timers and ns.Timers.nodes or {}
  local label
  for _, id in ipairs(AREAS[canonical] or {}) do
    local name = U.read(C_Map and C_Map.GetAreaInfo or GetAreaInfo, id)
    if type(name) == "string" and name ~= "" then
      if nodes[name] or mapID and ns.AreaXY(mapID, name) then return name end
      if mapID and not label then label = name end
    end
  end
  local best
  local lower = message:lower()
  for name in pairs(nodes) do
    if lower:find(name:lower(), 1, true) and (not best or #name > #best) then best = name end
  end
  return best or label
end

-- The enemy map can receive an announcement before timer nodes load, or
-- while timers are disabled. Keep its known objective key for positioning.
function ns.LocalizedChat(message, mapID)
  if type(message) ~= "string" or U.secret(message) then return message end
  message = Clean(message)
  local locale = CLIENT
  if not patterns[locale] then
    patterns[locale] = {}
    for _, row in ipairs(ns.ChatLocaleData[locale] or {}) do
      local function add(format)
        patterns[locale][#patterns[locale] + 1] = { Pattern(format), row[2], row[1]:find("$n", 1, true) ~= nil, row[3] }
      end
      add(row[1])
      if row[1]:find("|1", 1, true) then
        add((row[1]:gsub("|1([^;]+);[^;]+;", "%1")))
        add((row[1]:gsub("|1[^;]+;([^;]+);", "%1")))
      end
    end
  end
  for _, row in ipairs(patterns[locale]) do
    local name = message:match(row[1])
    if name then
      local area = row[2]:find("$AREA", 1, true) and (Area(message, row[4], mapID) or mapID and row[4])
      if not row[2]:find("$AREA", 1, true) or area then
        local normalized = row[2]:gsub("%$n", function() return row[3] and name or "" end)
          :gsub("%$AREA", function() return area or "" end)
        if mapID then return normalized, row[4] end
        return normalized
      end
    end
  end
  return message
end
