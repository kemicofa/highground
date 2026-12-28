local _, ns = ...
local Util, Core, Comms = ns.Util, ns.Core, ns.Comms
local History = ns.NearbyHistory
ns.Tracking = {}
local Tracking = ns.Tracking

---------------------------------------------------------------------------
-- Tracked enemies (`nearbyTrack`): enemies you mark in the journal. You are
-- alerted, with where they are, when you see one, when your group or guild
-- shares a sighting of one (world/Share.lua), and with `nearbyTrackWorld`
-- when any Highground user in the realm/faction channel (core/Peers) sees
-- one. Tracked enemies get their own map pin (world/Map.lua) and are listed
-- from any zone.
-- The world channel carries two more HighgroundW v1 messages:
--   1T:Name-Realm;Name-Realm   watch for these (every 10 min, on change)
--   1R:<zone uiMapID>:Name-Realm,CLASS,level,cellX,cellY,age,area
-- A report gives a 20 x 20 grid cell and the sub-zone, not where the
-- reporter stood. Both are sent and read only with `nearbyTrackWorld` on:
-- asking others to watch and answering their requests go together.
-- The tracked flag and the last report live in the enemy's history record.
---------------------------------------------------------------------------
Tracking.MAX = 20 -- tracked enemies per character
Tracking.GAP = 120 -- seconds between alerts for one enemy in the same zone
Tracking.ASK_EVERY, Tracking.ASK_AFTER_CHANGE = 600, 5
Tracking.ASK_TTL = 1500 -- seconds a request is answered
Tracking.MAX_WATCH = 300 -- other players' watched names kept
Tracking.REPORT_GAP = 60 -- seconds between reports of one enemy, by anyone
Tracking.CELLS = 20
Tracking.stats = { asked = 0, reported = 0, heard = 0 }

local Clean = Util.Clean

function Tracking.On()
  return ns.Nearby.Enabled() and Core.On("nearbyTrack") or false
end

-- The realm/faction channel's number, when watching with everyone is on.
function Tracking.WorldChannel()
  if not (Tracking.On() and ns.Nearby.InWorld() and Core.O("nearbyTrackWorld") and ns.Caps.addonChannel and ns.Peers) then return end
  return ns.Peers.ChannelID()
end

---------------------------------------------------------------------------
-- The tracked list: history records with `tracked`, indexed by name
---------------------------------------------------------------------------
local index, indexIn = {}, nil
local ValidName = ns.WorldShare.ValidName

local function Key(name)
  local canon = Core.Canon(name)
  return canon and canon:lower()
end
local function Index()
  local all = History.All()
  if all == indexIn then return index end
  wipe(index)
  indexIn = all
  for key, h in pairs(all) do
    if type(h) == "table" and h.tracked == true and ValidName(key) then
      local canon = Key(key)
      if canon and (not index[canon] or key < index[canon]) then index[canon] = key end
    end
  end
  return index
end

local askDirty, requests, sendAfter, retry = true, nil, 0, 0
function Tracking.Changed()
  indexIn, requests, askDirty = nil, nil, true
end

-- The tracked record and its key for any spelling of a name, or nil.
function Tracking.Get(name)
  if type(name) ~= "string" then return end
  local idx = Index()
  if not next(idx) then return end
  local key = idx[Key(name)]
  local h = key and History.All()[key]
  if type(h) == "table" and h.tracked == true then return h, key end
end

function Tracking.List()
  local out = {}
  for _, key in pairs(Index()) do
    local h = History.All()[key]
    if History.Record(h) and h.tracked then out[#out + 1] = { key = key, record = h } end
  end
  table.sort(out, function(a, b) return a.key < b.key end)
  return out
end

-- A typed name: the saved enemy it names, ignoring case, else the name with
-- each word capitalized (Forever names have two).
function Tracking.Resolve(text)
  text = type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
  if not ValidName(text) or text:match("%-%s*$") then return end
  local known, ambiguous = History.KnownName(text)
  if ambiguous then return nil, ns.Locale:Get("tracking.ambiguous") end
  if known then return known end
  local short, realm = text:match("^([^-]+)(.*)$")
  return short:gsub("(%S)(%S*)", function(a, b) return a:upper() .. b:lower() end) .. realm
end

-- Track or stop. Returns ok and, when refused, a reason message.
function Tracking.Set(name, on)
  if not ValidName(name) or on and not ValidName(Core.Canon(name)) then return false, ns.Locale:Get("tracking.unknown") end
  local h = Tracking.Get(name)
  if on then
    if h then return true end
    if Key(name) == Key(Core.CanonUnit("player")) then return false, ns.Locale:Get("tracking.no_target") end
    if #Tracking.List() >= Tracking.MAX then
      return false, ns.Locale:Format("tracking.limit", { max = Tracking.MAX })
    end
    History.Ensure(name).tracked = true
  else
    if not h then return false, ns.Locale:Get("tracking.missing") end
    -- A legacy short name and its full spelling may both survive a merge.
    local who = Key(name)
    for spelling, record in pairs(History.All()) do
      if type(record) == "table" and record.tracked and Key(spelling) == who then
        record.tracked, record.report = nil, nil
      end
    end
  end
  Tracking.Changed()
  if ns.Nearby.Refresh then ns.Nearby.Refresh() end
  return true
end

---------------------------------------------------------------------------
-- Alerts
---------------------------------------------------------------------------
local function Where(report)
  if report.zone and report.area and report.area ~= "" and report.area ~= report.zone then
    return ns.Locale:Format("tracking.where_area", { zone = report.zone, area = report.area })
  end
  return report.zone or ns.Locale:Get("shared.journal.unknown_zone.36ecb6")
end
Tracking.Where = Where

-- report.layer "other": a group member on another layer saw it (world/Layer.lua).
function Tracking.Describe(key, report)
  local name = Core.DisplayName(key)
  if not report.by then return ns.Locale:Format("tracking.alert.near", { name = name, where = Where(report) }) end
  local text = ns.Locale:Format(report.via == "world" and "tracking.alert.reported" or report.via == "guild"
    and "tracking.alert.guild" or "tracking.alert.group", { name = name, where = Where(report), by = Core.DisplayName(report.by) })
  if report.layer == "other" then text = ns.Locale:Format("layers.alert", { alert = text }) end
  return text
end

-- A sighting of a tracked enemy: yours (report.by nil) or someone else's.
-- report: { at (GetTime), mapID, zone, area, by, via, layer }.
local alerted = {}
function Tracking.Spotted(name, report)
  if not Tracking.On() then return end
  local h, key = Tracking.Get(name)
  if not h then return end
  local now = GetTime()
  report.zone = report.zone or (report.mapID and ns.WorldShare and ns.WorldShare.MapName(report.mapID))
  local clock = time()
  local at = clock - math.max(0, math.floor(now - (report.at or now)))
  local saved = type(h.report) == "table" and h.report or {}
  if type(saved.at) == "number" and saved.at <= clock and saved.at > at then return end
  saved.at, saved.zone, saved.area, saved.by, saved.via = at, report.zone, report.area, report.by, report.via
  h.report = saved
  local last = alerted[key]
  if last and now - last.at < Tracking.GAP and last.zone == report.zone then return end
  alerted[key] = { at = now, zone = report.zone }
  if History.Muted(key) then return end
  local text = Tracking.Describe(key, report)
  Util.Notify("tracked", key, text, ns.Alerts.cues.tracked, function(t)
    Util.Say(t)
    Util.Warning(t, "danger")
  end)
end

---------------------------------------------------------------------------
-- Watching with every Highground user
---------------------------------------------------------------------------
local watch, watching = {}, 0 -- [Name-Realm] = when the last request expires
-- [Name-Realm] = when someone last reported it; names come from other
-- players, so at most MAX_WATCH are kept.
local reported, reports = {}, 0
local askAt, nextRefresh = -math.huge, 0

local function Reported(name, now)
  if not reported[name] then
    if reports >= Tracking.MAX_WATCH then return end
    reports = reports + 1
  end
  reported[name] = math.max(now, reported[name] or -math.huge)
end

local function Send(text, channel)
  return Comms.Send(ns.WorldShare.PREFIX, text, "CHANNEL", channel)
end

-- Build complete v1 requests, newest reports first. One long name must
-- never starve later names, and a failed send only retries its own page.
local function Requests()
  local list = Tracking.List()
  table.sort(list, function(a, b)
    local x = a.record.report and a.record.report.at or 0
    local y = b.record.report and b.record.report.at or 0
    return x > y or x == y and a.key < b.key
  end)
  local pages, names, len = {}, {}, 3
  local function Finish()
    pages[#pages + 1] = "1T:" .. table.concat(names, ";")
    wipe(names); len = 3
  end
  for _, item in ipairs(list) do
    local canon = Core.Canon(item.key)
    if ValidName(canon) and canon:find("%-.+$") then
      if len + #canon + 1 > 250 then Finish() end
      names[#names + 1], len = canon, len + #canon + 1
    end
  end
  if #names > 0 then Finish() end
  return #pages > 0 and pages or nil
end

local function Ask(channel, now)
  if now < sendAfter then return end
  if not requests and (now >= nextRefresh or askDirty and now - askAt >= Tracking.ASK_AFTER_CHANGE) then
    requests, askDirty, nextRefresh = Requests(), false, now + Tracking.ASK_EVERY
  end
  if not requests then return end
  if Send(requests[1], channel) then
    Tracking.stats.asked = Tracking.stats.asked + 1
    table.remove(requests, 1)
    if #requests == 0 then requests = nil end
    askAt, sendAfter, retry = now, now + 2, 0
  else
    retry = math.min(60, math.max(5, retry * 2))
    sendAfter = now + retry
  end
end

function Tracking.Tick()
  local now = GetTime()
  for key, last in pairs(alerted) do
    if now - last.at >= Tracking.GAP then alerted[key] = nil end
  end
  local channel = Tracking.WorldChannel()
  if not channel then
    wipe(watch); wipe(reported); watching, reports = 0, 0
    requests, retry, sendAfter, nextRefresh = nil, 0, 0, 0
    return
  end
  -- Requests and reports expire during chat lockdown too.
  for name, until_ in pairs(watch) do
    if now >= until_ then watch[name], watching = nil, watching - 1 end
  end
  for name, at in pairs(reported) do
    if now - at >= Tracking.REPORT_GAP then reported[name], reports = nil, reports - 1 end
  end
  if Comms.Blocked() then return end
  Ask(channel, now)
end

-- Nearby.Note, through Share.Local: your own sighting.
function Tracking.Seen(e)
  if not Tracking.On() then return end
  local tracked = Tracking.Get(e.name)
  if not tracked and watching == 0 then return end
  local map, x, y = e.mapID, e.x, e.y
  local area
  if tracked then
    area = Util.read(GetSubZoneText)
    Tracking.Spotted(e.name, { mapID = map, area = area })
  end
  if watching == 0 or not map then return end
  local canon = Core.Canon(e.name)
  local key, now = canon and canon:lower(), GetTime()
  if not key or not watch[key] or watch[key] <= now or now - (reported[key] or -math.huge) < Tracking.REPORT_GAP then return end
  local channel = Tracking.WorldChannel()
  if not channel or Comms.Blocked() or not ValidName(canon) then return end
  area = area or Util.read(GetSubZoneText)
  local cells = Tracking.CELLS
  local cx = x and math.min(cells - 1, math.floor(x * cells)) or -1
  local cy = y and math.min(cells - 1, math.floor(y * cells)) or -1
  local text = string.format("1R:%d:%s,%s,%d,%d,%d,%d,%s", map, Clean(canon), Clean(e.class),
    ns.WorldShare.Level(e.level), cx, cy, math.max(0, math.floor(now - e.last)), Clean(area))
  if Send(ns.Text.ClipBytes(text, 250), channel) then
    Reported(key, now)
    Tracking.stats.reported = Tracking.stats.reported + 1
  end
end

-- Share.Receive passes 1T and 1R messages here, with CHAT_MSG_ADDON's
-- channel details.
function Tracking.Receive(text, channel, sender, _, _, localID, channelName)
  local joined = channel == "CHANNEL" and Tracking.WorldChannel()
  if not (joined and ns.Chat.MatchesChannel(ns.Peers.CHANNEL, joined, Util.value(localID), Util.value(channelName))) then return end
  local from = Core.Canon(sender)
  if not from or from == Core.CanonUnit("player") then return end
  local kind, body = text:match("^1([TR]):(.*)$")
  local now = GetTime()
  if kind == "T" then
    for name in body:gmatch("[^;]+") do
      if ValidName(name) and name:find("%-.+$") then
        name = name:lower()
        if watch[name] or watching < Tracking.MAX_WATCH then
          if not watch[name] then watching = watching + 1 end
          watch[name] = now + Tracking.ASK_TTL
        end
      end
    end
    return
  end
  local map, name, class, level, cx, cy, age, area = (body or ""):match("^(%d+):([^,]+),(%u*),(%d+),(%-?%d+),(%-?%d+),(%d+),(.*)$")
  age, map = tonumber(age), tonumber(map)
  if not (ValidName(name) and name:find("%-.+$") and #class <= 20 and age <= ns.WorldShare.MAX_AGE
    and ns.WorldMap.Known(map)) then return end
  cx, cy, level = tonumber(cx), tonumber(cy), tonumber(level)
  local cells = Tracking.CELLS
  local located = cx >= 0 and cy >= 0 and cx < cells and cy < cells
  if level > 255 or not located and (cx ~= -1 or cy ~= -1) then return end
  if age < Tracking.REPORT_GAP then Reported(name:lower(), now - age) end
  Tracking.stats.heard = Tracking.stats.heard + 1
  local h = History.Record(Tracking.Get(name))
  if not h or h.report and h.report.at > time() - age then return end
  local x, y
  if located then x, y = (cx + 0.5) / cells, (cy + 0.5) / cells end
  area = Clean(area)
  -- Half a cell's diagonal: about how far the enemy can be from its centre.
  local width = x and ns.WorldMap and ns.WorldMap.Width(map)
  local reach = width and math.floor(width / cells * 0.71) or nil
  local at = now - age
  local _, why = ns.WorldShare.Merge(name, class ~= "" and class or nil, level > 0 and level or nil, nil, map, x, y, reach, at, from, "world")
  if why == "stale" then return end
  Tracking.Spotted(name, { at = at, mapID = map, area = area ~= "" and area or nil, by = from, via = "world" })
end

function Tracking.Status()
  local s = Tracking.stats
  return ns.Locale:Format("tracking.status", { count = #Tracking.List(), max = Tracking.MAX,
    world = Tracking.WorldChannel() and ns.Locale:Get("shared.copy.on.db3d40") or ns.Locale:Get("shared.copy.off.ad5048"),
    watching = watching, asked = s.asked, reported = s.reported })
end

ns.Scope.Listen(function()
  Tracking.Changed()
  wipe(alerted); wipe(watch); wipe(reported); watching, reports = 0, 0
  askAt, nextRefresh, retry, sendAfter = -math.huge, 0, 0, 0
end)
Util.Every(1, Tracking.Tick, "tracking", "nearby")
