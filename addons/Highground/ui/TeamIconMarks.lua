local _, ns = ...
local Core, Kit, Theme, Read = ns.Core, ns.Kit, ns.Theme, ns.Util.read

-- Team icons (core/TeamIcons.lua) above teammates' nameplates and on
-- Blizzard's raid and party frames. Like the healer cross, each badge is
-- our own UIParent child anchored to a plate or frame, and ignores the
-- mouse; on a frame it takes the frame's strata (Core.LayOverFrame).
-- A teammate's plate is found from their group token, so no nameplate's
-- identity is read: WoW Forever hides some of it in a match. A team icon replaces the teammate's green healer cross
-- (ui/HealerMarks.lua): above a plate it takes the cross's place, for the
-- same living, connected teammates and lifted the same way over a capture
-- bar; on a raid frame it sits on the left, on a party frame on the
-- portrait's corner. Badges follow events and a one-second check of the
-- frames, which run only while someone has an icon (core/TeamIconRules.lua
-- says who). While Battlegrounds is active they also follow its tick, just
-- before the crosses (Core.TickTeamIcons).
Core.teamIconPlates = {} -- pool of plate badges
Core.teamIconFrames = {} -- [frame name] = badge
local onPlate = {} -- [nameplate] = its badge
local SIZE, LIFT, LIFT_CAPPING = 28, 6, 24 -- lifts as the healer cross
local CLASS_INSET = 0.86 -- a class icon fits inside the ring
local FRAME_SCALE = 0.6
local STRANGER_SCALE = 0.75 -- strangers' automatic icons, beside your group's
local EMPTY = {}

function Core.MakeTeamIcon(parent, size)
  local b = CreateFrame("Frame", nil, parent or UIParent)
  b:SetSize(size or SIZE, size or SIZE)
  if not parent then b:SetFrameStrata("HIGH") end
  b:EnableMouse(false)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.ring = b:CreateTexture(nil, "OVERLAY")
  b.ring:SetAllPoints()
  b.ring:SetTexture(Core.TEAM_ICON_RING)
  b:Hide()
  return b
end

-- Draw an icon with its outline colour on a badge; without a colour (a
-- stranger's automatic icon) the outline hides.
function Core.PaintTeamIcon(b, icon, color)
  if b.iconID ~= icon then
    b.iconID = icon
    local cell = Core.TeamIconCell(icon)
    b.icon:ClearAllPoints()
    if cell then
      b.icon:SetAllPoints()
      b.icon:SetTexture(Core.TEAM_ICON_SHEET)
      local x, y = cell % 4, math.floor(cell / 4)
      b.icon:SetTexCoord(x / 4, (x + 1) / 4, y / 4, (y + 1) / 4)
    else
      local w = b:GetWidth() * CLASS_INSET
      b.icon:SetSize(w, w)
      b.icon:SetPoint("CENTER")
      Kit.ClassIcon(b.icon, icon)
    end
  end
  b.ring:SetShown(color ~= nil)
  if color then Theme.Tint(b.ring, Core.TeamIconColor(color)) end
end

-- A live badge's icon, outline and size: strangers' icons are smaller.
-- Returns the scale, which offsets divide by to stay in screen points.
local function Paint(b, mark, scale)
  Core.PaintTeamIcon(b, mark.icon, mark.color)
  scale = (scale or 1) * (mark.stranger and STRANGER_SCALE or 1)
  if b:GetScale() ~= scale then b:SetScale(scale) end
  return scale
end

local function HideBadge(b)
  if not b then return end
  b.anchor, b.y = nil, nil
  b:Hide()
  b:ClearAllPoints()
end

-- Where the healer cross would be: above the plate, higher over a capture
-- bar (features/battlegrounds/ui/CapPlates.lua).
local function Place(b, plate, scale)
  local lift = LIFT
  for _, bar in ipairs(Core.capPlates or EMPTY) do
    if bar.anchor == plate and bar:IsShown() then lift = LIFT_CAPPING; break end
  end
  lift = lift / scale
  if b.anchor == plate and b.y == lift then return true end
  b:ClearAllPoints()
  if not pcall(b.SetPoint, b, "BOTTOM", plate, "TOP", 0, lift) then
    b.anchor, b.y = nil, nil
    return false
  end
  b.anchor, b.y = plate, lift
  return true
end

local function PlatesOn() return Core.db and Core.On("teamIcons") and Core.On("teamIconPlates") end
local function FramesOn() return Core.db and Core.On("teamIcons") and Core.On("teamIconFrames") end

-- Whether icons can't show above teammates because the game hides friendly
-- player nameplates (ns.Nameplates). The game hides them by default outside
-- instances; raid and party frames still show icons.
function Core.TeamIconPlatesHidden()
  return PlatesOn() and ns.Nameplates ~= nil and ns.Nameplates.Get("friends") == false or false
end

-- The shown nameplate of a living, connected teammate other than you, as
-- the healer cross checks.
local function MemberPlate(key)
  local unit = Core.TeamIconUnit(key)
  if not unit or unit == "player" or Read(UnitIsUnit, unit, "player") == true
    or Read(UnitIsDeadOrGhost, unit) ~= false or Read(UnitIsConnected, unit) == false then return nil end
  local plate = Read(C_NamePlate.GetNamePlateForUnit, unit)
  if not plate or (plate.IsForbidden and Read(plate.IsForbidden, plate) ~= false)
    or Read(plate.IsShown, plate) ~= true then return nil end
  return plate
end

-- A badge above each teammate's plate with an icon.
local function UpdatePlates(marks, on)
  wipe(onPlate)
  local used = 0
  for key, mark in pairs(on and marks or EMPTY) do
    local plate = MemberPlate(key)
    local b = plate and (Core.teamIconPlates[used + 1] or Core.MakeTeamIcon())
    if b then
      Core.teamIconPlates[used + 1] = b
      if Place(b, plate, Paint(b, mark)) then
        used = used + 1
        b:Show()
        onPlate[plate] = b
      end
    end
  end
  for i = used + 1, #Core.teamIconPlates do HideBadge(Core.teamIconPlates[i]) end
end

-- Each raid frame's unit and visibility at its last update: the
-- one-second check redraws only frames that changed.
local lastUnit, lastShown = {}, {}

-- Raid frames and raid-style party frames (ui/HealerMarks.lua), then the
-- game's party frames without raid style: pooled as PartyFrame.MemberFrame1-4,
-- with no global name of their own.
local FRAMES, PARTY = {}, {}
for _, name in ipairs(Core.GROUP_FRAMES) do FRAMES[#FRAMES + 1] = name end
for i = 1, 4 do
  local name = "PartyFrame.MemberFrame" .. i
  FRAMES[#FRAMES + 1], PARTY[name] = name, "MemberFrame" .. i
end

local function Frame(name)
  if PARTY[name] then return PartyFrame and PartyFrame[PARTY[name]] end
  return _G[name]
end

local function Anchor(b, name, frame, scale)
  local inset = 4 / scale
  if PARTY[name] then
    return pcall(b.SetPoint, b, "CENTER", frame.Portrait or frame, "TOPLEFT", inset, -inset)
  end
  return pcall(b.SetPoint, b, "LEFT", frame, "LEFT", inset, 0)
end

local function UpdateFrame(name, marks)
  local frame = Frame(name)
  local unit = frame and frame.unit
  local shown = frame and frame:IsVisible() or false
  lastUnit[name], lastShown[name] = unit, shown
  local key = unit and shown and Core.CanonUnit(unit)
  local mark = key and marks[key]
  local b = Core.teamIconFrames[name]
  if not mark then return HideBadge(b) end
  if not b then
    b = Core.MakeTeamIcon()
    Core.teamIconFrames[name] = b
  end
  local scale = Paint(b, mark, FRAME_SCALE)
  if b.anchor ~= frame or b.anchorScale ~= scale then
    b:ClearAllPoints()
    if not Anchor(b, name, frame, scale) then return HideBadge(b) end
    Core.LayOverFrame(b, frame)
    b.anchor, b.anchorScale = frame, scale
  end
  b:Show()
end

local ticker, platesWere, framesWere

local function PlatesReady() return PlatesOn() and C_NamePlate and C_NamePlate.GetNamePlateForUnit and true or false end

function Core.UpdateTeamIconMarks()
  local marks = Core.TeamIconsResolved()
  local any = next(marks) ~= nil
  local plates = any and PlatesReady()
  UpdatePlates(marks, plates)
  local frames = any and FramesOn()
  for _, name in ipairs(FRAMES) do
    if frames then UpdateFrame(name, marks) else HideBadge(Core.teamIconFrames[name]) end
  end
  platesWere, framesWere = PlatesOn() and true or false, FramesOn() and true or false
  if ticker then
    if plates or frames then
      if not ticker.on then ticker.on = true; ticker.Start() end
    elseif ticker.on then
      ticker.on = false; ticker.Stop()
    end
  end
end

-- Frames that changed unit or visibility since their last update.
local function CheckFrames(marks)
  for _, name in ipairs(FRAMES) do
    local frame = Frame(name)
    local unit = frame and frame.unit
    if unit ~= lastUnit[name] or (frame and frame:IsVisible() or false) ~= lastShown[name] then UpdateFrame(name, marks) end
  end
end

-- Plates follow their events and deaths; frames move between units
-- without one.
local function Check()
  local marks = Core.TeamIconsResolved()
  local plates, frames = PlatesOn() and true or false, FramesOn() and true or false
  if next(marks) == nil or plates ~= platesWere or frames ~= framesWere then return Core.UpdateTeamIconMarks() end
  if plates and not Core.active then UpdatePlates(marks, PlatesReady()) end
  if frames then CheckFrames(marks) end
end

-- Battlegrounds tick stage before the healer crosses
-- (features/battlegrounds/core/Lifecycle.lua): badges follow deaths,
-- capture bars and frames at the crosses' pace, and the crosses then skip
-- every teammate with a badge (Core.TeamIconOn).
function Core.TickTeamIcons()
  local marks = Core.TeamIconsResolved()
  if next(marks) == nil then return end
  if PlatesOn() then UpdatePlates(marks, PlatesReady()) end
  if FramesOn() then CheckFrames(marks) end
end

-- Whether a badge shows on a nameplate token's plate or a frame name.
function Core.TeamIconOn(plateUnit, frameName)
  local b
  if plateUnit then
    local plate = C_NamePlate and Read(C_NamePlate.GetNamePlateForUnit, plateUnit)
    b = plate and onPlate[plate]
  elseif frameName then
    b = Core.teamIconFrames[frameName]
  end
  return b ~= nil and b:IsShown()
end

ticker = ns.Util.Every(1, Check, "team icons", "battlegrounds")
ticker.Stop()

-- In a match the tick follows plates; elsewhere their events do.
ns.Util.Events({
  NAME_PLATE_UNIT_ADDED = function()
    if Core.active then return end
    local marks = Core.TeamIconsResolved()
    if next(marks) ~= nil and PlatesReady() then UpdatePlates(marks, true) end
  end,
  NAME_PLATE_UNIT_REMOVED = function(_, unit)
    local plate = C_NamePlate and Read(C_NamePlate.GetNamePlateForUnit, unit)
    local b = plate and onPlate[plate]
    if b then onPlate[plate] = nil; HideBadge(b) end
  end,
}, "team icon markers", "battlegrounds")
