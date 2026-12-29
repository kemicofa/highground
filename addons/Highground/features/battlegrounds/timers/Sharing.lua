local _, ns = ...
local Timers, Comms = ns.Timers, ns.Comms

---------------------------------------------------------------------------
-- Timer sharing (prefix HighgroundT, group channel): exact waves (you dead
-- at a healer, or just revived) and enemy vote intervals, at most 10 queued
-- per flush.
--   3:mapID:W,team,x,y,tenthsUntilWave,area
--   3:mapID:V,x,y,diedAgo,seenAgo,area
-- x/y in 1/10000 of the map, 0 = unknown; area is the sub-zone name; ages
-- in seconds. Version 2 (still read) sent the wave in whole seconds.
---------------------------------------------------------------------------
-- Keep only the latest countdown for a graveyard. A revival can replace
-- a refused countdown without losing its place in line.
local function CanQueue()
  return ns.Core.ShareOn() and not Timers.previewing and Comms.CanSend()
    and Comms.Blocked() ~= "chat_lockdown"
end

local function Queue(msg)
  local q = Timers.outbox
  if msg.g then
    for i, old in ipairs(q) do
      if old.g == msg.g then q[i] = msg; return end
    end
  end
  if #q >= 10 then
    -- A burst of enemy votes must not evict your own precise countdown.
    local vote
    for i, old in ipairs(q) do if old.kind == "V" then vote = i; break end end
    if not vote and msg.kind == "V" then return end
    table.remove(q, vote or 1)
  end
  q[#q + 1] = msg
end

-- force: your revival, more precise than the countdown shared before it.
function ns.ShareWave(g, force)
  if not g then return end
  local now = GetTime()
  if not force and g.sharedAt and now - g.sharedAt <= 10 then return end
  if not CanQueue() then return end
  local nw = Timers.NextWave(g, now)
  if nw then
    g.sharedAt = now
    Queue({ kind = "W", g = g, team = g.team, at = nw, queued = now })
  end
end

function ns.ShareVote(x, y, t0, t1, area, g)
  if CanQueue() then
    Queue({ kind = "V", x = x, y = y, t0 = t0, t1 = t1, area = area, queued = GetTime(),
      vote = g, bins = g and g.bins })
  end
end

-- Round ages again on every attempt. One cycle without delivery is too
-- late for a new observation, and a base can have changed hands by then.
local function Encode(msg, now, period, limit)
  if now - msg.queued > (period or 60) then return end
  local g = msg.g
  local spot = g or msg
  local x, y = math.floor((spot.x or 0) * 10000), math.floor((spot.y or 0) * 10000)
  local label = ns.Util.Clean(g and g.label or msg.area)
  local part
  if g then
    if g.team ~= msg.team or g.sharedAt ~= msg.queued or not Timers.Available(g) or g.stale then return end
    local at = msg.at
    if at < now and period then at = at + math.ceil((now - at) / period) * period end
    if at < now then return end
    part = string.format("W,%s,%d,%d,%d,", msg.team, x, y, math.floor((at - now) * 10 + 0.5))
  else
    if msg.vote and (msg.vote.bins ~= msg.bins or msg.vote.stale or not Timers.Available(msg.vote)) then return end
    local died, seen = math.floor(now - msg.t0), math.floor(now - msg.t1)
    if died <= seen or seen < 0 or seen > (period or 60) then return end
    part = string.format("V,%d,%d,%d,%d,", x, y, died, seen)
  end
  if #part + #label <= limit and not label:find("%c") then return part .. label end
  -- Never truncate a name into a different location. Coordinates can
  -- identify the graveyard on their own.
  if x ~= 0 or y ~= 0 then return part end
end

local LIMIT = 250
local batch, kept = {}, {}
function Timers.Flush()
  local q = Timers.outbox
  if #q == 0 then return end
  local chan, mapID = Comms.GroupChannel(), Timers.MapID()
  if not (chan and mapID and Timers.DB() and ns.Core.ShareOn() and Comms.CanSend())
    or Timers.previewing or Timers.MatchOver() then
    wipe(q)
    return
  end
  if Comms.Blocked() then
    Timers.stats.unsent = Timers.stats.unsent + 1
    return
  end
  local now, period = GetTime(), Timers.WaveCycle()
  local prefix, packet = "3:" .. mapID .. ":", ""
  wipe(batch); wipe(kept)
  local function Send()
    if packet == "" then return end
    local sent, result
    if #kept == 0 then sent, result = Comms.Send(Timers.PREFIX, prefix .. packet, chan) end
    if sent then
      Timers.stats.sent = Timers.stats.sent + 1
    else
      if #kept == 0 then Timers.stats.unsent = Timers.stats.unsent + 1 end
      if not Comms.Final(result) then
        for _, msg in ipairs(batch) do kept[#kept + 1] = msg end
      end
    end
    packet = ""
    wipe(batch)
  end
  for _, msg in ipairs(q) do
    local part = Encode(msg, now, period, LIMIT - #prefix)
    if part then
      if #prefix + #packet + #part + 1 > LIMIT then Send() end
      packet = packet == "" and part or packet .. ";" .. part
      batch[#batch + 1] = msg
    end
  end
  Send()
  wipe(q)
  for i, msg in ipairs(kept) do q[i] = msg end
  wipe(kept)
end

local function Spot(map, x, y, area)
  area = ns.Util.Clean(area)
  area = area ~= "" and area or nil
  if x == 0 and y == 0 then
    if area and ns.AreaXY and not Timers.ConfiguredGYs() then
      local ax, ay = ns.AreaXY(map, area)
      if ax and ay then return ax, ay, area end
    end
    return nil, nil, area
  end
  return x / 10000, y / 10000, area
end

-- Both wire versions allow a missing trailing area. Keep all other
-- boundaries strict so a damaged record cannot set the clock.
local function Decode(tok, map, now, unit, period)
  if tok:sub(1, 2) == "W," then
    local team, x, y, left, separator, label = tok:match("^W,([AH]),(%d+),(%d+),(%d+)(,?)(.*)$")
    if not team or separator == "" and label ~= "" then return end
    x, y, left = tonumber(x), tonumber(y), tonumber(left) / unit
    if x > 10000 or y > 10000 or left > 120 then return end
    local gx, gy, area = Spot(map, x, y, label)
    local g
    if gx or area then
      g = Timers.GetGY(team, gx, gy, #Timers.gys < 32, area)
    else
      g = Timers.TeamGY(team)
    end
    Timers.SetWave(g, now + left, "shared")
  elseif tok:sub(1, 2) == "V," and period then
    local x, y, died, seen, separator, label = tok:match("^V,(%d+),(%d+),(%d+),(%d+)(,?)(.*)$")
    if not x or separator == "" and label ~= "" then return end
    x, y, died, seen = tonumber(x), tonumber(y), tonumber(died), tonumber(seen)
    if x > 10000 or y > 10000 or seen > period or died <= seen or died - seen > period then return end
    local gx, gy, area = Spot(map, x, y, label)
    local g = Timers.VoteGY(Timers.Other(Timers.MyTeam()), gx, gy, area)
    if g then Timers.Vote(g, now - died, now - seen) end
  end
end

function Timers.Receive(text, sender)
  if type(text) ~= "string" or not Timers.plain(text) or #text > 255 or text:find("%c")
    or Timers.previewing or Timers.MatchOver() or ns.Core.IsMe(sender) then return end
  local ver, map, body = text:match("^([23]):(%d+):(.+)$")
  map = tonumber(map)
  if not map or map ~= Timers.MapID() then return end
  local now, unit, period = GetTime(), ver == "3" and 10 or 1, Timers.WaveCycle()
  Timers.stats.recv = Timers.stats.recv + 1
  for tok in body:gmatch("[^;]+") do Decode(tok, map, now, unit, period) end
end
