local _, ns = ...
local Intel, Comms = ns.Intel, ns.Comms

---------------------------------------------------------------------------
-- Intel sharing (prefix HighgroundI, group channel). Message v3:
--   3:mapID:@,myArea;key,x,y,r,age,how,area;key,D;key,A,tenths;...
-- x/y in 1/10000 of the map, 0 = unknown; age in seconds so clocks don't
-- need to agree; how keeps the position's provenance, unknown included.
-- A death (D) is followed by its age in tenths of a second (A) when under
-- a minute. Older versions skip A and time the death on arrival.
-- Legacy v2 could send a release graveyard as the observer's position:
-- its area and death reports are accepted, its bare coordinates never.
---------------------------------------------------------------------------
local Clean = ns.Util.Clean

Intel.MAX_DEATH_AGE = 600 -- tenths of a second

-- One message's tokens and keys, and the keys of refused messages: buffers
-- reused by every send (every SEND_EVERY seconds).
local parts, keys, kept = {}, {}, {}
Intel.retry = {}
local head, len, chan, refused
local function Flush()
  if #parts > 0 then
    if not refused and Comms.Send(Intel.PREFIX, head .. table.concat(parts, ";"), chan) then
      Intel.stats.sent = Intel.stats.sent + 1
    else
      Intel.stats.unsent = Intel.stats.unsent + 1
      refused = true
      for _, key in ipairs(keys) do kept[#kept + 1] = key end
    end
  end
  wipe(parts); wipe(keys)
  len = #head
end
local LIMIT = 250
local function Add(tok, key, area)
  -- Never split a player key or a death/age pair. An oversized area name
  -- may be omitted, since a fragment can match an unrelated landmark.
  if #head + #tok > LIMIT then return end
  if area and area ~= "" then
    local label = Clean(area)
    if #head + #tok + #label <= LIMIT then tok = tok .. label end
  end
  if len + #tok + 1 > LIMIT then
    Flush()
  end
  parts[#parts + 1] = tok
  keys[#keys + 1] = key
  len = len + #tok + 1
end

local function AddReport(key, now)
  local it = Intel.intel[key]
  if it and it.dead then
    local tenths = math.floor(math.max(0, now - it.t) * 10 + 0.5)
    if tenths <= Intel.MAX_DEATH_AGE then
      Add(string.format("%s,D;%s,A,%d", key, key, tenths), key)
    end
  elseif it and it.by == Intel.myName and now - it.t < Intel.KEEP then
    Add(string.format("%s,%d,%d,%d,%d,%s,", key, (it.x or 0) * 10000, (it.y or 0) * 10000, it.r,
      math.max(0, now - it.t), it.how or (it.x and "nearby" or "unknown")), key,
      it.how == "recent" and it.near or it.area)
  end
end

function Intel.Send()
  chan = Comms.GroupChannel()
  local mapID = Intel.MapID()
  if not (chan and mapID and Intel.DB() ~= nil and ns.Core.ShareOn()) then
    wipe(Intel.mine); wipe(Intel.retry)
    return
  end
  -- Refused sightings stay in Intel.mine; the next send reports their
  -- state then, so a late message is never staler than the sighting.
  if Comms.Blocked() then
    Intel.stats.unsent = Intel.stats.unsent + 1
    return
  end
  local now = GetTime()
  head = "3:" .. mapID .. ":"
  len, refused = #head, false
  wipe(parts); wipe(keys); wipe(kept)
  -- Keep the order across refusals. Iterating the same set of fresh
  -- sightings first can keep the last packets waiting the entire match.
  local area = Intel.MyArea()
  for _, key in ipairs(Intel.retry) do
    if Intel.mine[key] then
      AddReport(key, now)
      Intel.mine[key] = nil
      -- Keep the observer's area in the first packet whenever it fits.
      if area and #parts > 0 then Add("@," .. Clean(area)); area = nil end
    end
  end
  if area then Add("@," .. Clean(area)) end
  for key in pairs(Intel.mine) do AddReport(key, now) end
  Flush()
  wipe(Intel.mine)
  for _, key in ipairs(kept) do Intel.mine[key] = true end
  Intel.retry, kept = kept, Intel.retry
end

local deaths = {} -- [key] = when: one message's deaths, with their ages
function Intel.Receive(text, sender)
  if not Intel.plain(text) or type(text) ~= "string" or not Intel.plain(sender) or type(sender) ~= "string" then return end
  local short = sender:match("^[^-]+")
  if not short then return end
  if short == Intel.myName then
    -- A teammate on a different realm may have the same character name.
    local own = ns.CanonUnit and ns.CanonUnit("player")
    if not own or not sender:find("-", 1, true) or not ns.Core.Canon or ns.Core.Canon(sender) == own then return end
    short = sender
  end
  local ver, map, body = text:match("^(%d+):(%d+):(.*)$")
  map = tonumber(map)
  if (ver ~= "2" and ver ~= "3") or not map or map ~= Intel.MapID() then return end
  Intel.EnsureMap(map)
  local now = GetTime()
  Intel.stats.recv = Intel.stats.recv + 1
  wipe(deaths)
  local lastDeath
  for tok in body:gmatch("[^;]+") do
    local key, rest = tok:match("^([^,]+),(.+)$")
    if key == "@" then
      local report = Intel.allyArea[short] or {}
      report.area, report.t = Clean(rest), now
      Intel.allyArea[short] = report
    elseif key and ns.enemies and ns.enemies[key] then
      if rest == "D" then
        deaths[key] = now
      elseif rest:sub(1, 2) == "A," then
        -- The age of the death just before it in this message.
        local tenths = tonumber(rest:match("^A,(%d+)$"))
        if lastDeath == key and tenths and tenths <= Intel.MAX_DEATH_AGE then deaths[key] = now - tenths / 10 end
      else
        local x, y, r, age, detail = rest:match("^(%d+),(%d+),(%d+),(%d+),(.*)$")
        age, r = tonumber(age), tonumber(r)
        local how, area
        if ver == "3" then
          if detail then how, area = detail:match("^([^,]+),(.*)$") end
        else
          area = detail
        end
        if area and age < Intel.KEEP and r < math.huge then
          x, y = tonumber(x) / 10000, tonumber(y) / 10000
          area = Clean(area) -- shown in tooltips: no escape codes
          area = area ~= "" and area or nil
          if ver == "2" then
            x, y = Intel.AreaXY(map, area)
            how = x and "area" or "unknown"
          elseif how == "unknown" or not Intel.ValidXY(x, y) then
            x, y, how = nil, nil, "unknown"
          elseif how ~= "coords" and how ~= "nearby" and how ~= "area" and how ~= "recent" then
            x, y, how = nil, nil, "unknown"
          end
          Intel.Record(key, x, y, r, short, now - age, area, how)
        end
      end
    end
    lastDeath = rest == "D" and key or nil
  end
  for key, t in pairs(deaths) do Intel.Died(key, t) end
end

-- Short text for tooltips / the hero card, or nil when unknown. The second
-- value is false when the enemy was seen without coordinates.
function Intel.Where(key)
  local it = Intel.intel[key]
  if not it or it.dead or not Intel.Enabled() then
    return nil
  end
  local age = GetTime() - it.t
  if age >= Intel.KEEP then
    return nil
  end
  local where
  if not it.x then
    where = ns.Locale:Format("battlegrounds.sharing.value1_position_unknown.65a2ee", { value1 = (it.area and (ns.Locale:Format("battlegrounds.sharing.in_it_area.29cadb", { it_area = it.area })) or "") })
  else
    where = ((it.how == "nearby" or it.how == "recent") and ns.Locale:Get("battlegrounds.sharing.near.562fe1") or ns.Locale:Get("battlegrounds.sharing.at.3bcaf6"))
      .. (it.how == "recent" and it.near or it.area or Intel.PlaceLabel(Intel.Place(it.x, it.y)))
    if it.how == "area" or it.how == "objective" or it.how == "recent" then where = ns.Locale:Format("battlegrounds.sharing.where_approx.065606", { where = where }) end
  end
  local placed = it.x ~= nil
  if it.how == "objective" then
    return ns.Locale:Format("battlegrounds.sharing.last_seen_where_age_s_ago_node.522e26", { where = string.format("%s", where), age = string.format("%d", age) }), placed
  end
  if age < Intel.FRESH then
    local by = it.by == "flag" and ns.Locale:Get("battlegrounds.map.flag") or it.by
    return where .. (by and it.by ~= Intel.myName and (" (" .. by .. ")") or ""), placed
  end
  return ns.Locale:Format("battlegrounds.sharing.last_seen_where_age_s_ago.1d61a4", { where = string.format("%s", where), age = string.format("%d", age) }), placed
end
ns.MapWhere = Intel.Where
