local _, ns = ...
local Timers, Saved = ns.Timers, ns.Saved

-- Validate only the active game, map and rules. Dense sample histories
-- require no scratch storage. Sparse keys keep their chronological order
-- without traversing every index between observations.
local function InRange(n, low, high)
  return type(n) == "number" and n >= low and n <= high
end

local function Spot(g)
  if type(g) ~= "table" or (g.team ~= "A" and g.team ~= "H")
    or not InRange(g.x, 0, 1) or not InRange(g.y, 0, 1) or g.x == 0 and g.y == 0 then return false end
  if type(g.label) ~= "string" or g.label == "" or g.label:find("[%c|]") then
    g.label, g.fromPlace = nil, true
  end
  if g.exact ~= true then g.exact = nil end
  if g.fromPlace ~= true then g.fromPlace = nil end
  return true
end

local function History(owner, key, limit, low, high, add)
  local list = owner[key]
  if type(list) ~= "table" or list == owner then
    if list == nil and not add then return end
    list = {}
    owner[key] = list
  end
  local count, last, dirty = 0, 0, false
  for i, v in pairs(list) do
    if not Saved.Version(i) or not (low and InRange(v, low, high) or not low and Spot(v)) then
      list[i], dirty = nil, true
    else
      count = count + 1
      if i > last then last = i end
    end
  end
  if dirty or count ~= last or count > limit then
    local indices, clean = {}, {}
    for i in pairs(list) do indices[#indices + 1] = i end
    table.sort(indices)
    for i = math.max(1, count - limit + 1), count do clean[#clean + 1] = list[indices[i]] end
    owner[key], list = clean, clean
  end
  if add then
    if #list == limit then table.remove(list, 1) end
    list[#list + 1] = math.floor(add * 10 + 0.5) / 10
  end
  return list
end

function Timers.LearnedSpots(db, mapID)
  if not (db and mapID and db.gyLearned) then return end
  local byMap = Saved.Table(db, "gyLearned")
  if Timers.ConfiguredGYs() then
    -- Authoritative IDs replace earlier guesses at flag rooms or nodes.
    byMap[mapID] = nil
    return
  end
  local learned = History(byMap, mapID, 16)
  if learned then Timers.DropPlaceholders(learned) end
  return learned
end

function Timers.Verdicts()
  local db = Timers.LearnedDB()
  if not db then return nil end
  local v = Saved.Table(Saved.Table(db, "sharedClock"), ns.CLIENT or "client")
  if v.yes ~= 0 and not Saved.Version(v.yes) then v.yes = 0 end
  if v.no ~= 0 and not Saved.Version(v.no) then v.no = 0 end
  return v
end

-- Seconds from the spirit healer's countdown reaching zero until a
-- ghost is alive. Keep the last nine valid observations per game.
Timers.REVIVE_SAMPLES, Timers.MAX_REVIVE_LAG = 9, 3

local function ReviveSamples(add)
  local db = Timers.LearnedDB()
  if db then return History(db, "reviveLag", Timers.REVIVE_SAMPLES, 0, Timers.MAX_REVIVE_LAG, add) end
end

function Timers.ReviveLag()
  local list = ReviveSamples()
  if list and #list >= 3 then return Timers.Median(list) end
  local res = Timers.Rules().resurrection
  return res and res.reviveLag or 0
end

function Timers.NoteReviveLag(sample)
  if InRange(sample, 0, Timers.MAX_REVIVE_LAG) then ReviveSamples(sample) end
end

local function Samples(field, limit, low, high, add)
  local db, key = Timers.LearnedDB(), Timers.RulesKey()
  if not (db and key) or (add == nil and db[field] == nil) then return end
  if add ~= nil and not InRange(add, low, high) then return end
  return History(Saved.Table(db, field), key, limit, low, high, add)
end

local function Median(list)
  return math.floor(Timers.Median(list) * 2 + 0.5) / 2
end

-- Capture duration uses the last nine complete assaults in this mode.
Timers.CAP_SAMPLES = 9

local function Captures(configured, add)
  return Samples("capLearned", Timers.CAP_SAMPLES, configured * 0.75, configured * 1.35, add)
end

function Timers.CapTime()
  local capture = Timers.Rules().capture
  local configured = capture and capture.seconds
  local list = configured and Captures(configured)
  if list and #list >= 3 then return Median(list) end
  return configured
end

function Timers.LearnCapDuration(secs)
  local capture = Timers.Rules().capture
  if capture and capture.seconds then Captures(capture.seconds, secs) end
end

-- The last five capture-to-reset gaps. Use the configured time until
-- three have been seen, or any observed gap when no time is configured.
Timers.FLAG_SAMPLES = 5

function Timers.FlagRespawnTime()
  local flags = Timers.Rules().flags
  local configured = flags and flags.respawnSeconds
  local list = Samples("flagLearned", Timers.FLAG_SAMPLES, 5, 120)
  if list and (#list >= 3 or not configured and #list > 0) then return Median(list) end
  return configured
end

function Timers.LearnFlagRespawn(secs)
  Samples("flagLearned", Timers.FLAG_SAMPLES, 5, 120, secs)
end
