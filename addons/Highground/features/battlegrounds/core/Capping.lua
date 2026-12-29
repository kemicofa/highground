local _, ns = ...
local Core = ns.Core

---------------------------------------------------------------------------
-- Base captures in progress: clicking a banner is a cast on the capper, so
-- its progress is readable wherever the capper's cast is (their nameplate,
-- target, mouseover; Cata only, retail casts are secret).
-- The capture spell isn't documented for every client: start from likely
-- names and learn the exact spell from YOUR cast that ends as "You/Name has
-- assaulted / claims the Y!" names you. Only your own clicks teach it:
-- someone else's spell ending by chance near their announcement (Evocation,
-- Scorch) is not a capture. Learned spells live in HighgroundDB.capSpells;
-- entries without `own` came from older versions and are ignored.
---------------------------------------------------------------------------
Core.CAP_NAMES = { opening = true, capturing = true, assaulting = true, claiming = true }
Core.CAP_LEARN_WINDOW = 1.5 -- seconds between a cast ending and its announcement
Core.recentCasts = {} -- [character key] most recent observed cast for diagnosis
Core.ownCast = {} -- the only cast used for learning
Core.allyCaps = {} -- [character key] directly observed group captures
Core.logCaps = {} -- [character key] teammate estimates from combat log or Highground

function Core.IsCaptureCast(spell, name)
  if Core.CaptureSeconds(spell) then return true end
  return type(name) == "string" and Core.plain(name) and Core.CAP_NAMES[name:lower()] or false
end

-- Keep qualified names intact. An announcement with only a short name
-- cannot resolve two teammates, or a teammate and an opponent.
function Core.CaptureKey(name)
  if not (Core.plain(name) and type(name) == "string" and name:match("^[^%- ]") and not name:find("[%c|]")) then return end
  if name:find("-", 1, true) then return Core.Canon(name) end
  local unit, key, ambiguous = ns.UnitTokens.Participant(name)
  if ambiguous then return end
  return key or unit and ns.UnitTokens.UnitKey(unit) or Core.Canon(name)
end

-- Unit scans, nameplate bars and /hg cap why use the same reading. The
-- diagnostic may show a readable spell without exposing restricted times.
function Core.ReadUnitCast(unit)
  local ok, name, _, icon, start, finish, _, _, locked, spell = pcall(UnitCastingInfo, unit)
  local channel = false
  if not (ok and Core.plain(name)) then
    ok, name, _, icon, start, finish, _, locked, spell = pcall(UnitChannelInfo, unit)
    channel = true
  end
  if not (ok and Core.plain(name) and type(name) == "string" and name ~= "") then return end
  if not Core.CaptureSpellID(spell) then spell = nil end
  if not (Core.plain(start) and Core.plain(finish) and type(start) == "number" and type(finish) == "number"
      and start > -math.huge and finish < math.huge and finish > start) then
    return name, nil, nil, spell
  end
  return name, start / 1000, finish / 1000, spell, ns.Util.value(icon), channel, Core.plain(locked) and not locked or false
end

function Core.ActiveCapture(name, start, finish, spell)
  if not finish or Core.context == "world" then return false end
  local now = GetTime()
  return start <= now and now < finish and finish - start <= Core.CAP_SHARE_MAX and Core.IsCaptureCast(spell, name)
end

-- Optional scratch storage is valid only until the caller uses it again.
function Core.CaptureCastOf(unit, out)
  local name, start, finish, spell = Core.ReadUnitCast(unit)
  if Core.ActiveCapture(name, start, finish, spell) then
    local c = out or {}
    c.start, c.finish = start, finish
    return c
  end
end

local function Note(c, spell, name, start, finish)
  c.spell, c.name, c.start, c.finish = spell, name, start, finish
end

local function NoteCast(key, spell, name, start, finish)
  local c = Core.recentCasts[key] or {}
  Core.recentCasts[key] = c
  Note(c, spell, name, start, finish)
end

local function Remember(unit, me)
  local name, start, finish, spell = Core.ReadUnitCast(unit)
  if not finish then return end
  local key = Core.CanonUnit(unit)
  if not key then return end
  NoteCast(key, spell, name, start, finish)
  if me then Note(Core.ownCast, spell, name, start, finish) end
  if Core.ActiveCapture(name, start, finish, spell) then
    local c = Core.allyCaps[key] or { name = key:match("^[^-]+") }
    c.start, c.finish, c.me, c.seen = start, finish, me or (c.seen and c.me), true
    c.unit = unit
    Core.allyCaps[key] = c
  end
end

-- Teammates' captures in progress, soonest first. Keep both names when
-- two people with the same short name are capping. Direct readings win.
local captures, entries, names = {}, {}, {}
local function Capture(key, c)
  local e = entries[#captures + 1] or {}
  entries[#captures + 1] = e
  local name = c.name or key:match("^[^-]+")
  e.name, e.key, e.start, e.finish, e.me, e.node = name, key, c.start, c.finish, c.me, c.node
  e.unit, e.est = c.unit, c.est
  local first = names[name]
  if first then first.name, e.name = first.key, key else names[name] = e end
  captures[#captures + 1] = e
end
local function ByFinish(a, b)
  if a.finish == b.finish then return a.key < b.key end
  return a.finish < b.finish
end
function Core.AllyCaptures()
  local now = GetTime()
  wipe(captures); wipe(names)
  for key, c in pairs(Core.allyCaps) do
    if now < c.finish then Capture(key, c) end
  end
  for key, c in pairs(Core.logCaps) do
    local direct = Core.allyCaps[key]
    if not (direct and now < direct.finish) and now < c.finish then Capture(key, c) end
  end
  table.sort(captures, ByFinish)
  return captures
end
ns.AllyCaptures = Core.AllyCaptures

function Core.ScanGroupCasts()
  Remember("player", true)
  local units, n = ns.UnitTokens.Group()
  for i = 1, n do
    if ns.Util.read(UnitIsUnit, units[i], "player") ~= true then Remember(units[i], false) end
  end
  for key, c in pairs(Core.allyCaps) do
    if c.seen then c.seen = nil else Core.allyCaps[key] = nil end
  end
end

-- "X has assaulted the Y!": X's cast that just ended was the capture.
-- Diagnosis (HighgroundDB.capDiag, newest first): for each assault
-- announcement, the cast last seen from the assaulter and whether a
-- nameplate bar was showing for them.
local function RecordAssault(who, key, c)
  local e = Core.enemies[key]
  local now = GetTime()
  local list = Core.db.capDiag or {}
  Core.db.capDiag = list
  table.insert(list, 1, {
    t = date("%H:%M:%S"), who = who, enemy = e ~= nil,
    cast = c and c.name or ns.Locale:Get("battlegrounds.capping.none_seen.668bd8"), spell = c and c.spell,
    endedAgo = c and math.floor((now - c.finish) * 10 + 0.5) / 10,
    counted = c and Core.IsCaptureCast(c.spell, c.name) or false,
    nameplate = e and e.plateUnit or nil,
    barAgo = e and e.capBarAt and math.floor((now - e.capBarAt) * 10 + 0.5) / 10 or nil,
  })
  while #list > Core.CAP_LOG_LIMIT do table.remove(list) end
end

function Core.LearnCapture(who)
  local key = Core.CaptureKey(who)
  if not (key and Core.db) then return end
  RecordAssault(who, key, Core.recentCasts[key])
  if Core.CapProbeAssault then Core.CapProbeAssault(who) end
  if not Core.IsMe(who) then return end
  -- Your own cast only: an enemy or teammate with your short name casts too.
  local c = Core.ownCast
  if not (c.spell and math.abs(GetTime() - c.finish) <= Core.CAP_LEARN_WINDOW) then return end
  Core.db.capSpells = Core.db.capSpells or {}
  local secs = c.finish - c.start
  if secs >= Core.CAP_MIN_SECS and secs <= Core.CAP_SHARE_MAX then
    Core.db.capSpells[c.spell] = { name = c.name, secs = math.floor(secs * 10 + 0.5) / 10, own = true }
  end
end
ns.LearnCapture = Core.LearnCapture

-- Units that are near you: a capture they cast is at the base you're in.
local NEAR = { target = true, mouseover = true, softenemy = true }

-- Called by the unit scan for each visible enemy, after e.cast is read.
function Core.UpdateCapture(e, unit)
  if Core.context == "world" then e.capCast = nil; return end
  local c = e.cast
  if c and Core.ActiveCapture(c.name, c.start, c.finish, c.spell) then
    c.capture = true
    local prev = e.capCast
    if prev and not prev.est and prev.start == c.start then
      prev.finish = c.finish -- cast pushback on the same banner
    else
      local near = NEAR[unit] or unit:find("^nameplate")
      e.capCast = { start = c.start, finish = c.finish, est = false,
        node = near and ns.NodeForArea and ns.NodeForArea(ns.MyArea and ns.MyArea()) or nil }
    end
  elseif e.capCast and (c or not e.capCast.est) then
    e.capCast = nil -- visible and no longer capping: finished or interrupted
  end
  if c and c.spell and e.key then NoteCast(e.key, c.spell, c.name, c.start, c.finish) end
end

-- The combat log reports capture casts the unit API may not: some servers
-- never send other players' banner casts to UnitCastingInfo. Enemies and
-- teammates alike get an estimate from the learned cast length; a cast the
-- unit API does show (exact, est = false) is left alone. Each capture event
-- is kept in HighgroundDB.capLog (newest first) for diagnosis.
local function LogDiag(sub, who, spell, name)
  local list = Core.db.capLog or {}
  Core.db.capLog = list
  table.insert(list, 1, { t = date("%H:%M:%S"), sub = sub, who = who, spell = spell, name = name })
  while #list > Core.CAP_LOG_LIMIT do table.remove(list) end
end

local function Ended(key)
  local e = Core.enemies[key]
  if e and e.capCast and e.capCast.est then e.capCast = nil end
  Core.logCaps[key], Core.allyCaps[key] = nil, nil
end

function Core.CaptureFromLog(sub, srcName, spellId, spellName)
  -- Outside a battleground "Opening" can be a chest or a mailbox.
  if Core.context == "world" or not Core.IsCaptureCast(spellId, spellName) then return end
  local key = Core.CaptureKey(srcName)
  if not key then return end
  LogDiag(sub, srcName, spellId, spellName)
  local e, now = Core.enemies[key], GetTime()
  if sub == "SPELL_CAST_START" then
    local secs = Core.CaptureSeconds(spellId)
    if secs then
      NoteCast(key, spellId, spellName, now, now + secs)
      if e and not (e.capCast and not e.capCast.est and e.capCast.finish > now) then
        e.capCast = { start = now, finish = now + secs, est = true }
      elseif not e and not Core.IsMe(key) then
        local c = Core.logCaps[key]
        if not (c and c.shared and c.finish > now) then
          Core.logCaps[key] = { start = now, finish = now + secs, est = true }
        end
      end
    end
    return
  end
  local recent = Core.recentCasts[key]
  if recent and recent.spell == spellId and sub == "SPELL_CAST_SUCCESS" then recent.finish = now end
  Ended(key)
end

function Core.CaptureEnded(name)
  local key = Core.CaptureKey(name)
  if key then Ended(key) end
end

-- Casts and capture estimates by player otherwise stay until a loading
-- screen, and a long world fight sees many players: a cast a minute old or
-- an estimate past its end goes, checked every ten seconds.
Core.CAST_KEEP = 60
local prunedAt = -math.huge
function Core.PruneCasts()
  local now = GetTime()
  if now >= prunedAt and now - prunedAt < 10 then return end
  prunedAt = now
  for key, c in pairs(Core.recentCasts) do
    if not (type(c.finish) == "number" and now - c.finish < Core.CAST_KEEP) then Core.recentCasts[key] = nil end
  end
  for key, c in pairs(Core.logCaps) do
    if not (type(c.finish) == "number" and now - c.finish < 10) then Core.logCaps[key] = nil end
  end
end

function Core.ExpireCaptures()
  local now = GetTime()
  for _, e in pairs(Core.enemies) do
    if e.capCast and (e.dead or now >= e.capCast.finish) then
      e.capCast = nil
    end
    if e.capCast and not e.capCast.alerted then
      e.capCast.alerted = true
      -- An alert under Battleground timers: off with it, like its other parts.
      if not e.capCast.est and Core.On("timers") and Core.On("capAlert") then
        if ns.Util.Notify then
          ns.Util.Notify("capture", e.key, ns.Locale:Format("battlegrounds.capping.value1_is_capturing_value3.17c2b6", { value1 = (e.display or e.key), value3 = (e.capCast.node and (" " .. e.capCast.node) or "") }), ns.Alerts.cues.capture)
        else PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959, "Master") end
      end
    end
  end
end

-- Active capture for the panels: { start, finish, est, node } or nil.
function Core.Capping(e)
  local c = e.capCast
  return c and not e.dead and GetTime() < c.finish and c or nil
end
ns.Capping = Core.Capping
