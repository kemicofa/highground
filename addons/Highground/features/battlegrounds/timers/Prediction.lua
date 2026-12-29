local _, ns = ...
local Timers = ns.Timers

-- Use the map's scoring bases when available. Contested bases contribute
-- nothing until capture. Never add a scheduled capture to counts that
-- already include that base on a scoreboard still catching up.
local counts = {}
local function Bases(sc, total)
  local a, h, contested = 0, 0, 0
  for _, nd in pairs(Timers.nodes) do
    if nd.hasGraveyard then
      if nd.assault then contested = contested + 1
      elseif nd.owner == "A" then a = a + 1
      elseif nd.owner == "H" then h = h + 1 end
    end
  end
  local wa, wh = sc.A.b, sc.H.b
  if wa and wh and wa + wh > total then return end
  if a + h + contested > total then return end
  if wa and wh and (a + h + contested == 0 or a + h < wa + wh and a + h + contested < total) then
    if wa + wh + contested > total then return end
    a, h = wa, wh
  elseif a + h + contested == 0 then return end
  counts.A, counts.H = a, h
  return counts
end

-- A change of more than 60 points is a bonus or a gap, not a regular
-- score tick. Learn only from intervals of at most a minute. Apply the
-- same bounds when an old profile supplies rates for this map and mode.
local MAX_STEP, MAX_GAP = 60, 60
local function ValidRate(v)
  return type(v) == "number" and v >= 1 / MAX_GAP and v <= MAX_STEP
end

local function Learned(key, total)
  local db = Timers.LearnedDB()
  if not (db and key) then return end
  if type(db.rates) ~= "table" then db.rates = {} end
  local t = db.rates[key]
  if type(t) ~= "table" then
    t = {}
    db.rates[key] = t
  else
    for i = 1, total do
      if t[i] ~= nil and not ValidRate(t[i]) then t[i] = nil end
    end
  end
  return t
end

-- Prefer an exact measured rate, then the map seed. For an unseen base
-- count, scale the closest known one. Break ties deterministically, using
-- measurements before seeds and the lower count before the higher one.
local function Rate(sc, n)
  if n == 0 then return 0 end
  local learned, seed = sc.learned, sc.seed
  local r = learned and learned[n] or seed and seed[n]
  if r then return r end
  for distance = 1, sc.total - 1 do
    local low, high = n - distance, n + distance
    local l = low > 0 and learned and learned[low]
    local h = high <= sc.total and learned and learned[high]
    if not (l or h) and seed then
      l, h = low > 0 and seed[low], high <= sc.total and seed[high]
    end
    if l then return l * n / low end
    if h then return h * n / high end
  end
end

-- At least three successive score ticks at an unchanged base count.
-- Ignore the partial interval from the first observation to the first tick.
local function Track(team, sc, now)
  local s, n = sc[team].s, sc.n[team]
  local tr = Timers.track[team]
  if not tr then tr = {}; Timers.track[team] = tr end
  if tr.n ~= n or tr.limit ~= sc.max or s < tr.s or s - tr.s > MAX_STEP
    or now < tr.last or now - tr.last > MAX_GAP or s ~= tr.s and now == tr.last then
    tr.n, tr.limit, tr.s, tr.last, tr.ticks = n, sc.max, s, now, 0
    return
  end
  if s == tr.s or n == 0 then return end
  tr.ticks, tr.last, tr.s = tr.ticks + 1, now, s
  if tr.ticks == 1 then
    tr.t0, tr.s0 = now, s
  elseif tr.ticks >= 3 and sc.learned then
    local r = (s - tr.s0) / (now - tr.t0)
    if ValidRate(r) then
      local old = sc.learned[n]
      sc.learned[n] = old and (old * 0.7 + r * 0.3) or r
    end
  end
end

function Timers.Scores(now)
  Timers.UpdateNodePhases(now)
  local scoring, key = Timers.Rules().scoring, Timers.RulesKey()
  if not (scoring and scoring.predict) then return end
  local sc = Timers.ReadScores(now, key)
  if not sc or sc.A.s >= sc.max or sc.H.s >= sc.max then
    wipe(Timers.track)
    return
  end
  sc.total, sc.seed = scoring.bases, scoring.seedRates
  sc.n = Bases(sc, sc.total)
  if sc.n then
    sc.learned = Learned(key, sc.total)
    Track("A", sc, now)
    Track("H", sc, now)
  else
    sc.learned = nil
    wipe(Timers.track)
  end
  return sc
end

-- Who reaches max first. withCaps: captures in progress land at their
-- timers. Defending returns previously owned bases, leaving neutral captures
-- running. nOverride: what-if base counts. out: a table to fill (else a new
-- one). -> { winner, at, A, H } or nil. The scratch below is reused.
local s, n, events, stored = {}, {}, {}, {}
local function ByTime(a, b) return a.t < b.t end
function Timers.Predict(sc, now, withCaps, nOverride, out, defended)
  if not (sc and sc.max and (sc.n or nOverride)) or sc.A.s >= sc.max or sc.H.s >= sc.max then
    return nil
  end
  s.A, s.H = sc.A.s, sc.H.s
  local base = nOverride or sc.n
  n.A, n.H = base.A, base.H
  if n.A + n.H > sc.total then return end
  wipe(events)
  if withCaps then
    for _, nd in pairs(Timers.nodes) do
      if nd.hasGraveyard and nd.assault and nd.capEnd and nd.capEnd > now and not (defended and nd.owner) then
        local e = stored[#events + 1] or {}
        stored[#events + 1] = e
        e.t, e.to = nd.capEnd, nd.assault
        events[#events + 1] = e
      end
    end
    if n.A + n.H + #events > sc.total then return end
    table.sort(events, ByTime)
  end
  local t = now
  for i = 1, #events + 1 do
    local e = events[i]
    local te = e and e.t or math.huge
    local ra, rh = Rate(sc, n.A), Rate(sc, n.H)
    if not (ra and rh) then
      return nil
    end
    local ta = ra > 0 and (sc.max - s.A) / ra or math.huge
    local th = rh > 0 and (sc.max - s.H) / rh or math.huge
    local tw = math.min(ta, th)
    if t + tw <= te then
      -- Nobody scores, or both reach the limit together: no winner to name.
      if tw == math.huge or math.abs(ta - th) < 0.000001 then
        return nil
      end
      out = out or {}
      out.winner, out.at = ta <= th and "A" or "H", t + tw
      out.A = math.min(sc.max, s.A + ra * tw)
      out.H = math.min(sc.max, s.H + rh * tw)
      return out
    end
    local dt = te - t
    s.A, s.H, t = s.A + ra * dt, s.H + rh * dt, te
    n[e.to] = n[e.to] + 1
  end
end
