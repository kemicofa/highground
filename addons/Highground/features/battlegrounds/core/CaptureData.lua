local _, ns = ...
local Core = ns.Core

-- Learned durations are seconds. Older guesses had no own flag. Do not
-- let a guessed spell, a broken duration or a diagnostic row teach casts.
Core.CAP_MIN_SECS, Core.CAP_SHARE_MAX = 3, 30
Core.CAP_LOG_LIMIT = 15

function Core.CaptureSpellID(id)
  return Core.plain(id) and type(id) == "number" and id > 0 and id <= 2147483647 and id % 1 == 0
end

local function Learned(entry)
  return type(entry) == "table" and entry.own == true and type(entry.secs) == "number"
    and entry.secs >= Core.CAP_MIN_SECS and entry.secs <= Core.CAP_SHARE_MAX
    and (entry.name == nil or type(entry.name) == "string")
end

function Core.CaptureSeconds(id)
  local spells = Core.db and Core.db.capSpells
  if type(spells) == "table" and Core.CaptureSpellID(id) then
    local entry = spells[id]
    if Learned(entry) then return entry.secs end
  end
end

-- Keep the newest valid entries in display order. A hole must not lose
-- the older entries or make the next insert grow an unbounded array.
local function Compact(list, limit, accepts)
  if type(list) ~= "table" then return nil end
  local keys, kept = {}, {}
  for i in pairs(list) do
    if type(i) == "number" and i > 0 and i % 1 == 0 then keys[#keys + 1] = i end
  end
  table.sort(keys)
  for _, i in ipairs(keys) do
    local entry = list[i]
    if accepts(entry) then
      kept[#kept + 1] = entry
      if #kept == limit then break end
    end
  end
  return kept
end

local function Line(s) return type(s) == "string" and s ~= "" end
local function Record(row)
  return type(row) == "table" and Line(row.t) and Line(row.who)
end
local function Logged(row)
  return Record(row) and (row.sub == "SPELL_CAST_START" or row.sub == "SPELL_CAST_SUCCESS" or row.sub == "SPELL_CAST_FAILED")
    and Core.IsCaptureCast(row.spell, row.name)
end
local function Probe(row)
  if not Record(row) then return false end
  row.rows = Compact(row.rows, Core.PROBE_MAX_ROWS, Line) or {}
  row.path = Compact(row.path, Core.PROBE_WINDOW * 2 + 1, Line) or {}
  return true
end

function Core.PruneCaptureLogs()
  local db = Core.db
  if type(db.capSpells) == "table" then
    for id, entry in pairs(db.capSpells) do
      if not Core.CaptureSpellID(id) or not Learned(entry) then db.capSpells[id] = nil end
    end
  else
    db.capSpells = nil
  end
  db.capLog = Compact(db.capLog, Core.CAP_LOG_LIMIT, Logged)
  db.capDiag = Compact(db.capDiag, Core.CAP_LOG_LIMIT, Record)
  db.capProbe = Compact(db.capProbe, Core.PROBE_KEEP, Probe)
  if db.capProbeOn ~= true then db.capProbeOn = nil end
end
