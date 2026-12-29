local _, ns = ...
local Core = ns.Core

---------------------------------------------------------------------------
-- Capture probe (/hg cap probe): other players' banner casts may never
-- reach the client, so look for any other sign that a capture is under way.
-- While on, in a live battleground, every event that could carry one is
-- kept for the last PROBE_WINDOW seconds; when "X has assaulted the Y!"
-- arrives, everything about X in that window (plus anything touching a
-- game object, and world-state changes) is saved to HighgroundDB.capProbe,
-- newest first, together with X's map positions if X is in your group.
---------------------------------------------------------------------------
Core.PROBE_WINDOW = 12 -- seconds before an announcement worth keeping
Core.PROBE_KEEP = 6 -- assaults kept in HighgroundDB.capProbe
Core.PROBE_MAX_ROWS = 120 -- rows per saved assault

-- A noisy fight can produce thousands of events in the observation
-- window. Reuse a bounded ring and save the newest matching rows.
local MAX_EVENTS = 2048
local buffer, head, count = {}, 1, 0
local tracks = {} -- [character key] = { { at, x, y }, ... } group positions

-- Combat-log subevents that fire constantly and never mean a capture.
local NOISE = {
  SWING_DAMAGE = true, SWING_MISSED = true, RANGE_DAMAGE = true, RANGE_MISSED = true,
  SPELL_DAMAGE = true, SPELL_MISSED = true, SPELL_HEAL = true, SPELL_ENERGIZE = true,
  SPELL_PERIODIC_DAMAGE = true, SPELL_PERIODIC_MISSED = true, SPELL_PERIODIC_HEAL = true,
  SPELL_PERIODIC_ENERGIZE = true, SPELL_ABSORBED = true, DAMAGE_SHIELD = true,
  DAMAGE_SHIELD_MISSED = true, SPELL_DRAIN = true, SPELL_LEECH = true,
}

local function Name(v)
  return Core.plain(v) and type(v) == "string" and v ~= "" and v or nil
end

local function Index(offset) return (head + offset - 1) % MAX_EVENTS + 1 end

local function Add(kind, who, text)
  local i = Index(count)
  local row = buffer[i] or {}
  row.at, row.kind, row.who, row.text = GetTime(), kind, who, ns.Text.ClipBytes(text, 255)
  buffer[i] = row
  if count == MAX_EVENTS then head = Index(1) else count = count + 1 end
end

local function Prune(now)
  while count > 0 and now - buffer[head].at > Core.PROBE_WINDOW do
    local old = buffer[head]
    old.who, old.text = nil, nil
    head, count = Index(1), count - 1
  end
end

local function Values(...)
  local out = {}
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    out[#out + 1] = Core.plain(v) and tostring(v) or "?"
  end
  return table.concat(out, " ")
end

local function OnCombatLog()
  local _, sub = CombatLogGetCurrentEventInfo()
  if not Name(sub) or NOISE[sub] then return end
  local info = { CombatLogGetCurrentEventInfo() }
  local srcGUID, srcName, dstGUID, dstName = info[4], info[5], info[8], info[9]
  local object = (type(srcGUID) == "string" and srcGUID:find("^GameObject"))
    or (type(dstGUID) == "string" and dstGUID:find("^GameObject"))
  local who = Name(srcName) or Name(dstName)
  if not (who or object) then return end
  Add("log", object and "object" or Name(srcName), Values(sub, srcName, dstName, dstGUID, unpack(info, 12, 16)))
  local other = Name(dstName)
  if other and other ~= Name(srcName) then Add("log", other, ns.Locale:Format("battlegrounds.capprobe.as_target_sub.170639", { sub = sub })) end
end

local function OnUnitEvent(event, unit, ...)
  Add("unit", Core.CanonUnit(unit), Values(event, unit, ...))
end

local function OnWorld(event, ...) Add("world", "world", Values(event, ...)) end

local function OnChat(event, msg, sender) Add("chat", Name(sender) or "world", Values(event, msg)) end

-- Registered only while the probe is on in a tracked battleground.
local HANDLERS = {
  COMBAT_LOG_EVENT_UNFILTERED = OnCombatLog,
  UPDATE_UI_WIDGET = function(_, w)
    local id = Core.plain(w) and type(w) == "table" and ns.Util.value(w.widgetID)
    Add("world", "world", Values("UPDATE_UI_WIDGET", id or "?"))
  end,
}
for _, event in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_SUCCEEDED",
  "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_CHANNEL_START",
  "UNIT_SPELLCAST_DELAYED", "UNIT_AURA", "UNIT_FLAGS" }) do HANDLERS[event] = OnUnitEvent end
for _, event in ipairs({ "AREA_POIS_UPDATED", "VIGNETTES_UPDATED", "UPDATE_WORLD_STATES" }) do
  HANDLERS[event] = OnWorld
end
for _, event in ipairs({ "CHAT_MSG_EMOTE", "CHAT_MSG_TEXT_EMOTE", "CHAT_MSG_MONSTER_EMOTE",
  "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_RAID_BOSS_EMOTE", "CHAT_MSG_SYSTEM" }) do HANDLERS[event] = OnChat end

-- Group positions twice a second: does a capper stand still at the flag?
local function Sample()
  local now = GetTime()
  Prune(now)
  local mapID = ns.CurrentMapID and ns.CurrentMapID()
  if not (mapID and ns.UnitXY) then return end
  local units, n = ns.UnitTokens.Group()
  for i = 1, n do
    local unit = units[i]
    local key = Core.CanonUnit(unit)
    local x, y = ns.UnitXY(mapID, unit)
    if key and x and y then
      local t = tracks[key] or {}
      tracks[key] = t
      t[#t + 1] = { at = now, x = x, y = y }
      while t[1] and now - t[1].at > Core.PROBE_WINDOW do table.remove(t, 1) end
    end
  end
  -- Members who left the group or the map are no longer sampled.
  for key, t in pairs(tracks) do
    local last = t[#t]
    if not last or now - last.at > Core.PROBE_WINDOW then tracks[key] = nil end
  end
end

-- The switch is saved, but only a live battleground (not a preview) pays.
-- core/Events.lua calls this once ns.PvPEvents has loaded.
local function Live()
  return Core.db and Core.db.capProbeOn and ns.Caps.combatLog and ns.IsActive() or false
end
function Core.ListenCapProbe()
  ns.PvPEvents.Listen(HANDLERS, "capprobe", Live, "battlegrounds")
  ns.PvPEvents.Every(0.5, Sample, "capprobe", Live, "battlegrounds", Core.ClearCapProbe)
end

function Core.ClearCapProbe()
  head, count = 1, 0
  wipe(buffer)
  wipe(tracks)
end

function Core.SetCapProbe(on)
  if on and not ns.Util.ModuleEnabled("battlegrounds") then return end
  Core.db.capProbeOn = on or nil
  Core.ClearCapProbe()
  ns.PvPEvents.Refresh()
end

-- "X has assaulted the Y!": save what was seen of X before it.
function Core.CapProbeAssault(who)
  if not Live() then return end
  local key = Core.CaptureKey(who)
  if not key then return end
  local short = key:match("^[^-]+")
  if Core.CaptureKey(short) ~= key then short = nil end
  local now = GetTime()
  Prune(now)
  local rows = {}
  for i = count - 1, 0, -1 do
    local r = buffer[Index(i)]
    if r.who == key or short and r.who == short or r.who == "object" or r.who == "world" then
      rows[#rows + 1] = ns.Locale:Format("battlegrounds.capprobe.value1_r_kind_r_text.e1569b", {
        value1 = string.format("%.1f", now - r.at), r_kind = r.kind, r_text = r.text })
      if #rows == Core.PROBE_MAX_ROWS then break end
    end
  end
  for i = 1, math.floor(#rows / 2) do
    local other = #rows - i + 1
    rows[i], rows[other] = rows[other], rows[i]
  end
  local path = {}
  for _, p in ipairs(tracks[key] or {}) do
    if now - p.at <= Core.PROBE_WINDOW then
      path[#path + 1] = ns.Locale:Format("battlegrounds.capprobe.value1_p_x_p_y.0cdeca", {
        value1 = string.format("%.1f", now - p.at), p_x = string.format("%.4f", p.x), p_y = string.format("%.4f", p.y) })
    end
  end
  local list = Core.db.capProbe or {}
  Core.db.capProbe = list
  table.insert(list, 1, { t = date("%H:%M:%S"), who = who, me = Core.IsMe(key),
    rows = rows, path = path, seen = count, positions = next(tracks) ~= nil })
  while #list > Core.PROBE_KEEP do table.remove(list) end
end
