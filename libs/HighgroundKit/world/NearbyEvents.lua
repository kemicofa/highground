local _, ns = ...
local Nearby, U, Core = ns.Nearby, ns.Util, ns.Core
local Read, Guard, Call, Plain = U.read, U.Guard, U.call, U.value
local Stealth = ns.Stealth
local HIDE, Hostile = ns.Stealth.spells, ns.Stealth.Hostile

-- Some observations include the local realm while others omit it. Keep
-- the first spelling in use for the row, its secure action and its map pin.
local function Key(name)
  if not name or Nearby.seen[name] then return name end
  local canon = Core.Canon(name)
  if Nearby.seen[canon] then return canon end
  local short = name:match("^([^-]+)%-")
  if short and Nearby.seen[short] and Core.Canon(short) == canon then return short end
  return name
end

local lastAlert = -math.huge
local function Alert(name)
  if ns.NearbyHistory and ns.NearbyHistory.Muted and ns.NearbyHistory.Muted(name) then return end
  local now = GetTime()
  if not (ns.Timers.DB() and ns.Alerts.Allowed("nearby", "sound")) or now - lastAlert < Nearby.ALERT_GAP then return end
  lastAlert = now
  if U.Notify then U.Notify("nearby", name, nil, ns.Alerts.cues.nearby) else Nearby.Sound() end
end

-- Still remembered, and fully noted less than a second ago.
local function Recent(e, now)
  return e and not e.by and e.epoch == ns.WorldLayer.epoch and now - e.last <= Core.O("nearbyForget") and now - (e.noted or -math.huge) < 1
end

-- A sighting. Returns true for a new (or forgotten and back) enemy.
-- burst: a combat-log repeat, which can arrive many times a second. Within
-- a second of the last full sighting it only keeps the enemy fresh; zone,
-- history and bounty sightings skip repeated events for the same enemy.
-- An enemy only someone else saw is new to you: it sounds and counts as met.
local function Record(name, class, level, guild, unit, burst, guid)
  local now = GetTime()
  local e = Nearby.seen[name]
  if burst and Recent(e, now) then
    e.last, e.personalLast = now, now
    return false
  end
  e = e and (e.personal or e)
  local fresh = not e or not e.personalLast or now - e.personalLast > Core.O("nearbyForget")
  e = e or { name = name, first = now }
  if Plain(guid) and not e.class then
    local _, token = Call(GetPlayerInfoByGUID, guid)
    class = Plain(token)
  end
  e.class, e.level, e.guild = class or e.class, level or e.level, guild or e.guild
  e.zone = U.ZoneName()
  if fresh then e.first, e.hidden, e.logOnly = now, nil, burst and not unit or nil end
  if e.logOnly and unit then e.logOnly = nil end
  e.last, e.noted, e.personalLast = now, now, now
  Nearby.seen[name] = e
  if ns.WorldShare then ns.WorldShare.Local(e, unit) end
  if fresh then Alert(name) end
  if ns.NearbyHistory then ns.NearbyHistory.Seen(e, fresh) end
  if ns.Bounty then ns.Bounty.Spot(name, e.class, false, unit) end
  return fresh
end

function Nearby.Note(name, class, level, guild, unit, burst)
  if type(name) ~= "string" or not Plain(name) or name == "" then return end
  return Record(Key(name), class, level, guild, unit, burst)
end

local function StealthOn() return ns.Timers.DB() and Core.O("nearbyStealth") end

-- An enemy cast a spell that hides them.
function Nearby.Hid(name, spellId)
  if StealthOn() then Stealth.Hid(Nearby.seen[Key(name)], spellId, true) end
end

-- They show again: the stealth faded or broke.
function Nearby.Shown(name, unit, confirmed)
  local e = Nearby.seen[Key(name)]
  if StealthOn() then Stealth.Shown(e, unit, true, confirmed)
  elseif e then e.hidden = nil end
end

-- Flight passengers are still sightings even when they cannot be attacked.
-- Keep this exception in Nearby; combat observers use Stealth.Hostile.
function Nearby.IsEnemy(unit)
  if Hostile(unit) then return true end
  if not (Read(UnitIsPlayer, unit) and Read(UnitOnTaxi, unit)) then return false end
  local mine, theirs = Read(UnitFactionGroup, "player"), Read(UnitFactionGroup, unit)
  return (mine == "Alliance" and theirs == "Horde") or (mine == "Horde" and theirs == "Alliance")
end

-- A unit token you can see: attackable players or opposing flight passengers.
-- Return whether the panel changed and the observed name. During bursts
-- of aura, cast and identity updates, refresh a known unit once per second.
function Nearby.NoteUnit(unit, burst)
  if Nearby.State() ~= "tracking" then return end
  if not (Nearby.IsEnemy(unit) and Read(UnitIsVisible, unit)) then return end
  local name = Key(Stealth.UnitKey(unit))
  if not name then return end
  local e = Nearby.seen[name]
  local hidden, fresh, now = e and e.hidden, false, GetTime()
  -- A plate can fill in class, level and location before the next poll.
  local firstUnit = e and e.logOnly
  if burst and not firstUnit and Recent(e, now) then e.last, e.personalLast = now, now
  else
    local _, class = Call(UnitClass, unit)
    local level = Plain(Call(UnitLevel, unit))
    local guild = Plain(Call(GetGuildInfo, unit))
    fresh = Record(name, Plain(class), level, guild, unit)
  end
  e = Nearby.seen[name]
  if StealthOn() then Stealth.Observe(e, unit, true)
  else e.hidden = nil end
  return fresh or firstUnit or e.hidden ~= hidden, name
end

-- Cata: hostile players in the combat log, sighted without a unit token.
-- Runs for every combat-log row: no tables, and repeats within a second
-- skip the class lookup and the history/bounty work.
local HOSTILE, PLAYER = 0x40, 0x400
local band = bit.band
local function LogHostile(guid, name, flags)
  if type(flags) ~= "number" or band(flags, HOSTILE) == 0 or band(flags, PLAYER) == 0
    or type(name) ~= "string" or not Plain(name) or name == "" then return end
  name = Key(name)
  return name, Record(name, nil, nil, nil, nil, true, guid)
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
  for unit, active in pairs(units) do
    if active and Read(UnitExists, unit) and Read(UnitIsVisible, unit) and Nearby.IsEnemy(unit)
      and not Read(UnitIsDeadOrGhost, unit) then
      local key = Key(ns.Stealth.UnitKey(unit))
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
  return e and e.personalLast and Key(ns.Stealth.UnitKey(unit)) == key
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
local function CanRetry(unit)
  if not Read(UnitExists, unit) then return IsPlate(unit) end
  -- A failed/hidden lookup is not a confirmed creature.
  local player = Read(UnitIsPlayer, unit)
  return player == nil or player and not Read(UnitIsFriend, "player", unit)
end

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
      if not ok or name or tick == 7 or not CanRetry(unit) then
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
  if not arrival or not CanRetry(unit) then return end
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
  if changed or present[unit] ~= name then Refresh() end
end

-- On world entry and when resuming, include plates already displayed above
-- the seeded token range. Never walk the plate frames on each unit event.
local function PlateToken(plate) return plate.namePlateUnitToken end
local function Plates(resuming)
  local plates = C_NamePlate and Read(C_NamePlate.GetNamePlates)
  if type(plates) ~= "table" then
    -- A removed slot may have been filled while events were unregistered.
    -- Retry known slot numbers, including high ones, without carrying
    -- over any removed player's name or GUID.
    if resuming then
      for unit in pairs(units) do units[unit] = true end
    end
    return
  end
  for _, plate in ipairs(plates) do
    local unit = type(plate) == "table" and Read(PlateToken, plate)
    if IsPlate(unit) then
      units[unit] = true
      if not Read(UnitExists, unit) then Inspect(unit, true) end
    end
  end
end
local function ScanUnits(arrival, resuming)
  if arrival then retry.Stop(); wipe(waiting); Plates(resuming) end
  for unit, active in pairs(units) do
    if active and Read(UnitExists, unit) then Inspect(unit, arrival) end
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
    if not resumed then
      local entering = event == "PLAYER_ENTERING_WORLD"
      ScanUnits(entering or event == "ZONE_CHANGED_NEW_AREA", entering)
    end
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
    if units[unit] then units[unit] = false end
    waiting[unit] = nil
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
  if want then ScanUnits(true, true); return true end
  retry.Stop()
  wipe(waiting)
  wipe(present)
  if redraw then redraw:Cancel() end
end

-- Keep target, soft enemy, focus and mouseover sightings fresh as well as plates;
-- poll visibility, hostility and deaths even when a unit event is missed.
-- The same poll notices the feature switch and starts or stops tracking.
U.Every(1, Scan, "nearby", "nearby")
