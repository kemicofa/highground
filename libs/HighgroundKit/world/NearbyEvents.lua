local _, ns = ...
local Nearby, U, Core = ns.Nearby, ns.Util, ns.Core
local Read, Guard, Call, Plain = U.read, U.Guard, U.call, U.value
local HIDE, Hostile = ns.Stealth.spells, ns.Stealth.Hostile

-- Cata: hostile players in the combat log, sighted without a unit token.
-- Runs for every combat-log row: no tables, and repeats within a second
-- skip the class lookup and the history/bounty work.
local HOSTILE, PLAYER = 0x40, 0x400
local band = bit.band
local function LogHostile(guid, name, flags)
  if type(flags) ~= "number" or band(flags, HOSTILE) == 0 or band(flags, PLAYER) == 0
    or type(name) ~= "string" then return end
  local e = Nearby.seen[name]
  local class = e and e.class
  if not class then
    local _, token = Call(GetPlayerInfoByGUID, guid)
    class = Plain(token)
  end
  return name, Nearby.Note(name, class, nil, nil, nil, true)
end

function Nearby.OnCombatLog()
  if Nearby.State() ~= "tracking" then return end
  local _, sub, _, srcGUID, srcName, srcFlags, _, dstGUID, dstName, dstFlags, _, spellId = CombatLogGetCurrentEventInfo()
  local source, newSource = LogHostile(srcGUID, srcName, srcFlags)
  local target, newTarget = LogHostile(dstGUID, dstName, dstFlags)
  local spell = HIDE[spellId]
  if spell and sub == "SPELL_CAST_SUCCESS" and source then
    Nearby.Hid(source, spellId)
  elseif spell and sub == "SPELL_AURA_APPLIED" and target then
    Nearby.Hid(target, spellId)
  elseif spell and sub == "SPELL_AURA_REMOVED" and spell.fades and target then
    Nearby.Shown(target, nil, true)
  end
  if newSource or newTarget or (spell and (source or target)) then Nearby.Refresh() end
end

-- Seed tokens already present on login; plate events also cover tokens
-- above 40. Removing a token takes effect even before UnitExists changes.
local units = { target = true, mouseover = true, focus = true, softenemy = true }
for i = 1, 40 do units["nameplate" .. i] = true end
local function IsPlate(unit)
  return type(unit) == "string" and Plain(unit) and unit:match("^nameplate%d+$")
end

-- Count distinct living enemies currently observable by this client.
-- Combat-log-only sightings and old rows cannot confirm current presence.
local counted, present = {}, {}
function Nearby.Count()
  wipe(present)
  if Nearby.State() ~= "tracking" then return 0 end
  local count = 0
  wipe(counted)
  for unit in pairs(units) do
    if Read(UnitExists, unit) and Read(UnitIsVisible, unit) and Nearby.IsEnemy(unit)
      and not Read(UnitIsDeadOrGhost, unit) then
      local key = ns.Stealth.UnitKey(unit)
      local name = Core.Canon(key)
      if name then present[unit] = key end
      if name and not counted[name] then counted[name], count = true, count + 1 end
    end
  end
  return count
end
local function Listed(unit)
  local key = present[unit]
  local e = key and Nearby.seen[key]
  return e and e.personalLast
end

-- Nameplates, target, focus and mouseover change many times a second in a
-- fight. Sightings are noted at once; the panel redraws at most ten times
-- a second. The poll redraws at once and replaces a waiting redraw. Hosts
-- without ns.Throttle redraw on every event.
local function Update() Nearby.Update() end
local redraw = ns.Throttle and ns.Throttle.New(0.1, Update, "nearby")
local function Refresh()
  if redraw then redraw:Request() else Guard("nearby", Nearby.Update) end
end
Nearby.Refresh = Refresh

-- A plate can arrive a few frames before its owner, name or visibility.
-- One shared timer retries only those tokens at about 50, 150 and 350 ms.
-- Never cache an identity across removal or infer it from another player.
local waiting, retry = {}, U.Delay("nearby retries")
local function Retry()
  if not next(waiting) then return end
  if Nearby.State() ~= "tracking" then wipe(waiting); return end
  local found = false
  for unit, tick in pairs(waiting) do
    tick = tick + 1
    waiting[unit] = tick
    if tick == 1 or tick == 3 or tick == 7 then
      local ok, _, name = Guard("nearby", Nearby.NoteUnit, unit, true)
      if ok and name then found = true end
      if not ok or name or tick == 7 or (Read(UnitExists, unit) and not Read(UnitIsPlayer, unit)) then
        waiting[unit] = nil
      end
    end
  end
  if next(waiting) and retry.Start(0.05, Retry) == false then wipe(waiting) end
  if found then Refresh() end
end

local function Inspect(unit, arrival)
  local ok, _, name = Guard("nearby", Nearby.NoteUnit, unit, true)
  if not ok or name then waiting[unit] = nil; return name end
  if not arrival then return end
  if Read(UnitExists, unit) then
    if not Read(UnitIsPlayer, unit) or Read(UnitIsFriend, "player", unit) then return end
  elseif not IsPlate(unit) then return end
  waiting[unit] = 0
  if not retry.pending and retry.Start(0.05, Retry) == false then wipe(waiting) end
end
local function Observe(unit)
  waiting[unit] = nil
  -- Leave the first redraw available for the player, not a loading plate.
  if Inspect(unit, true) or present[unit] then Refresh() end
end

-- Retail and Forever: an enemy cast can be the first event with a readable
-- player. Spell details are needed only to identify a hiding spell.
function Nearby.OnUnitCast(unit, spellId)
  if not (Plain(unit) and units[unit]) then return end
  local hiding = HIDE[Plain(spellId) or 0]
  if Listed(unit) and not hiding then return end
  if not Read(UnitIsPlayer, unit) then return end
  local changed, name = Nearby.NoteUnit(unit, true)
  if not name then return end
  waiting[unit] = nil
  if hiding and Hostile(unit) then
    Nearby.Hid(name, spellId)
    changed = true
  end
  if changed or not present[unit] then Refresh() end
end

-- On world entry and when resuming, include plates already displayed above
-- the seeded token range. Never walk the plate frames on each unit event.
local function PlateToken(plate) return plate.namePlateUnitToken end
local function Plates()
  local plates = C_NamePlate and Read(C_NamePlate.GetNamePlates)
  if type(plates) ~= "table" then return end
  for _, plate in ipairs(plates) do
    local unit = type(plate) == "table" and Read(PlateToken, plate)
    if IsPlate(unit) then
      units[unit] = true
      if not Read(UnitExists, unit) then Inspect(unit, true) end
    end
  end
end
local function ScanUnits(arrival)
  if arrival then retry.Stop(); wipe(waiting); Plates() end
  for unit in pairs(units) do
    if Read(UnitExists, unit) then Inspect(unit, arrival) end
  end
end
-- Off or paused, nothing lists the sightings: forgotten ones still go.
local function Forget()
  local now, forget = GetTime(), Core.O("nearbyForget")
  if not forget then return end
  for name, e in pairs(Nearby.seen) do
    if now - e.last > forget then Nearby.seen[name] = nil end
  end
end
local function Scan(event)
  local resumed = Nearby.SyncEvents()
  if Nearby.State() == "tracking" then
    if not resumed then ScanUnits(event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA") end
  else
    Forget()
  end
  if redraw then redraw:Run() else Guard("nearby", Nearby.Update) end
end
-- Aura and flag updates also arrive for every creature and pet with a
-- plate, many times a second. Only players can be counted or listed.
local function Player(unit) return Plain(unit) and units[unit] and Read(UnitIsPlayer, unit) end
local function UnitChanged(event, unit)
  if not Player(unit) then return end
  -- Most flag changes leave a counted player alive, visible and hostile.
  if event == "UNIT_FLAGS" and Listed(unit) and not Read(UnitIsDeadOrGhost, unit)
    and Read(UnitIsVisible, unit) and Nearby.IsEnemy(unit) then return end
  if Inspect(unit) or present[unit] then Refresh() end
end
local function Aura(_, unit)
  if not Player(unit) then return end
  local changed, name = Nearby.NoteUnit(unit, true)
  if changed or (name and waiting[unit]) then Refresh() end
  if name then waiting[unit] = nil end
end

-- Registered only while the list can track: in the open world with the
-- feature on. Instances and a disabled feature receive none of these.
local live = {
  PLAYER_REGEN_ENABLED = Scan,
  NAME_PLATE_UNIT_ADDED = function(_, unit)
    if not IsPlate(unit) then return end
    units[unit] = true
    Observe(unit)
  end,
  NAME_PLATE_UNIT_REMOVED = function(_, unit)
    if not IsPlate(unit) then return end
    units[unit], waiting[unit] = nil, nil
    if present[unit] then present[unit] = nil; Refresh() end
  end,
  UPDATE_MOUSEOVER_UNIT = function() Observe("mouseover") end,
  PLAYER_TARGET_CHANGED = function() Observe("target") end,
  PLAYER_SOFT_ENEMY_CHANGED = function() Observe("softenemy") end,
  PLAYER_FOCUS_CHANGED = function() Observe("focus") end,
  UNIT_AURA = Aura,
  UNIT_NAME_UPDATE = UnitChanged,
  UNIT_FLAGS = UnitChanged,
  UNIT_FACTION = UnitChanged,
  UNIT_TARGETABLE_CHANGED = UnitChanged,
}
if not ns.Caps.combatLog then
  live.UNIT_SPELLCAST_SUCCEEDED = function(_, unit, _, spellId)
    Guard("nearby", Nearby.OnUnitCast, unit, spellId)
  end
end
if ns.Caps.combatLog and CombatLogGetCurrentEventInfo then
  live.COMBAT_LOG_EVENT_UNFILTERED = function() U.RunGuarded("nearby", Nearby.OnCombatLog) end
end

local handlers = { PLAYER_ENTERING_WORLD = Scan, ZONE_CHANGED_NEW_AREA = Scan }
for event, fn in pairs(live) do handlers[event] = fn end
local frame = U.Events(handlers, "nearby events", "nearby")
Nearby.events = frame

-- Registration follows Nearby.State(); the frame starts with every event.
local registered = true
function Nearby.SyncEvents()
  if ns.NearbyHistory and ns.NearbyHistory.SyncEvents then ns.NearbyHistory.SyncEvents() end
  local want = Nearby.State() == "tracking"
  if want == registered then return end
  registered = want
  for event in pairs(live) do
    if frame.handlers[event] then
      if want then pcall(frame.RegisterEvent, frame, event) else pcall(frame.UnregisterEvent, frame, event) end
    end
  end
  if want then ScanUnits(true); return true end
  retry.Stop()
  wipe(waiting)
  wipe(present)
  if redraw then redraw:Cancel() end
end

-- Keep target, soft enemy, focus and mouseover sightings fresh as well as plates;
-- poll visibility, hostility and deaths even when a unit event is missed.
-- The same poll notices the feature switch and starts or stops tracking.
U.Every(1, Scan, "nearby", "nearby")
