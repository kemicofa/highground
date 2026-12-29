local _, ns = ...
local Theme = ns.Theme

-- Private defensive badges on allies targeted by observed enemies. Targeting
-- is attention, not proof of damage. We never infer unseen enemy targets,
-- change raid icons, or parent/change protected nameplate frames.
local config = ns.FocusConfig
local ranked, markers, previous = {}, {}, {}
ns.Test = ns.Test or {}
ns.Test.enemyFocus = ranked
local preview = false

local Plain, Read = ns.Util.plain, ns.Util.read

local function DB()
  return ns.GetDB and ns.GetDB()
end

local function Supported()
  return config and config.clients[ns.CLIENT] == true
end

local function Key(unit)
  local value = Read(ns.CanonUnit, unit)
  return type(value) == "string" and value ~= "" and value or nil
end

local function Alive(unit)
  return Read(UnitExists, unit) == true and Read(UnitIsDeadOrGhost, unit) == false
    and (not UnitIsConnected or Read(UnitIsConnected, unit) == true)
end

---------------------------------------------------------------------------
-- Ranking: allies by how many observed enemies target them
---------------------------------------------------------------------------
-- Runs on unit events in large groups: records are reused, never rebuilt.
local allies, pool, pooled = {}, {}, 0
local RAID, PARTY = ns.Util.UnitTokens("raid", 40), ns.Util.UnitTokens("party", 4)
local NAMEPLATES = ns.Util.UnitTokens("nameplate", 40)

local function AddAlly(unit)
  if not Alive(unit) then return end
  local key = Key(unit)
  if not key or allies[key] then return end
  pooled = pooled + 1
  local ally = pool[pooled]
  if not ally then ally = {}; pool[pooled] = ally end
  ally.key, ally.unit, ally.count = key, unit, 0
  allies[key] = ally
end

local function Allies()
  wipe(allies)
  pooled = 0
  AddAlly("player")
  local n = Read(GetNumGroupMembers) or 0
  local raid = Read(IsInRaid) == true
  local tokens = raid and RAID or PARTY
  for i = 1, math.min(#tokens, raid and n or math.max(0, n - 1)) do AddAlly(tokens[i]) end
  return allies
end

local function Limit(db)
  return math.max(1, math.min(config.limit, math.floor(tonumber(db.pressureCount) or config.limit)))
end

-- Fills `ranked` with up to `limit` allies, most targeted first; ties keep
-- the previous order so badges don't jump.
local counted = {}
local function RankOrder(a, b)
  if a.count ~= b.count then return a.count > b.count end
  local pa, pb = previous[a.key] or math.huge, previous[b.key] or math.huge
  if pa ~= pb then return pa < pb end
  return a.key < b.key
end

local function Collect(allies, limit)
  wipe(counted)
  for key, enemy in pairs(ns.enemies or {}) do
    local unit = enemy.unit
    if unit and not enemy.dead and not counted[key] and Alive(unit)
      and Read(UnitIsPlayer, unit) == true and Key(unit) == key then
      counted[key] = true
      local target = unit .. "target"
      local allyKey = Alive(target) and Read(UnitIsPlayer, target) == true and Key(target)
      local ally = allyKey and allies[allyKey]
      if ally then ally.count = ally.count + 1 end
    end
  end
  wipe(ranked)
  for _, ally in pairs(allies) do
    if ally.count >= config.minimumEnemies then ranked[#ranked + 1] = ally end
  end
  table.sort(ranked, RankOrder)
  for i = #ranked, limit + 1, -1 do ranked[i] = nil end
  wipe(previous)
  for i, ally in ipairs(ranked) do previous[ally.key] = i end
end

---------------------------------------------------------------------------
-- Drawing: one badge per ranked ally, anchored to their nameplate
---------------------------------------------------------------------------
local FILL_ALPHA, EDGE_ALPHA, EDGE_ALPHA_SHOWN = 0.94, 0.65, 0.8

local function HideMarker(marker)
  marker:Hide()
  marker.anchor, marker.plateUnit = nil, nil
  marker:ClearAllPoints()
end

local function Clear()
  wipe(ranked)
  wipe(previous)
  for _, marker in pairs(markers) do HideMarker(marker) end
end

local function UsableFrame(frame)
  return frame and not (frame.IsForbidden and frame:IsForbidden())
    and frame.IsShown and frame:IsShown()
end

local function Plate(ally)
  local get = C_NamePlate and C_NamePlate.GetNamePlateForUnit
  if not get then return nil end
  -- Some nameplate addons/clients accept raid tokens; others require the
  -- actual nameplate token. Always verify the current identity before use.
  local plate = Read(get, ally.unit)
  if UsableFrame(plate) then
    local token = plate.namePlateUnitToken
    if Plain(token) and type(token) == "string" and Read(UnitIsPlayer, token) == true
      and Key(token) == ally.key then return plate, token end
  end
  for _, unit in ipairs(NAMEPLATES) do
    if Read(UnitExists, unit) == true and Read(UnitIsPlayer, unit) == true and Key(unit) == ally.key then
      plate = Read(get, unit)
      if UsableFrame(plate) then return plate, unit end
    end
  end
end

-- Backdrop colours (not Theme.Paint regions): set here and on theme change.
local function PaintBackdrop(marker)
  local edge = marker.color or config.color
  marker:SetBackdropColor(Theme.Color("hudBg", FILL_ALPHA))
  marker:SetBackdropBorderColor(edge[1], edge[2], edge[3], marker.color and EDGE_ALPHA_SHOWN or EDGE_ALPHA)
end
Theme.OnChange(function()
  for _, marker in pairs(markers) do PaintBackdrop(marker) end
end)

-- Outlined text with a black shadow: badges sit over the world.
local function Label(parent, role, color)
  return Theme.Shadow(Theme.Text(parent, role, color), "black")
end

local function MakeMarker(index)
  local marker = CreateFrame("Frame", "HighgroundPressure" .. index, UIParent, "BackdropTemplate")
  marker:SetSize(config.size, config.size)
  marker:SetFrameStrata("HIGH")
  marker:EnableMouse(false)
  marker:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  PaintBackdrop(marker)
  marker.icon = marker:CreateTexture(nil, "ARTWORK")
  marker.icon:SetPoint("TOPLEFT", 3, -3)
  marker.icon:SetPoint("BOTTOMRIGHT", -3, 3)
  -- Blizzard's tank-role artwork is a shield and exists on the Cata client.
  -- Use the spell shield if a custom client lacks the role-texture helper.
  local ok, left, right, top, bottom = pcall(GetTexCoordsForRoleSmallCircle, "TANK")
  if ok and left and right and top and bottom then
    marker.icon:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES")
    marker.icon:SetTexCoord(left, right, top, bottom)
  else
    marker.icon:SetTexture(config.fallbackTexture)
    marker.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  end
  marker.count = Label(marker, "badgeCount", "white")
  marker.count:SetPoint("CENTER")
  marker.label = Label(marker, "badgeLabel", config.color)
  marker.label:SetPoint("TOP", marker, "BOTTOM", 0, -2)
  marker:Hide()
  markers[index] = marker
  return marker
end

-- A language change rewrites every label on its next update. Watched
-- targets are weak keys: ShowMarker keeps this table alive through its
-- reused values, and markers itself holds only frames.
local labels = { values = {} }
if ns.Localization and ns.Localization.Watch then
  ns.Localization.Watch(labels, function() for _, m in pairs(markers) do m.labelCount = nil end end)
end

local function ShowMarker(index, ally, isPreview)
  local plate, unit = Plate(ally)
  local ownFrame = not plate and ally.unit == "player" and UsableFrame(PlayerFrame) and PlayerFrame
  local anchor = plate or ownFrame
  local marker = markers[index]
  if not anchor then
    if marker then HideMarker(marker) end
    return
  end
  marker = marker or MakeMarker(index)
  -- Re-anchor only when the frame changes; HideMarker forgets the anchor.
  if marker.anchor ~= anchor then
    marker.anchor = nil
    marker:ClearAllPoints()
    marker:SetClampedToScreen(ownFrame and true or false)
    local ok
    if ownFrame then
      ok = pcall(marker.SetPoint, marker, "RIGHT", anchor, "LEFT", -8, 0)
    else
      ok = pcall(marker.SetPoint, marker, "BOTTOM", anchor, "TOP", 0, config.offsetY)
    end
    if not ok then HideMarker(marker); return end
  end
  marker.anchor, marker.plateUnit = anchor, unit
  local color = ally.count >= config.urgentCount and config.urgentColor or config.color
  if marker.color ~= color or not marker:IsShown() then
    marker.color = color
    PaintBackdrop(marker)
  end
  Theme.Tint(marker.icon, marker.color)
  marker.count:SetText(ally.count)
  -- Updates follow every burst window: format only when the text changes.
  local preview = isPreview and true or false
  if marker.labelCount ~= ally.count or marker.labelPreview ~= preview then
    marker.labelCount, marker.labelPreview = ally.count, preview
    local values = labels.values
    values.value1 = preview and ns.Locale:Get("highground.focus.test.cc6e1d") or ""
    values.ally_count = ally.count
    marker.label:SetText(ns.Locale:Format("highground.focus.value1_ally_count_targeting.a724df", values))
  end
  Theme.Paint(marker.label, marker.color)
  marker:Show()
end

---------------------------------------------------------------------------
-- Driver and command
---------------------------------------------------------------------------
local function Live()
  return not preview and ns.IsActive and ns.IsActive() and not ns.Core.matchEnded and ns.Core.On("pressure")
end

local function Running() return preview or Live() end

local function Update()
  local db = DB()
  if not Supported() or not db or not Running() then preview = false; Clear(); return end
  local allies = Allies()
  if preview then
    Clear()
    local ally = allies[Key("target") or ""] or allies[Key("player") or ""]
    if ally then ally.count = 4; ShowMarker(1, ally, true) end
    return
  end
  Collect(allies, Limit(db))
  for i, ally in ipairs(ranked) do ShowMarker(i, ally) end
  for i = #ranked + 1, config.limit do if markers[i] then HideMarker(markers[i]) end end
end

function ns.UpdatePressure()
  local ok, err = pcall(Update)
  if not ok then
    Clear()
    local db = DB()
    if db then db.pressureError = tostring(err) end
  end
end

function ns.PressurePreviewActive() return preview end

function ns.PressureCommand(arg, say)
  if not Supported() then say(ns.Locale:Get("highground.focus.enemy_focus_markers_are_available_on_cata.41ff59")); return end
  local db = DB()
  if not db then return end
  local sub, value = arg:match("^(%S*)%s*(.-)$")
  if arg == "on" or arg == "off" then
    ns.Core.SetFeature("pressure", sub == "on")
  elseif sub == "count" then
    local n = tonumber(value)
    if not n or n < 1 or n > config.limit or n ~= math.floor(n) then
      say("/hg pressure count 1-" .. config.limit); return
    end
    db.pressureCount = n
  elseif arg == "test" then
    preview = not preview
    ns.PvPEvents.Refresh()
  elseif arg ~= "" and arg ~= "status" then
    say("/hg pressure [on||off||count 1-" .. config.limit .. "||test]"); return
  end
  if sub ~= "on" and sub ~= "off" then ns.UpdatePressure() end
  if preview then
    say(ns.Locale:Get("highground.focus.enemy_focus_preview_shield_with_4_targeting.1b0baf"))
  else
    say(ns.Locale:Format("highground.focus.enemy_focus_markers_value2_up_to_value4.843948", { value2 = ns.Locale:Get(ns.Core.On("pressure") and "shared.copy.on.db3d40" or "shared.copy.off.ad5048"), value4 = Limit(db) }))
    for _, ally in ipairs(ranked) do say(ns.Locale:Format("highground.focus.value1_ally_count_enemies_targeting.ceb231", { value1 = ns.Core.DisplayName(ally.key:match("^[^-]+"), true), ally_count = ally.count })) end
  end
  if db.pressureError then say(ns.Locale:Format("highground.focus.last_marker_error_db_pressureerror.1831e9", { db_pressureError = ns.Util.ErrorLine(db.pressureError) })) end
end

-- Other clients cannot read the target tokens: no timer or events there.
if not Supported() then return end
-- Plates appearing in a fight and enemies retargeting arrive in bursts:
-- one update per window, plus the regular interval.
local pressure = ns.Throttle.New(config.eventSeconds, ns.UpdatePressure, "pressure")
local function Idle()
  pressure:Cancel()
  Clear()
end

function ns.PressureChanged()
  preview = false
  pressure:Cancel()
  ns.UpdatePressure()
end

local ticker = ns.PvPEvents.Every(config.updateSeconds, function() pressure:Run() end,
  "pressure", Running, "battlegrounds", Idle)
local function Request() pressure:Request() end
-- A teammate changing target does not change which allies enemies target.
local teammates = {}
for _, unit in ipairs(RAID) do teammates[unit] = true end
for _, unit in ipairs(PARTY) do teammates[unit] = true end
ns.Util.Events({
  PLAYER_ENTERING_WORLD = function()
    preview, ticker.handle.elapsed = false, 0
    Idle()
    ns.PvPEvents.Refresh()
  end,
}, "pressure", "battlegrounds")

ns.PvPEvents.Listen({
  NAME_PLATE_UNIT_REMOVED = function(_, unit)
    for _, marker in pairs(markers) do if marker.plateUnit == unit then HideMarker(marker) end end
  end,
}, "pressure", Running, "battlegrounds")

ns.PvPEvents.Listen({
  GROUP_ROSTER_UPDATE = Request,
  UNIT_TARGET = function(_, unit) if not teammates[unit] then Request() end end,
  NAME_PLATE_UNIT_ADDED = Request,
}, "pressure", Live, "battlegrounds")
