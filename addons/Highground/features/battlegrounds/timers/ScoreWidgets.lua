local _, ns = ...
local Timers, U = ns.Timers, ns.Util

-- Alliance then Horde. Use the fixed widgets when available, otherwise
-- inspect the current top-center widget set. One reading per update is
-- shared by the forecast and its hypothetical outcomes.
local PAIRS = { { 1893, 1894 }, { 3116, 3117 } }
local BAR_WIDGETS = { 1671, 2074, 5153, 1689 }
local reading = { A = {}, H = {} }

local function Visible(info)
  if not (Timers.plain(info) and type(info) == "table") then return false end
  local shown = info.shownState
  return not U.secret(shown) and (shown == nil or shown == 1)
end

local function Whole(v)
  return Timers.plain(v) and type(v) == "number" and v >= 0 and v <= 2147483647 and v % 1 == 0
end

local function Valid(score, limit)
  return Whole(score) and Whole(limit) and limit > 0 and score <= limit
end

-- Keep the optional base count separate from grouped resource scores.
-- "Bases: 3  Resources: 1,210/1,600" -> 1210, 1600, 3.
local function Parse(t)
  if not (Timers.plain(t) and type(t) == "string" and #t <= 512) then return end
  if t:find("|", 1, true) then
    t = t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
  end
  if t:find("\194\160", 1, true) or t:find("\226\128\175", 1, true) then
    t = t:gsub("\194\160", " "):gsub("\226\128\175", " ")
  end
  local prefix, score, limit, tail = t:match("^(.-)(%d+)%s*/%s*(%d+)(.*)$")
  if not score or prefix:find("%-%s*$") or prefix:find("−%s*$") or tail:find("/", 1, true) then return end
  local separator, group = tail:match("^([.,' ])(%d+)")
  if group then
    if #group ~= 3 then return end
    limit = limit .. group
  end
  local before, thousands, sep = prefix:match("^(.-)(%d+)([.,' ])$")
  if thousands and (sep ~= " " or separator == " " or before:find("%d")) then
    if #score ~= 3 then return end
    score, prefix = thousands .. score, before
  end
  score, limit = tonumber(score), tonumber(limit)
  if Valid(score, limit) then
    local bases = prefix:match("(%d+)[^%d]+$")
    return score, limit, tonumber(bases)
  end
end

local function Text(W, id, flag)
  local info = U.call(W.GetIconAndTextWidgetVisualizationInfo, id)
  if not Visible(info) then return end
  if flag and (not Whole(info.state) or (info.state ~= 1 and info.state ~= 2)) then return end
  return Parse(info.text)
end

local function Fill(a, h, limit, ab, hb)
  reading.A.s, reading.A.m, reading.A.b = a, limit, ab
  reading.H.s, reading.H.m, reading.H.b = h, limit, hb
  reading.max = limit
  return reading
end

local function Pair(W, ids)
  local a, am, ab = Text(W, ids[1])
  if not a then return end
  local h, hm, hb = Text(W, ids[2])
  if h and am == hm then return Fill(a, h, am, ab, hb) end
end

-- Modern double bars can omit the right maximum. A present but unreadable
-- or differing maximum is a partial update, even if both scores are visible.
local function BarValues(W, id)
  local info = U.call(W.GetDoubleStatusBarWidgetVisualizationInfo, id)
  if not Visible(info) then return end
  local a, h, m, right = info.leftBarValue, info.rightBarValue, info.leftBarMax, info.rightBarMax
  if Valid(a, m) and Valid(h, m) and not U.secret(right) and (right == nil or right == m) then
    return a, h, m
  end
end

local function Bar(W, id)
  local a, h, m = BarValues(W, id)
  if a then return Fill(a, h, m) end
end

-- A flag score must come from the map's own widgets, never the resource
-- forecast's fallback search. Do not mutate its reusable score tables.
function Timers.FlagScores(ids)
  local W = C_UIWidgetManager
  if type(W) ~= "table" then return end
  if not ids[2] then return BarValues(W, ids[1]) end
  local a, am = Text(W, ids[1], true)
  local h, hm = Text(W, ids[2], true)
  if a and h and am == hm then return a, h, am end
end

local function ID(w)
  if not (Timers.plain(w) and type(w) == "table") then return end
  local id = w.widgetID
  if Whole(id) and id > 0 then return id end
end

-- In the fallback set use a visible bar, else two distinct matching scores.
-- A base count identifies a resource pair ahead of unrelated progress text.
local found, seen, byLimit, withBases = {}, {}, {}, {}
local function ByID(x, y) return x.id < y.id end
local function Fallback(W)
  local set = U.call(W.GetTopCenterWidgetSetID)
  if not Whole(set) then return end
  local list = U.call(W.GetAllWidgetsBySetID, set)
  if not (Timers.plain(list) and type(list) == "table") then return end
  for _, wi in ipairs(list) do
    local id = ID(wi)
    local bar = id and Bar(W, id)
    if bar then return bar end
  end
  local count = 0
  wipe(seen)
  for _, wi in ipairs(list) do
    local id = ID(wi)
    if id and not seen[id] then
      seen[id] = true
      local s, m, b = Text(W, id)
      if s then
        count = count + 1
        local f = found[count] or {}
        found[count] = f
        f.id, f.s, f.m, f.b = id, s, m, b
      end
    end
  end
  for i = #found, count + 1, -1 do found[i] = nil end
  if count < 2 then return end
  table.sort(found, ByID)
  wipe(byLimit); wipe(withBases)
  local first, second
  for _, h in ipairs(found) do
    local m = h.m
    if h.b then
      local a = withBases[m]
      if a then return Fill(a.s, h.s, m, a.b, h.b) end
      withBases[m] = h
    end
    if not first and byLimit[m] then first, second = byLimit[m], h end
    if not byLimit[m] then byLimit[m] = h end
  end
  if first then return Fill(first.s, second.s, first.m, first.b, second.b) end
end

local lastPair, lastBar
local function Read()
  local W = C_UIWidgetManager
  if type(W) ~= "table" then return end
  local r = lastPair and Pair(W, lastPair) or lastBar and Bar(W, lastBar)
  if r then return r end
  for _, pair in ipairs(PAIRS) do
    if pair ~= lastPair then
      r = Pair(W, pair)
      if r then lastPair, lastBar = pair, nil; return r end
    end
  end
  for _, id in ipairs(BAR_WIDGETS) do
    if id ~= lastBar then
      r = Bar(W, id)
      if r then lastBar, lastPair = id, nil; return r end
    end
  end
  lastPair, lastBar = nil, nil
  return Fallback(W)
end

-- Reuse a reading for up to one second unless its widgets change first.
local cached, readAt, dirty, readMap, readMatch, readRules
function Timers.ScoresChanged(widget)
  local id = ID(widget)
  if id and (lastPair and id ~= lastPair[1] and id ~= lastPair[2] or lastBar and id ~= lastBar) then return end
  dirty = true
end

function Timers.ReadScores(now, key)
  if Timers.currentMap ~= readMap or ns.MatchSerial ~= readMatch or key ~= readRules then
    readMap, readMatch, readRules = Timers.currentMap, ns.MatchSerial, key
    lastPair, lastBar, dirty = nil, nil, true
    wipe(Timers.track)
  end
  if dirty or not readAt or now - readAt >= 1 or now < readAt then
    dirty, readAt = false, now
    cached = Read()
  end
  return cached
end
