local _, ns = ...
local P, Saved = ns.Profiler, ns.Saved

local function Finite(value)
  return type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function Count(value)
  return Finite(value) and value >= 0 and value % 1 == 0
end

-- Keep the original buffers, including valid rows after holes. The recorder
-- reserves one extra end row when the normal event budget is exhausted.
local function Lines(list, limit, allowEnd)
  local length, kept = Saved.CompactArray(list), 0
  for i = 1, length do
    local text = list[i]
    if type(text) == "string" and text ~= "" and
      (kept < limit or allowEnd and kept == limit and text:match("^%-?%d+%.?%d* end ")) then
      kept = kept + 1
      if kept ~= i then list[kept] = text end
    end
  end
  for i = kept + 1, length do list[i] = nil end
end

-- Callbacks increment these counters immediately after a reload. Validate
-- individual entries too, so one bad timing cannot break the next callback.
local function Counters(session)
  local counts = type(session.counts) == "table" and session.counts or {}
  local clean = {}
  for key, n in pairs(counts) do
    if type(key) == "string" and Count(n) then clean[key] = n end
  end
  session.counts = clean
  if not Count(session.dropped) then session.dropped = 0 end
  local stages = type(session.stages) == "table" and session.stages or {}
  local kept = 0
  session.stages = {}
  for key, row in pairs(stages) do
    if type(key) == "string" and #key <= 80 and (key == "other" or kept < P.MAX_STAGES)
      and type(row) == "table" and Count(row.calls) and Finite(row.ms) and row.ms >= 0
      and Finite(row.maxMS) and row.maxMS >= 0 then
      session.stages[key] = row
      if key ~= "other" then kept = kept + 1 end
    end
  end
  session.stageKeys = kept
end

local function Repair(s, db, list)
  if type(s) ~= "table" or s == db or s == list or not Finite(s.t0)
    or type(s.rows) ~= "table" or s.rows == s or s.rows == list or s.rows == db then return end
  Lines(s.rows, P.MAX_ROWS, true)
  if type(s.errors) ~= "table" or s.errors == s or s.errors == db or s.errors == list or s.errors == s.rows then
    s.errors = {}
  else Lines(s.errors, P.MAX_ERRORS) end
  if type(s.map) ~= "table" or s.map == s or s.map == db or s.map == list
    or s.map == s.rows or s.map == s.errors then s.map = {} end
  if type(s.map.name) ~= "string" then s.map.name = nil end
  if not Saved.Version(s.map.inst) then s.map.inst = nil end
  if not Count(s.started) then s.started = nil end
  if not Count(s.ended) then s.ended = nil end
  if type(s.stop) ~= "string" or s.stop == "" then
    local last = s.rows[#s.rows]
    s.stop = last and last:match("^%-?%d+%.?%d* end (%S+)")
  end
  if not Finite(s.duration) or s.duration < 0 then s.duration = nil end
  Counters(s)
  return true
end

function P.Repair(db)
  if db.bgProfilerOn ~= true then db.bgProfilerOn = nil end
  local list = db.bgProfiles
  if type(list) ~= "table" or list == db then db.bgProfiles = nil; return end
  local length, kept = Saved.CompactArray(list), 0
  for i = 1, length do
    if kept == P.KEEP then break end
    local s = list[i]
    if Repair(s, db, list) then kept = kept + 1; list[kept] = s end
  end
  for i = kept + 1, length do list[i] = nil end
  if kept == 0 then db.bgProfiles = nil end
end

-- The game clock can restart independently of the saved wall clock. Never
-- append an event before the last recorded time or resume a future session.
function P.PrepareResume(s, instance)
  if not s or s.ended or s.stop or not s.started or not instance or s.map.inst ~= instance
    or s.game and s.game ~= ns.GAME or s.v and s.v ~= P.VERSION then return false end
  local age, now = time() - s.started, GetTime()
  if age < 0 or age >= P.MAX_AGE then return false end
  local last = s.rows[#s.rows]
  local elapsed = last and tonumber(last:match("^([%d%.]+) "))
  if not elapsed or elapsed >= P.MAX_AGE then elapsed = 0 end
  if now - s.t0 < elapsed or math.abs(now - s.t0 - age) > 2 then
    s.t0 = now - math.max(age, elapsed)
  end
  return true
end
