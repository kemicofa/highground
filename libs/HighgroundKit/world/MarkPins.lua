local _, ns = ...
local Marks, Util, Core = ns.WorldMarks, ns.Util, ns.Core
local Expired, ValidSpot = Marks.Expired, Marks.ValidSpot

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
  if Marks.practice then
    for _, m in pairs(Marks.practice) do if not Expired(m, now) then list[#list + 1] = m end end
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
local function Dismiss()
  if Marks.chooser then Marks.chooser:Hide() end
end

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
  f.heading:SetText(Marks.practice and ns.Locale:Get("shared.nearby.preview.eb2264") or ns.Locale:Get("marks.label"))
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
      owner = Marks.practice
      id = Util.read(map.GetMapID, map)
      x, y = Util.call(map.GetNormalizedCursorPosition, map)
    end)
    scroll:HookScript("OnMouseUp", function(_, button)
      if id and Marks.practice == owner and Modified(button) then Click(id, x, y) end
      id, owner = nil, nil
    end)
  end
  Marks.hooked = true
  map:HookScript("OnHide", function() id = nil; Dismiss() end)
end

if ns.MapPins then ns.MapPins.Add(Marks.Pins) end
Util.Events({
  PLAYER_LOGIN = Hook,
  ADDON_LOADED = function(_, name) if name == "Blizzard_WorldMap" then Hook() end end,
}, "map marks", "nearby")
