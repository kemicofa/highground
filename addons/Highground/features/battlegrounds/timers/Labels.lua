local _, ns = ...
local Timers = ns.Timers

---------------------------------------------------------------------------
-- Labels for the timer windows and map pins: team colours, and what to
-- call a graveyard (full name for rows and hovers, short one for pins).
---------------------------------------------------------------------------
local Theme = ns.Theme

-- Live colour of a team's side (unknown: the enemy's).
function Timers.TeamColor(team)
  return Timers.FACTION_COLOR[team] or Timers.FACTION_COLOR[Timers.Other(Timers.MyTeam())]
end

-- Team crests: the side a team plays in this match (cross-faction games
-- included), not the character's faction.
Timers.FACTION_ICON = { A = "Interface\\Icons\\PVPCurrency-Honor-Alliance", H = "Interface\\Icons\\PVPCurrency-Honor-Horde" }
Timers.FLAG_ICON = "Interface\\Icons\\INV_BannerPVP_03" -- the neutral flag
-- icon: a row's own picture, shown instead of the crest.
function Timers.FactionIcon(tex, team, icon)
  local path = icon or Timers.FACTION_ICON[team]
  if path then
    tex:SetTexture(path)
    tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  end
  tex:SetShown(path ~= nil)
  return path ~= nil
end

-- "|cffRRGGBB" of a theme colour (live table or token name).
function Timers.Hex(c)
  return Theme.Hex(type(c) == "string" and c or Theme.Token(c) or "text")
end

-- Alias of Theme.TipLine(tt, text, color[, wrap]), kept for the timer,
-- arena, flag and nearby windows.
Timers.TipLine = Theme.TipLine

-- The game's graveyard list for this map (name + spot), if it gives one.
Timers.GameGraveyards = function(mapID, refresh)
  if not mapID then
    return false
  end
  if not refresh then
    local cached = Timers.gameGYs[mapID]
    if cached or cached == false and GetTime() < (Timers.retryGraveyards or 0) then return cached end
  end
  local out, U = {}, ns.Util
  local list = U.read(C_DeathInfo and C_DeathInfo.GetGraveyardsForMap, mapID)
  if type(list) == "table" then
    for _, g in ipairs(list) do
      local p = Timers.plain(g) and type(g) == "table" and U.value(g.position)
      if type(p) == "table" then
        local x, y = p.x, p.y
        if type(x) == "nil" then x, y = U.call(p.GetXY, p) end
        if Timers.plain(x) and Timers.plain(y) and type(x) == "number" and type(y) == "number"
          and x >= 0 and x <= 1 and y >= 0 and y <= 1 and (x ~= 0 or y ~= 0) then
          local id, name = U.value(g.graveyardID), U.value(g.name)
          out[#out + 1] = { id = ns.Saved.Version(id),
            name = type(name) == "string" and name ~= "" and name or nil, x = x, y = y }
        end
      end
    end
  end
  if #out == 0 then Timers.retryGraveyards = GetTime() + 5 end
  Timers.gameGYs[mapID] = #out > 0 and out or false
  return Timers.gameGYs[mapID]
end

-- Saved graveyards that are no real spot: the old "map centre" placeholder
-- (v2.4.1), and the unplaced fallback (TeamGY) that earlier versions put on
-- the first landmark holding the word "graveyard", in any language.
function Timers.DropPlaceholders(learned)
  local fallback = {}
  for _, word in ipairs(ns.Locale:Variants("battlegrounds.graveyards.graveyard.2b11fa")) do fallback[word:lower()] = true end
  for i = #(learned or {}), 1, -1 do
    local g = learned[i]
    if type(g) ~= "table" or not g.exact and (g.x == 0.5 and g.y == 0.5
      or not g.fromPlace and type(g.label) == "string" and fallback[g.label:lower()]) then
      table.remove(learned, i)
    end
  end
end

-- Flag maps: graveyards named by side. Each team's base -> "<side> base",
-- between them -> "mid" (or "mid, <side> side" when clearly on one half).
function Timers.SideName(g)
  local rules = Timers.Rules()
  local sides = rules.map and rules.map.sides
  if not sides then
    return nil
  end
  if not g.x then
    return rules.graveyards and rules.graveyards.single and g.team and (ns.Locale:Format("battlegrounds.labels.value1_base.82e0a9", { value1 = sides[g.team] })) or nil
  end
  local bases, m = rules.map.bases, Timers.MapID()
  local ax, ay, hx, hy
  if bases and ns.AreaXY and m then
    ax, ay = ns.AreaXY(m, bases.A)
    hx, hy = ns.AreaXY(m, bases.H)
  end
  if not (ax and hx) then
    return nil
  end
  local dA = math.sqrt((g.x - ax) ^ 2 + (g.y - ay) ^ 2)
  local dH = math.sqrt((g.x - hx) ^ 2 + (g.y - hy) ^ 2)
  local span = math.sqrt((ax - hx) ^ 2 + (ay - hy) ^ 2)
  if math.min(dA, dH) <= span * 0.25 then
    return ns.Locale:Format("battlegrounds.labels.value1_base.82e0a9", { value1 = sides[dA < dH and "A" or "H"] })
  end
  if math.abs(dA - dH) <= span * 0.15 then
    return ns.Locale:Get("battlegrounds.map.mid")
  end
  return ns.Locale:Format("battlegrounds.labels.mid_value2_side.234354", { value2 = sides[dA < dH and "A" or "H"] })
end

local ROUGH_WORDS = { ["?"] = true, mid = true, north = true, ["north-east"] = true, east = true,
  ["south-east"] = true, south = true, ["south-west"] = true, west = true, ["north-west"] = true }

-- What to call a graveyard: base/node name > the game's graveyard name >
-- a real area name > side of a flag map > rough compass > "".
function Timers.GYName(g)
  if g.configured then return g.label end
  if g.node then
    return g.node
  end
  if g.x then
    local list = Timers.GameGraveyards(Timers.MapID())
    local best, bestD
    for _, gg in ipairs(list or {}) do
      local d = (gg.x - g.x) ^ 2 + (gg.y - g.y) ^ 2
      if gg.name and (not bestD or d < bestD) then
        best, bestD = gg.name, d
      end
    end
    if best and bestD <= 0.06 ^ 2 then
      return best
    end
  end
  if g.label and g.label ~= "graveyard" and not g.fromPlace then
    return g.label
  end
  -- next to a map landmark (a base / node): its name
  local near = g.x and Timers.Place(g.x, g.y)
  if near and not ROUGH_WORDS[near] then
    return near
  end
  local side = Timers.SideName(g)
  if side then
    return side
  end
  if g.x then
    return ns.Intel and ns.Intel.PlaceLabel(near) or near
  end
  return ""
end
ns.Test = ns.Test or {}
ns.Test.GYName = Timers.GYName

-- Pins use compact names; identity matching, timer rows and hover text keep
-- the full name. BG-specific abbreviations live with the battleground rules.
local GY_MAP_WORDS = ns.Localization.Define({ graveyard = "", alliance = "A", horde = "H", starting = ns.Locale:Get("highground.tourview.start.952f37"), middle = ns.Locale:Get("battlegrounds.labels.mid.9a6af7") }, { starting = "highground.tourview.start.952f37", middle = "battlegrounds.labels.mid.9a6af7" })
function Timers.GYMapName(g)
  local name = (Timers.GYName(g) or ""):gsub("%a+", function(word)
    return GY_MAP_WORDS[word:lower()] or word
  end):gsub("%s+", " "):match("^%s*(.-)%s*$")
  local config = Timers.Rules().graveyards
  local labels = config and config.mapLabels
  return labels and labels[name:lower()] or name
end
