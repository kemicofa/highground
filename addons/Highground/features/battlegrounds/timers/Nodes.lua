local _, ns = ...
local Timers = ns.Timers

---------------------------------------------------------------------------
-- Base captures (map POIs)
---------------------------------------------------------------------------
-- Contested icons (textureIndex) on this client, as used by Capping.
local CONTESTED = {
  [4] = "A", [14] = "H", [9] = "A", [12] = "H", [17] = "A", [19] = "H", [22] = "A", [24] = "H",
  [27] = "A", [29] = "H", [32] = "A", [34] = "H", [37] = "A", [39] = "H", [137] = "A", [139] = "H",
  [142] = "A", [144] = "H", [147] = "A", [149] = "H", [152] = "A", [154] = "H", [208] = "A",
  [209] = "H", [213] = "A", [214] = "H", [218] = "A", [219] = "H",
}
-- Owned icons for the 5-state node families (neutral, A-contested,
-- A-owned, H-contested, H-owned): mine, lumber, blacksmith, farm, stables,
-- workshop, hangar, docks, refinery.
local OWNED = { [2] = "H", [3] = "A" }
local NEUTRAL = {}
for _, base in ipairs({ 16, 21, 26, 31, 36, 136, 141, 146, 151 }) do
  NEUTRAL[base] = true
  OWNED[base + 2], OWNED[base + 4] = "A", "H"
end

-- "X has assaulted the stables!": X's team, keyed by lowercase node name.
-- Cross-faction games can draw the contested icon (and announce) by the
-- assaulter's character faction; the assaulter's actual team wins.
Timers.chatAssault = {}
Timers.chatTaken = {} -- [lowercase node name] = time of "The Horde has taken the X!"
local ASSAULTS = { "^(.+) has assaulted the (.-)!", "^(.+) claims the (.-)!" }
-- Darkspear Islands says "The Alliance has taken control of the Ruins!".
local TAKEN = { "^The (%a+) has taken the (.-)!", "^The (%a+) has taken control of the (.-)!" }
local CHAT_WINDOW = 10
local TAKEN_WINDOW = 3

local function NodeNamed(area)
  for name, n in pairs(Timers.nodes) do
    if name:lower() == area then return n end
  end
end

local function StartClock(n, at)
  local duration = at and Timers.CapTime()
  n.capStart, n.capEnd = at, duration and at + duration
end

function Timers.OnNodeChat(event, msg)
  if type(msg) ~= "string" or not Timers.plain(msg) then return end
  if ns.LocalizedChat then msg = ns.LocalizedChat(msg, Timers.currentMap) end
  msg = msg:gsub("|H[^|]+|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  local taken
  for _, pattern in ipairs(TAKEN) do
    taken = select(2, msg:match(pattern))
    if taken then break end
  end
  local defended = not taken and msg:match("^.+ has defended the (.-)!")
  if taken or defended then
    local key, now = (taken or defended):lower(), GetTime()
    Timers.chatAssault[key], Timers.chatTaken[key] = nil, taken and now or nil
    local n = NodeNamed(key)
    if n and n.assault then
      -- Stop the countdown immediately. Wait for ownership on the map
      -- before assigning a graveyard or learning a duration.
      n.resolution = taken and "taken" or "defended"
      n.capEnd = nil
    end
    return
  end
  local who, area
  for _, pattern in ipairs(ASSAULTS) do
    who, area = msg:match(pattern)
    if who then break end
  end
  if not who or not area or area == "" then return end
  if ns.LearnCapture then ns.LearnCapture(who) end
  local team = Timers.TeamOfName(who)
  area = area:lower()
  local now, n = GetTime(), NodeNamed(area)
  -- A system announcement dates the assault even if the player is not
  -- listed yet. Only a known participant can override the icon's side.
  if n and n.assault and not n.resolution and n.contestedAt and now - n.contestedAt <= CHAT_WINDOW then
    if team then n.assault = team end
    if not n.capStart then StartClock(n, now) end
    return
  end
  local pending = Timers.chatAssault[area]
  if pending and pending.who == who and now - pending.at <= CHAT_WINDOW then
    pending.team = team or pending.team
  else
    Timers.chatAssault[area] = { who = who, team = team, at = now }
  end
end

-- The base an area name (your subzone) belongs to: "Gold Mine" for the
-- Mine, "Farm" for the Farm.
-- Base and area names repeat on every refresh (each base against each
-- sighting): their lower-case forms are kept, at most 512.
local lowered, loweredCount = {}, 0
local function Lower(text)
  local low = lowered[text]
  if not low then
    if loweredCount >= 512 then wipe(lowered); loweredCount = 0 end
    low = text:lower()
    lowered[text], loweredCount = low, loweredCount + 1
  end
  return low
end
function Timers.NodeForArea(area)
  if type(area) ~= "string" or area == "" or ns.Util.secret(area) then return nil end
  local key = Lower(area)
  for name in pairs(Timers.nodes) do
    local n = Lower(name)
    if n == key or key:find(n, 1, true) or n:find(key, 1, true) then return name end
  end
end
ns.NodeForArea = Timers.NodeForArea

local function BeginAssault(n, icon, now)
  local key = Lower(n.name)
  local said = Timers.chatAssault[key]
  Timers.chatAssault[key], Timers.chatTaken[key] = nil, nil
  if said and now - said.at > CHAT_WINDOW then said = nil end
  n.assault = said and (said.team or Timers.TeamOfName(said.who)) or icon
  n.iconAssault, n.contestedAt, n.resolution = icon, now, nil
  -- A first glimpse of a contested icon has no known start. A different
  -- icon or a matching announcement establishes one.
  StartClock(n, said and said.at or n.observed and now or nil)
  n.holdEnd, n.resetEnd = nil, nil
  Timers.InvalidateNode(n)
end

-- A battleground whose icons differ from the shared families lists its own
-- states (rules.capture.icons); those win over the tables above.
local NONE = {}
local function Icons()
  local capture = Timers.Rules().capture
  return capture and capture.icons
end

function Timers.AssaultOf(info)
  local capture, icons, index = Timers.Rules().capture, Icons(), info.textureIndex or -1
  if icons then
    local team = (icons.contested or NONE)[index]
    if team or (icons.owned or NONE)[index] or (icons.neutral or NONE)[index] then return team end
  end
  local atlases = capture and capture.contestedAtlases
  return CONTESTED[index] or (atlases and atlases[info.atlasName])
end

function Timers.OwnerOf(info)
  local icons, index = Icons(), info.textureIndex or -1
  if icons then
    if (icons.neutral or NONE)[index] then return nil end
    if (icons.owned or NONE)[index] then return icons.owned[index] end
  end
  if NEUTRAL[index] then
    return nil
  end
  if info.factionID and Timers.FACTION_TEAM[info.factionID] then
    return Timers.FACTION_TEAM[info.factionID]
  end
  if info.textureIndex and OWNED[info.textureIndex] then
    return OWNED[info.textureIndex]
  end
  local d = info.description
  if type(d) == "string" then
    if d:find("Alliance") then
      return "A"
    elseif d:find("Horde") then
      return "H"
    end
  end
end

function Timers.HasGraveyard(name, info)
  local config = Timers.Rules().graveyards
  if not config or config.mode == "none" then return false end
  local lname = name:lower()
  for _, word in ipairs(config.exclude or {}) do
    if lname:find(word:lower(), 1, true) then return false end
  end
  local position = info and info.position
  for _, g in ipairs(config.nodes or {}) do
    local control = g.node
    if control and (lname == control.name:lower() or (position and control.x
      and (position.x - control.x) ^ 2 + (position.y - control.y) ^ 2 < 0.035 ^ 2)) then
      return true
    end
  end
  if config.mode == "all" then return true end
  local icon = info and info.textureIndex
  if Timers.plain(icon) and type(icon) == "number" then
    for _, base in ipairs(config.iconFamilies or {}) do
      if icon >= base and icon <= base + 4 then return true end
    end
  end
  for _, word in ipairs(config.names or {}) do
    if lname:find(word:lower(), 1, true) then return true end
  end
  return false
end
ns.Test = ns.Test or {}
ns.Test.HasGraveyard = Timers.HasGraveyard

function Timers.InvalidateNode(n)
  for _, g in ipairs(Timers.gys) do
    if Timers.AtNode(g, n) then
      Timers.ClearWave(g)
      if g.controlNode then g.team = n.owner end
      for guid, guide in pairs(Timers.guideGY) do
        if guide == g then Timers.guideGY[guid] = nil end
      end
    end
  end
end

function Timers.NodeGY(n, team)
  if Timers.ConfiguredGYs() then
    for _, g in ipairs(Timers.gys) do
      if g.controlNode and Timers.AtNode(g, n) then return g end
    end
    return nil
  end
  -- A graveyard already named after the base (saved from an earlier match
  -- at the spirit healer, away from the base icon) is the same graveyard.
  for _, g in ipairs(Timers.gys) do
    if not g.configured and g.label and g.label:lower() == n.name:lower() then return g end
  end
  -- Another base's graveyard nearby is not this one: Alterac Valley's
  -- Stormpike Graveyard and Aid Station stand 0.07 apart.
  return Timers.GetGY(nil, n.x, n.y, nil, n.name, n.name) or Timers.GetGY(team, n.x, n.y, true, n.name, n.name)
end

function Timers.NodeCaptured(n, team, t)
  if n.owner ~= team then Timers.stats.caps = Timers.stats.caps + 1 end
  n.owner = team
  local capture = Timers.Rules().capture
  n.holdEnd = capture and capture.holdSeconds and (t + capture.holdSeconds) or nil
  n.resetEnd = nil
  if not n.hasGraveyard then
    return
  end
  -- The base's graveyard starts its clock at capture (plus the game's delay).
  local g = Timers.NodeGY(n, team)
  Timers.InvalidateNode(n) -- evidence from the previous spirit guide is no longer valid
  if g then
    g.team, g.node, g.fromStart = team, n.name, nil -- a new spirit guide, its own clock
    if not g.configured then g.label = n.name end
    local res = Timers.Rules().resurrection
    Timers.SetWave(g, t + (res and res.captureDelay or 0), "cap")
  end
end

function Timers.UpdateNodePhases(now)
  local capture = Timers.Rules().capture
  for _, n in pairs(Timers.nodes) do
    if n.holdEnd and now >= n.holdEnd then
      n.resetEnd = capture and capture.resetSeconds and (n.holdEnd + capture.resetSeconds) or nil
      n.owner, n.holdEnd = nil, nil
      Timers.InvalidateNode(n)
    end
    if n.resetEnd and now >= n.resetEnd then n.resetEnd = nil end
  end
end

-- Only a change of state can end an assault. Artwork or faction metadata
-- for the same owner cannot undo a team correction or restart a Blitz hold.
local function UpdateOwnership(n, owner, now)
  local contested = n.assault
  if not contested and n.observed and n.mapOwner == owner then return end
  n.mapOwner = owner
  if contested then
    local key = Lower(n.name)
    local taken = Timers.chatTaken[key]
    Timers.chatTaken[key] = nil
    -- A new announcement can follow a defense before the map catches up.
    if not n.resolution then Timers.chatAssault[key] = nil end
    if owner and n.resolution == "defended" then
      n.owner = n.owner or owner
      owner = n.owner
    elseif owner then
      -- A character's faction can differ from their battleground team.
      if owner == n.iconAssault then owner = contested end
      if owner == contested and n.capStart then
        local at = taken and math.abs(now - taken) <= TAKEN_WINDOW and math.min(now, taken) or now
        Timers.LearnCapDuration(at - n.capStart)
      end
    end
    n.assault, n.iconAssault, n.contestedAt = nil, nil, nil
    n.capStart, n.capEnd, n.resolution = nil, nil, nil
  end
  if not owner then
    -- An unknown icon proves neither a capture nor a defense.
    n.owner, n.holdEnd = nil, nil
    Timers.InvalidateNode(n)
  elseif contested or owner ~= n.owner then
    Timers.NodeCaptured(n, owner, now)
  end
end

local function Observe(n, info, now)
  -- A quick defense and re-assault can leave the same contested icon.
  local nextAssault = n.resolution and Timers.chatAssault[Lower(n.name)]
  if nextAssault and now - nextAssault.at > CHAT_WINDOW then
    Timers.chatAssault[Lower(n.name)], nextAssault = nil, nil
  end
  if not nextAssault and n.observed and info.textureIndex == n.textureIndex
    and info.atlasName == n.atlasName and info.factionID == n.factionID then return end
  local icon = Timers.AssaultOf(info)
  if icon then
    if nextAssault or n.iconAssault ~= icon then BeginAssault(n, icon, now) end
  else
    UpdateOwnership(n, Timers.OwnerOf(info), now)
  end
  n.icon = info.atlasName or info.textureIndex
  n.textureIndex, n.atlasName, n.factionID = info.textureIndex, info.atlasName, info.factionID
  n.observed = true
end

function Timers.ScanNodes(mapID)
  mapID = mapID or Timers.MapID()
  if not (mapID and C_AreaPoiInfo and C_AreaPoiInfo.GetAreaPOIForMap) then
    return
  end
  local now = GetTime()
  Timers.UpdateNodePhases(now)
  local ok, ids = pcall(C_AreaPoiInfo.GetAreaPOIForMap, mapID)
  for _, id in ipairs(ok and ids or {}) do
    local info = C_AreaPoiInfo.GetAreaPOIInfo(mapID, id)
    if info and info.name and info.position then
      local n = Timers.nodes[info.name]
      if not n then
        n = { name = info.name, x = info.position.x, y = info.position.y,
          hasGraveyard = Timers.HasGraveyard(info.name, info) }
        Timers.nodes[info.name] = n
        n.owner = not Timers.AssaultOf(info) and Timers.OwnerOf(info) or nil
        if n.owner and n.hasGraveyard then
          -- Already owned when we arrived: its graveyard belongs to them.
          local g = Timers.NodeGY(n, n.owner)
          if g then
            g.team, g.node = n.owner, n.name
            if not g.configured then g.label = n.name end
            -- Owned before any capture could finish: a side's first base,
            -- spawned with the starts (Alterac Valley).
            local runtime = GetBattlefieldInstanceRunTime and GetBattlefieldInstanceRunTime() or math.huge
            if Timers.plain(runtime) and runtime < 120000 then g.fromStart = true end
          end
        end
      end
      -- Keep identification learned from a numeric icon when a later state
      -- is rendered with an atlas. POI names are localized by the client.
      n.hasGraveyard = n.hasGraveyard or Timers.HasGraveyard(info.name, info)
      Observe(n, info, now)
    end
  end
end
