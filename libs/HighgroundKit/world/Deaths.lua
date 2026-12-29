local _, ns = ...
local U, Core = ns.Util, ns.Core
local D = { listeners = {} }
ns.PlayerDeaths = D
local Plain, Call = U.value, U.call
local HOSTILE, PLAYER = 0x40, 0x400
local hit, pending, dead, duel
local duelUntil = -math.huge

-- A death is delivered once, only when its fatal damage names a hostile
-- player. The nearby journal and bounty suggestions consume the same event.
-- Pets, environmental deaths and unreadable recaps do not imply a killer.
function D.Listen(fn) D.listeners[#D.listeners + 1] = fn end

local function World() return ns.Nearby.InWorld() and not duel and GetTime() >= duelUntil end

local function Enemy(flags)
  flags = Plain(flags)
  return type(flags) == "number" and flags >= 0 and flags <= 4294967295 and flags == math.floor(flags)
    and bit.band(flags, HOSTILE) ~= 0 and bit.band(flags, PLAYER) ~= 0
end

-- Kill events can outlive the unit. Prefer a matching visible identity,
-- then the GUID's full details. On Retail an empty realm means our own.
local units = { "target", "focus", "mouseover", "softenemy" }
for i = 1, 40 do units[#units + 1] = "nameplate" .. i end

function D.PlayerNameByGUID(guid)
  if not U.plain(guid) or type(guid) ~= "string" or not guid:find("^Player%-.") then return end
  for _, unit in ipairs(units) do
    if U.read(UnitGUID, unit) == guid then
      local full = Core.CanonUnit(unit)
      if full then return full end
    end
  end
  local _, _, _, _, _, name, second = U.call(GetPlayerInfoByGUID, guid)
  if U.secret(name) or U.secret(second) or type(name) ~= "string" or name == ""
    or name == UNKNOWNOBJECT or name == UNKNOWNBEING then return end
  if name:find("-", 1, true) then return Core.Canon(name) end
  if second == nil then return name end
  if type(second) ~= "string" then return end
  if second ~= "" and not (ns.Caps.hideRealmNames and name:find(" ", 1, true)) then
    name = name .. (ns.Caps.hideRealmNames and " " or "-") .. second
  end
  return Core.Canon(name)
end

local function Name(name, guid, combatLog)
  name, guid = Plain(name), Plain(guid)
  if type(name) ~= "string" or name == "" or name == UNKNOWNOBJECT or name == UNKNOWNBEING then return end
  if name:match("^[^-]+-.+$") or combatLog then return Core.Canon(name) end
  -- A recap can abbreviate a cross-realm name. Resolve it from a unit's
  -- GUID, or an unambiguous recent sighting; never silently assign our realm.
  local exact = D.PlayerNameByGUID(guid)
  if exact and exact:find("-", 1, true) then
    local short = exact:match("^[^-]+")
    if short == name or ns.Caps.hideRealmNames and short and short:match("^%S+") == name then return exact end
    return
  end
  local found, ambiguous
  local function Consider(canon)
    if not canon or canon:match("^([^-]+)") ~= name then return end
    if found and found ~= canon then ambiguous = true end
    found = canon
  end
  for _, unit in ipairs(units) do
    if Plain(Call(UnitIsPlayer, unit)) and Plain(Call(UnitCanAttack, "player", unit)) then
      Consider(Core.CanonUnit(unit))
    end
  end
  local now = GetTime()
  for key, entry in pairs(ns.Nearby.seen) do
    if entry.personalLast and now - entry.personalLast <= 10 and key:match("^([^-]+)") == name then
      Consider(Core.Canon(key))
    end
  end
  if not ambiguous then return found end
end

-- Overkill is -1 on a nonfatal hit. Zero includes an exact lethal hit.
local function Lethal(value)
  value = Plain(value)
  return type(value) == "number" and value >= 0 and value < math.huge
end

local function CombatLog()
  local _, sub, _, guid, name, flags, _, target, _, _, _, _, b, _, _, overkill = CombatLogGetCurrentEventInfo()
  -- Most rows involve other units: test the target before the instance check.
  if not U.plain(target) or target ~= U.read(UnitGUID, "player") or not World() then return end
  if not U.plain(sub) or type(sub) ~= "string" then return end
  if sub == "ENVIRONMENTAL_DAMAGE" or sub == "DAMAGE_SPLIT" then hit = nil; return end
  if sub:find("_DAMAGE$") or sub == "DAMAGE_SHIELD" then
    if sub == "SWING_DAMAGE" then overkill = b end
    if not Lethal(overkill) then hit = nil; return end
  elseif sub ~= "PARTY_KILL" and sub ~= "SPELL_INSTAKILL" then return end
  hit = Enemy(flags) and { name = Name(name, guid, true), at = GetTime() } or nil
end

local function Recap()
  local events = Plain(Call(C_DeathRecap and C_DeathRecap.GetRecapEvents))
  if type(events) ~= "table" then return end
  local latest, at, tied
  local count, last = 0, 0
  for i, value in pairs(events) do
    local ev = Plain(value)
    if type(ev) ~= "table" or type(i) ~= "number" or i < 1 or i ~= math.floor(i) then return end
    count, last = count + 1, math.max(last, i)
    local stamp = Plain(ev.timestamp)
    -- Include NPC/environmental hits in this comparison. Taking the latest
    -- *enemy* hit would blame a player for a later fall or creature attack.
    if type(stamp) ~= "number" or not (stamp >= 0 and stamp < math.huge) then return end
    if not at or stamp > at then latest, at, tied = ev, stamp, false
    elseif stamp == at then tied = true end
  end
  if not latest or last ~= count then return end -- a gap could hide the killing blow
  if tied or U.secret(latest.hideCaster) or latest.hideCaster or not Enemy(latest.sourceFlags)
    or U.secret(latest.event) or latest.event == "ENVIRONMENTAL_DAMAGE" or latest.event == "DAMAGE_SPLIT"
    or U.secret(latest.destGUID) or latest.destGUID and latest.destGUID ~= U.read(UnitGUID, "player")
    or U.secret(latest.overkill) or latest.overkill ~= nil and not Lethal(latest.overkill) then return nil, at end
  return Name(latest.sourceName, latest.sourceGUID, false), at
end

local function Cancel()
  if pending then pending.Stop() end
  hit = nil
end

local lastRecap
local function OnDeath()
  if dead then return end
  dead = true
  local scope = ns.Scope.Character()
  if not scope or not World() then Cancel(); return end
  local at = Plain(Call(GetServerTime)) or time()
  local zone = Plain(Call(GetRealZoneText)) or Plain(Call(GetZoneText)) or ns.Locale:Get("shared.sightings.unknown_location.4f20e4")
  local function Deliver(name, source)
    if not name or scope ~= ns.Scope.Character() or not World() then return end
    for _, fn in ipairs(D.listeners) do U.Guard("player death", fn, { name = name, at = at, zone = zone, source = source }) end
  end
  pending = pending or U.Delay("player death", true)
  if ns.Caps.combatLog then
    -- PLAYER_DEAD can arrive before the final combat-log entry.
    pending.Start(0.1, function()
      local fatal = hit
      hit = nil
      if fatal and GetTime() - fatal.at <= 2 then Deliver(fatal.name, "combat") end
    end)
  else
    -- A late recap can be empty or still show the previous death. Allow
    -- one more read, never a polling loop or a replay of an old hit.
    local retried
    local function Read()
      if scope ~= ns.Scope.Character() or not World() then return end
      local name, stamp = Recap()
      if stamp and (not lastRecap or stamp > lastRecap) then
        lastRecap = stamp
        Deliver(name, "recap")
      elseif not retried then
        retried = true
        pending.Start(0.5, Read)
      end
    end
    pending.Start(1, Read)
  end
end

local function Alive()
  if not Plain(Call(UnitIsDeadOrGhost, "player")) then
    dead = false
    Cancel()
  end
end

local function Duel() duel = true; Cancel() end
ns.Scope.Listen(Cancel)

-- Fatal hits are read only in the open world: instances receive no
-- combat-log events. Every instance entry or exit loads the world.
local frame
local function SyncLog()
  if not (frame and frame.handlers.COMBAT_LOG_EVENT_UNFILTERED) then return end
  if ns.Nearby.InWorld() then pcall(frame.RegisterEvent, frame, "COMBAT_LOG_EVENT_UNFILTERED")
  else pcall(frame.UnregisterEvent, frame, "COMBAT_LOG_EVENT_UNFILTERED") end
end

local handlers = {
  PLAYER_DEAD = OnDeath, PLAYER_ALIVE = Alive, PLAYER_UNGHOST = Alive,
  PLAYER_ENTERING_WORLD = function()
    Cancel()
    dead = Plain(Call(UnitIsDeadOrGhost, "player")) == true
    SyncLog()
  end,
  DUEL_REQUESTED = Duel, DUEL_COUNTDOWN = Duel,
  -- A lethal duel's finish notification can precede PLAYER_DEAD.
  DUEL_FINISHED = function() duel, duelUntil = false, GetTime() + 2; Cancel() end,
}
if ns.Caps.combatLog then handlers.COMBAT_LOG_EVENT_UNFILTERED = CombatLog end
frame = U.Events(handlers, "player deaths", { "nearby", "bounties" })
D.events = frame
