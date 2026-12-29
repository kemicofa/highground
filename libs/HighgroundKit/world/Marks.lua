local _, ns = ...
local Util, Core, Comms = ns.Util, ns.Core, ns.Comms
ns.WorldMarks = {}
local Marks = ns.WorldMarks

---------------------------------------------------------------------------
-- Map marks (`nearbyMarks`): enemies here, a ganker or a call for help,
-- placed with Alt+right-click on a zone map or at your own position
-- (`/hg nearby mark`, a key binding). They go where your sightings go,
-- your group and guild (world/Share.lua), and with `nearbyMarksWorld` to
-- every Highground user of your faction on the realm (core/Peers). Marks
-- expire on their own; yours are sent again every two minutes so players
-- who join later see them. A new mark in your zone is a World PvP call.
-- HighgroundW v1 message, one zone per message:
--   1M:<zone uiMapID>:id,type,x,y,age,ttl,area   or   1M:<map>:id,X (removed)
---------------------------------------------------------------------------
Marks.TYPES = { "enemies", "ganker", "help" }
Marks.TTL = { enemies = 600, ganker = 900, help = 300 }
Marks.ICON = { enemies = 8, ganker = 7, help = 1 } -- raid target icons
Marks.RING = { enemies = "danger", ganker = "warning", help = "info" }
Marks.MAX_OWN, Marks.MAX = 5, 100
Marks.REPEAT = 120 -- seconds between sends of your live marks
Marks.MERGE = 0.02 -- map share: one place for marks of one type
Marks.own, Marks.heard = {}, {} -- [id] / ["sender:id"] = mark
Marks.stats = { sent = 0, recv = 0 }

local Clean = Util.Clean
local nextID = math.random and math.random(1, 9000) or 1

-- The guide, Nearby and bounty samples can all own the Nearby panel.
-- Practice pins belong to that session, never to the live send queue.
local practice, session = {}, nil
local function Dismiss()
  if Marks.chooser then Marks.chooser:Hide() end
end

function Marks.SyncPreview(owner)
  if session == owner then return end
  session = owner
  wipe(practice)
  Dismiss()
end

function Marks.Feedback(text)
  return session and ns.Locale:Get("shared.nearby.preview.eb2264") .. " · " .. text or text
end

local function Own() return session and practice or Marks.own end

function Marks.Valid(kind) return Marks.TTL[kind] ~= nil end

function Marks.On()
  return ns.Nearby.Enabled() and Core.On("nearbyMarks") or false
end

function Marks.WorldChannel()
  if not (Marks.On() and Core.O("nearbyMarksWorld") and ns.Caps.addonChannel and ns.Peers) then return end
  return ns.Peers.ChannelID()
end

function Marks.Label(kind) return ns.Locale:Get("marks.type." .. kind) end

function Marks.Icon(kind)
  return "Interface\\TargetingFrame\\UI-RaidTargetingIcon_" .. Marks.ICON[kind]
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
local function Audiences()
  local list = {}
  if Core.On("nearbyShare") then
    local group = ns.WorldShare.GroupChannel()
    if group then list[#list + 1] = { group } end
    if Core.On("nearbyShareGuild") and Util.read(IsInGuild) then list[#list + 1] = { "GUILD" } end
  end
  local channel = Marks.WorldChannel()
  if channel then list[#list + 1] = { "CHANNEL", channel } end
  return list
end

local function EncodeCoordinate(x)
  -- A position just inside the map must still be inside after rounding.
  return math.max(1, math.min(9999, math.floor(x * 10000 + 0.5)))
end

local function Encode(m, now)
  if m.removed then return string.format("1M:%d:%d,X", m.mapID, m.id) end
  local body = string.format("1M:%d:%d,%s,%d,%d,%d,%d,%s", m.mapID, m.id, m.type, EncodeCoordinate(m.x),
    EncodeCoordinate(m.y), math.max(0, math.floor(now - m.at)), Marks.TTL[m.type], Clean(m.area))
  return ns.Text.ClipBytes(body, 250)
end

-- Retry only the routes the client temporarily refused. A subsequent
-- regular broadcast can still reach new group members. A removal goes
-- only to routes which actually accepted the mark and remain enabled.
local function Send(m, now)
  if session or not Marks.On() or not ns.Nearby.InWorld() or Comms.Blocked() then return false end
  if not m.removed and (not m.repeatAt or now >= m.repeatAt) then
    m.pending, m.repeatAt = nil, now + Marks.REPEAT
  end
  local text, any, retry = Encode(m, now)
  for _, to in ipairs(Audiences()) do
    local channel = to[1]
    local route = (channel == "PARTY" or channel == "RAID") and "group" or channel
    if not m.pending or m.pending[route] then
      local ok, result = Comms.Send(ns.WorldShare.PREFIX, text, channel, to[2])
      if ok then
        any = true
        m.sent[route] = true
      elseif not Comms.Final(result) and Comms.CanSend() then
        retry = retry or {}
        retry[route] = true
      end
    end
  end
  if any then Marks.stats.sent = Marks.stats.sent + 1 end
  m.pending = retry
  m.due = retry and now + 5 or m.repeatAt
  if retry and not m.removed then m.due = math.min(m.due, m.repeatAt) end
  return not retry
end

local retired, withdrawn = {}, {}
local function Retire(m)
  if not m.sent or not next(m.sent) then return end
  m.removed, m.pending, m.due = true, m.sent, 0
  local now = GetTime()
  if now - m.at >= Marks.TTL[m.type] or Send(m, now) then return end
  if #retired >= Marks.MAX then table.remove(retired, 1) end
  retired[#retired + 1] = m
end

local function ValidSpot(mapID, x, y)
  return Util.plain(mapID) and type(mapID) == "number" and mapID > 0 and mapID % 1 == 0
    and Util.plain(x) and type(x) == "number" and x > 0 and x < 1
    and Util.plain(y) and type(y) == "number" and y > 0 and y < 1
end

local serial = 0
-- A mark of yours at a zone-map spot. Returns the mark, or nil and why.
function Marks.Place(kind, mapID, x, y, area)
  if not Marks.On() then return nil, ns.Locale:Get("marks.off") end
  if not Marks.Valid(kind) then return nil, ns.Locale:Get("marks.usage") end
  if not (ns.Nearby.InWorld() and ValidSpot(mapID, x, y)) then return nil, ns.Locale:Get("marks.nowhere") end
  local own, count, oldest = Own(), 0, nil
  for _, m in pairs(own) do
    count = count + 1
    if not oldest or m.order < oldest.order then oldest = m end
  end
  if count >= Marks.MAX_OWN then
    own[oldest.id] = nil
    Retire(oldest)
  end
  serial = serial + 1
  local m = { id = session and serial or nextID, order = serial, type = kind,
    mapID = mapID, x = x, y = y, at = GetTime(), area = area }
  own[m.id] = m
  if not session then
    nextID = nextID % 9999 + 1
    m.sent, m.due = {}, 0
    Send(m, m.at)
  end
  if ns.MapPins then ns.MapPins.Refresh() end
  return m
end

-- At your own position, in your zone.
function Marks.Here(kind)
  local map, x, y = ns.WorldShare.Here()
  if not x then return nil, ns.Locale:Get("marks.nowhere") end
  return Marks.Place(kind, map, x, y, Util.read(GetSubZoneText))
end

function Marks.Clear()
  local own, n = Own(), 0
  for id, m in pairs(own) do
    Retire(m)
    own[id], n = nil, n + 1
  end
  if ns.MapPins then ns.MapPins.Refresh() end
  return n
end

local function Expired(m, now)
  return now - m.at >= (m.ttl or Marks.TTL[m.type])
end

function Marks.Tick()
  local now, changed = GetTime(), false
  -- A backlog after chat lockdown should not all go out in one frame.
  local budget = Marks.MAX_OWN
  for i = #retired, 1, -1 do
    local m = retired[i]
    if Expired(m, now) then
      table.remove(retired, i)
    elseif budget > 0 and now >= m.due then
      if Send(m, now) then table.remove(retired, i) end
      budget = budget - 1
    end
  end
  for id, m in pairs(Marks.own) do
    if Expired(m, now) then Marks.own[id], changed = nil, true
    elseif now >= m.due then Send(m, now) end
  end
  for key, m in pairs(Marks.heard) do
    if Expired(m, now) then Marks.heard[key], changed = nil, true end
  end
  for key, m in pairs(withdrawn) do
    if Expired(m, now) then withdrawn[key] = nil end
  end
  if session then
    for id, m in pairs(practice) do
      if Expired(m, now) then practice[id], changed = nil, true end
    end
  end
  if changed and ns.MapPins then ns.MapPins.Refresh() end
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function Via(channel, localID, channelName)
  if channel == "PARTY" or channel == "RAID" then return Core.On("nearbyShare") and "group" or nil end
  if channel == "GUILD" then return Core.On("nearbyShare") and Core.On("nearbyShareGuild") and "guild" or nil end
  local joined = channel == "CHANNEL" and Marks.WorldChannel()
  if joined and ns.Chat.MatchesChannel(ns.Peers.CHANNEL, joined, Util.value(localID), Util.value(channelName)) then
    return "world"
  end
end

local function Count(list)
  local n = 0
  for _ in pairs(list) do n = n + 1 end
  return n
end

function Marks.Receive(text, channel, sender, _, _, localID, channelName)
  if not (Marks.On() and ns.Nearby.InWorld()) then return end
  local via = Via(channel, localID, channelName)
  local from = via and Core.Canon(sender)
  if not from or from == Core.CanonUnit("player") then return end
  local map, id, rest = text:match("^1M:(%d+):(%d+),(.+)$")
  map = Util.Number(map)
  if not map or map <= 0 then return end
  local key = from .. ":" .. id
  local known, now = Marks.heard[key], GetTime()
  if rest == "X" then
    if not known or known.mapID ~= map then return end
    -- A late copy on a second channel must not revive the removed mark.
    if Count(withdrawn) < Marks.MAX then withdrawn[key] = known end
    Marks.heard[key] = nil
    if ns.MapPins then ns.MapPins.Refresh() end
    return
  end
  local old = withdrawn[key]
  if old and old.mapID == map and not Expired(old, now) then return end
  local kind, x, y, age, ttl, area = rest:match("^(%l+),(%d+),(%d+),(%d+),(%d+),(.*)$")
  if not kind or not Marks.Valid(kind) then return end
  x, y = tonumber(x) / 10000, tonumber(y) / 10000
  age, ttl = tonumber(age), math.min(tonumber(ttl), Marks.TTL[kind])
  if age >= ttl or not ValidSpot(map, x, y) or not ns.WorldMap.Known(map) then return end
  if not known and Count(Marks.heard) >= Marks.MAX then return end
  Marks.stats.recv = Marks.stats.recv + 1
  if known and known.type == kind and known.mapID == map and known.x == x and known.y == y then
    -- Repeats include the sender's age, rounded to seconds. Never extend
    -- a lifetime or alert again because a copy took a slower route.
    known.at, known.ttl = math.min(known.at, now - age), math.min(known.ttl, ttl)
    return
  end
  area = Clean(area):gsub("%c", " ")
  local m = { type = kind, mapID = map, x = x, y = y, ttl = ttl, at = now - age,
    by = from, via = via, area = area ~= "" and area or nil }
  Marks.heard[key] = m
  if ns.WorldCalls then ns.WorldCalls.Mark(m) end
  if ns.MapPins then ns.MapPins.Refresh() end
end

---------------------------------------------------------------------------
-- Map pins: marks of one type close together are one pin with a count
---------------------------------------------------------------------------
local Line = ns.Theme.TipLine

local function Describe(m, now)
  local who = m.by and ns.Locale:Format(m.via == "guild" and "nearby.world.seen_by_guild" or "nearby.world.seen_by",
    { name = Core.DisplayName(m.by) }) or ns.Locale:Get("nearby.world.seen_by_you")
  return ns.Locale:Format("marks.tooltip.by", { who = who, ago = Util.Ago(math.floor(now - m.at)),
    left = Util.Ago(math.max(0, math.floor((m.ttl or Marks.TTL[m.type]) - (now - m.at)))) })
end

local SAMPLES = {
  { type = "enemies", x = 0.47, y = 0.43, ago = 30, by = "Guildmate", via = "guild" },
  { type = "enemies", x = 0.475, y = 0.435, ago = 50, by = "Partymate", via = "group" },
  { type = "help", x = 0.33, y = 0.6, ago = 10, by = "Guildmate", via = "guild" },
}

-- A place's tooltip, read from its item when hovered.
local function Tooltip(tt, item)
  Line(tt, Marks.Label(item.type), Marks.RING[item.type])
  local now = GetTime()
  for _, m in ipairs(item.marks) do
    Line(tt, (m.area and (m.area .. " · ") or "") .. Describe(m, now), "textMuted")
  end
end

local function Newest(a, b) return a.at > b.at end

-- Items are reused between refreshes per owner (a map's data provider,
-- map/Pins.lua), by place in order: places are rebuilt each refresh.
local pools = setmetatable({}, { __mode = "k" })
function Marks.Pins(mapID, _, _, _, _, owner)
  local p = pools[owner or Marks]
  if not p then p = { out = {}, list = {}, places = {} }; pools[owner or Marks] = p end
  local items, list = p.out, p.list
  wipe(items); wipe(list)
  local Nearby = ns.Nearby
  if not (Core.On("nearby") and Core.On("nearbyMap") and Core.On("nearbyMarks")) then return items end
  local now = GetTime()
  if session then
    for _, m in pairs(practice) do if not Expired(m, now) then list[#list + 1] = m end end
    for _, s in ipairs(SAMPLES) do
      local map, x, y = Nearby.SampleAt(s.x, s.y)
      list[#list + 1] = { type = s.type, mapID = map or mapID, x = x, y = y, at = now - s.ago, by = s.by, via = s.via, ttl = Marks.TTL[s.type] }
    end
  elseif Nearby.State() == "tracking" then
    for _, m in pairs(Marks.own) do if not Expired(m, now) then list[#list + 1] = m end end
    for _, m in pairs(Marks.heard) do if not Expired(m, now) then list[#list + 1] = m end end
  else
    return items
  end
  local places, n = p.places, 0
  for _, m in ipairs(list) do
    local x, y = ns.WorldMap.Translate(m.mapID, mapID, m.x, m.y)
    if x and x > 0 and x < 1 and y > 0 and y < 1 then
      local place
      for i = 1, n do
        local q = places[i]
        if q.type == m.type and math.abs(q.x - x) < Marks.MERGE and math.abs(q.y - y) < Marks.MERGE then place = q; break end
      end
      if not place then
        n = n + 1
        place = places[n] or { marks = {}, size = 28, tooltip = Tooltip }
        places[n] = place
        wipe(place.marks)
        place.type, place.x, place.y = m.type, x, y
      end
      place.marks[#place.marks + 1] = m
    end
  end
  for i = 1, n do
    local item = places[i]
    local count, kind = #item.marks, item.type
    table.sort(item.marks, Newest)
    -- Key, icon and label are built again only when the place changes.
    local locale = ns.Locale:GetLocale()
    if item.kind ~= kind or item.count ~= count or item.locale ~= locale then
      item.kind, item.count, item.locale = kind, count, locale
      item.sortKey, item.icon = "mark:" .. kind .. ":" .. i, Marks.Icon(kind)
      item.label = Marks.Label(kind) .. (count > 1 and (" ×" .. count) or "")
    end
    item.ring, item.labelColor = Marks.RING[kind], Marks.RING[kind]
    items[#items + 1] = item
  end
  return items
end

---------------------------------------------------------------------------
-- Alt+right-click on a zone map: choose a mark for that spot
---------------------------------------------------------------------------
local ZONE = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3

function Marks.ZoneOnly(mapID)
  if not (C_Map and Util.plain(mapID) and type(mapID) == "number") then return false end
  local info = Util.read(C_Map.GetMapInfo, mapID)
  return type(info) == "table" and not Util.secret(info.mapType) and (info.mapType == nil or info.mapType == ZONE)
end

local function Layout(f)
  if not f:IsShown() then return end
  local Kit = ns.Kit
  local height, width, top = Kit.Scale(26), 158, 6
  f.heading:SetText(session and ns.Locale:Get("shared.nearby.preview.eb2264") or ns.Locale:Get("marks.label"))
  width = math.max(width, f.heading:GetStringWidth() + 20)
  for _, b in ipairs(f.buttons) do
    b:SetText(Marks.Label(b.kind))
    width = math.max(width, Kit.LabelWidth(b))
  end
  f.cancel:SetText(ns.Locale:Get("marks.clear_mine"))
  width = math.ceil(math.max(width, Kit.LabelWidth(f.cancel)))
  top = top + Kit.Scale(22)
  for _, b in ipairs(f.buttons) do
    Kit.Place(b, "TOP", f, "TOP", 0, -top, width, height)
    top = top + height + 4
  end
  Kit.Place(f.cancel, "TOP", f, "TOP", 0, -top, width, height)
  f:SetSize(width + 12, top + height + 6)
  local left = math.max(0, math.min(f.left, UIParent:GetWidth() - f:GetWidth()))
  local bottom = math.max(f:GetHeight(), math.min(f.bottom, UIParent:GetHeight()))
  Kit.Place(f, "TOPLEFT", UIParent, "BOTTOMLEFT", left, bottom)
end

local function Chooser()
  if Marks.chooser then return Marks.chooser end
  local Kit, Theme = ns.Kit, ns.Theme
  local f = CreateFrame("Frame", (ns.FRAME_PREFIX or "Highground") .. "MapMarkChooser", UIParent)
  f:Hide()
  f:SetFrameStrata("FULLSCREEN_DIALOG")
  f:SetClampedToScreen(true)
  Theme.Fill(f, "BACKGROUND", "surface"):SetAllPoints()
  Kit.Outline(f, "borderAccent")
  f.heading = Theme.Text(f, "note", "textMuted")
  f.heading:SetPoint("TOP", 0, -7)
  f.buttons = {}
  for i, kind in ipairs(Marks.TYPES) do
    local b = Kit.Button(f, Marks.Label(kind), 158, 26, { onClick = function()
      if not f:IsShown() then return end
      local _, why = Marks.Place(kind, f.mapID, f.x, f.y)
      if why then Util.Say(why) end
      f:Hide()
    end })
    b.kind = kind
    f.buttons[i] = b
  end
  f.cancel = Kit.Button(f, ns.Locale:Get("marks.clear_mine"), 158, 26, { onClick = function()
    if not f:IsShown() then return end
    Marks.Clear()
    f:Hide()
  end })
  Kit.OnLocale(f, Layout)
  Core.OnFontScaleChange(function() Layout(f) end)
  Marks.chooser = f
  return f
end

-- Open the chooser for the zone and coordinates where the click started.
function Marks.Choose(mapID, x, y)
  Dismiss()
  if not Marks.On() then return false, ns.Locale:Get("marks.off") end
  if not (ns.Nearby.InWorld() and ValidSpot(mapID, x, y)) then return false, ns.Locale:Get("marks.nowhere") end
  if not Marks.ZoneOnly(mapID) then return false, ns.Locale:Get("marks.zone_map") end
  local f = Chooser()
  f.mapID, f.x, f.y = mapID, x, y
  local cx, cy = Util.call(GetCursorPosition)
  local scale = UIParent:GetEffectiveScale()
  f.left, f.bottom = (Util.Number(cx) or 0) / scale, (Util.Number(cy) or 0) / scale
  f:Show()
  Layout(f)
  return true
end

local function Modified(button)
  return button == "RightButton" and Util.read(IsAltKeyDown) and Marks.On()
end

local function Click(mapID, x, y)
  local ok, why = Marks.Choose(mapID, x, y)
  if not ok and why then Util.Say(why) end
  return ok
end

local function CanvasClick(map, button, x, y)
  if not Modified(button) then Dismiss(); return false end
  return Click(Util.read(map.GetMapID, map), x, y)
end

local function Hook()
  local map = WorldMapFrame
  if Marks.hooked or not (map and map.HookScript and map.GetMapID) then return end
  -- MapCanvas handles right clicks before an OnMouseUp hook. Claim only
  -- our own successful Alt+right click, before navigation to the parent.
  local id
  if not (map.AddCanvasClickHandler and pcall(map.AddCanvasClickHandler, map, CanvasClick)) then
    local scroll = map.ScrollContainer
    if not (scroll and scroll.HookScript and map.GetNormalizedCursorPosition) then return end
    local x, y, owner
    scroll:HookScript("OnMouseDown", function(_, button)
      id = nil
      Dismiss()
      if not Modified(button) then return end
      owner = session
      id = Util.read(map.GetMapID, map)
      x, y = Util.call(map.GetNormalizedCursorPosition, map)
    end)
    scroll:HookScript("OnMouseUp", function(_, button)
      if id and session == owner and Modified(button) then Click(id, x, y) end
      id, owner = nil, nil
    end)
  end
  Marks.hooked = true
  map:HookScript("OnHide", function() id = nil; Dismiss() end)
end

-- Key binding: enemies at your position.
Highground_WorldMark = function()
  local mark, why = Marks.Here("enemies")
  if why then Util.Say(why)
  elseif mark and session then Util.Say(Marks.Feedback(ns.Locale:Format("marks.placed", { mark = Marks.Label("enemies") }))) end
end
ns.Localization.Define(_G, { BINDING_NAME_HIGHGROUND_WORLD_MARK = "marks.binding" })

if ns.MapPins then ns.MapPins.Add(Marks.Pins) end
Util.Events({
  PLAYER_LOGIN = Hook,
  ADDON_LOADED = function(_, name) if name == "Blizzard_WorldMap" then Hook() end end,
}, "map marks", "nearby")
Util.Every(1, Marks.Tick, "map marks", "nearby")

function Marks.Status()
  local own, heard = Count(Own()), session and 0 or Count(Marks.heard)
  local on, off = ns.Locale:Get("shared.copy.on.db3d40"), ns.Locale:Get("shared.copy.off.ad5048")
  return Marks.Feedback(ns.Locale:Format("marks.status", { marks = Marks.On() and on or off, own = own, heard = heard,
    world = Marks.WorldChannel() and on or off, calls = ns.WorldCalls and ns.WorldCalls.On() and on or off }))
end
