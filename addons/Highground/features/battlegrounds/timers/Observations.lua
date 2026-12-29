local _, ns = ...
local Timers = ns.Timers

---------------------------------------------------------------------------
-- Resurrections
---------------------------------------------------------------------------
-- A teammate's revival can reach this client seconds after the wave (far
-- from you, say), or come at any time at their corpse or by a player's
-- spell. Against a timed wave, one more than 1.5 s off is set aside unless
-- another, one to three cycles earlier, was off by as much: then the clock
-- moved.
function Timers.LateReport(g, t)
  local cycle = Timers.WaveCycle()
  if not cycle then return false end
  local wave, est = Timers.NextWave(g, t - cycle / 2)
  if not wave or est then return false end
  local off = t - wave
  if math.abs(off) <= Timers.CLOCK_TOLERANCE then return false end
  local prev = g.lateReport
  g.lateReport = { at = t, off = off }
  return not (prev and t - prev.at >= cycle / 2 and t - prev.at <= 3 * cycle
    and math.abs(off - prev.off) <= Timers.CLOCK_TOLERANCE)
end

-- Wait one tick after the revival for the graveyard's position.
local function Revived(unit, name, t, own)
  local x, y, area, how = Timers.Loc(unit, name)
  if Timers.ConfiguredGYs() and how == "area" then x, y = nil, nil end
  -- Your own unplaced resurrection is at your start: base graveyards
  -- report a release position, start graveyards do not.
  local start = own and Timers.StartGY(Timers.MyTeam())
  local g = own and Timers.releaseGY
    or (x or area) and Timers.GetGY(Timers.MyTeam(), x, y, true, area) or start or Timers.TeamGY(Timers.MyTeam())
  -- Back off the countdown's waves: at your corpse or by a player's
  -- spell, not a wave. Waves follow the last countdown read every
  -- cycle; a countdown that just restarted had its wave.
  local cycle = Timers.WaveCycle()
  local off = own and Timers.healerLeft and cycle and t - (Timers.healerAt + Timers.healerLeft)
  local offWave = off and (off + Timers.CLOCK_TOLERANCE) % cycle > Timers.CLOCK_TOLERANCE + Timers.MAX_REVIVE_LAG
  if own then
    Timers.releaseGY = nil
    -- How long after the countdown's end you came back.
    if Timers.healerEnd and t - Timers.healerAt < 5 and not offWave then Timers.NoteReviveLag(t - Timers.healerEnd) end
    Timers.healerEnd, Timers.healerAt, Timers.healerG, Timers.healerLeft = nil, nil, nil, nil
  end
  if offWave then return end
  if Timers.SetWave(g, t, "exact", not own) then
    if g.x then Timers.Learn(g) end
    -- Your own revival is the most precise wave: share it at once.
    if own then ns.ShareWave(g, true) end
  end
end

-- Track a player once, even if they also appear in the raid, have two
-- names in Forever chat or switch slots. Read names only while observing
-- a death or a recent revival. The group is usually alive.
local U = ns.Util
local function Observe(unit, now, own, changed)
  local ghost = U.read(UnitIsGhost, unit)
  if ghost == nil then return end
  -- The slot is only a hint to skip healthy units. Verify its identity on
  -- every real transition, including a same-tick roster change and revival.
  if not ghost and not (changed or Timers.watching[unit]) then return false end
  if not own and U.read(UnitIsUnit, unit, "player") then
    Timers.watching[unit] = nil
    return
  end
  local key = own and "player" or (ns.Core.CanonUnit or ns.Core.UnitShort)(unit)
  if not key then
    Timers.watching[unit] = ghost or nil
    return
  end
  if ghost then
    Timers.ghost[key], Timers.pendingRez[key] = now, nil
  elseif Timers.ghost[key] or Timers.pendingRez[key] then
    local dead = U.read(UnitIsDeadOrGhost, unit)
    if dead then
      Timers.pendingRez[key] = nil
    elseif dead == false then
      if Timers.ghost[key] then
        Timers.ghost[key], Timers.pendingRez[key] = nil, now
      else
        local t = Timers.pendingRez[key]
        if now - t >= 0.2 then
          Timers.pendingRez[key] = nil
          Revived(unit, ns.Core.UnitShort(unit), t, own)
        end
      end
    end
  end
  Timers.watching[unit] = (Timers.ghost[key] or Timers.pendingRez[key]) and true or nil
  return ghost
end

function Timers.ScanTeam()
  -- The final score brings everyone back at once: no wave.
  if Timers.MatchOver() then
    wipe(Timers.ghost); wipe(Timers.pendingRez); wipe(Timers.watching); wipe(Timers.outbox)
    return
  end
  local now = GetTime()
  -- A departed teammate or a stale slot can never revive in a later group.
  for _, observations in ipairs(Timers.revivalReads) do
    for key, at in pairs(observations) do
      if now - at > 2 then observations[key] = nil end
    end
  end
  local ghost = Observe("player", now, true)
  local units, count = ns.UnitTokens.Group()
  local changed = Timers.groupChanged and (next(Timers.ghost) or next(Timers.pendingRez))
  Timers.groupChanged = nil
  for i = 1, count do Observe(units[i], now, false, changed) end
  -- You, dead at a spirit healer: the game says when the next wave is,
  -- and (if the client tells) exactly where that spirit healer is.
  if ghost == false then Timers.waveNoted = nil end
  if ghost then
    local left = U.read(GetAreaSpiritHealerTime)
    if type(left) == "number" and left > 0 and left <= 120 then
      -- The countdown can't exceed the period: a longer one is a rated 45 s.
      local period = Timers.WavePeriod()
      if period and left > period + 1 then
        local fit
        for _, p in ipairs(Timers.PERIODS) do
          if not fit and p >= left - 0.5 then fit = p end
        end
        Timers.SetPeriod(fit or math.ceil(left))
      end
      local x, y, area, how = Timers.Loc("player", ns.Core.UnitShort("player"))
      if Timers.ConfiguredGYs() and how == "area" then x, y = nil, nil end
      local rx, ry
      if ns.ReleaseXY then
        rx, ry = ns.ReleaseXY(Timers.MapID())
      end
      if rx then
        x, y = rx, ry
      end
      -- Base graveyards give a release position, start graveyards don't:
      -- without one, on a map with starts, you are at yours.
      -- A release position read earlier this death keeps its graveyard.
      local start = Timers.StartGY(Timers.MyTeam())
      local g = not rx and (Timers.healerG or start) or (x or area) and Timers.GetGY(Timers.MyTeam(), x, y, true, area) or start
        or Timers.TeamGY(Timers.MyTeam())
      Timers.releaseGY = g -- where your resurrection will be
      if g and rx and not g.exact and not g.configured then
        g.x, g.y, g.exact, g.saved = rx, ry, true, nil
        Timers.Learn(g)
      end
      -- Once per death, into the match history: with the gate-opening and
      -- capture announcements it shows how each graveyard's waves line up.
      if not Timers.waveNoted and ns.MatchHistory then
        Timers.waveNoted = true
        ns.MatchHistory.Note(ns.Locale:Format("battlegrounds.observations.resurrection_wave_in_left_s_at_place.628b9e", {
          left = string.format("%d", math.floor(left + 0.5)),
          place = g and Timers.GYName(g) or area or ns.Locale:Get("battlegrounds.rows.spot_unknown.a1b11c") }))
      end
      -- A whole-second countdown reads up to a second short: the latest end
      -- seen this death is the closest. The wave is when ghosts come back.
      local reading = now + left
      local moved = not Timers.healerEnd or reading > Timers.healerEnd + 0.05 or g ~= Timers.healerG
      if not Timers.healerEnd or g ~= Timers.healerG or reading > Timers.healerEnd then Timers.healerEnd = reading end
      Timers.healerAt, Timers.healerG, Timers.healerLeft = now, g, left
      if moved then Timers.SetWave(g, Timers.healerEnd + Timers.ReviveLag(), "exact", false, "countdown") end
      ns.ShareWave(g)
    end
  end
end

-- Enemy seen again after dying: the wave was between death and sighting.
function Timers.EnemyBack(key, x, y, t, area)
  local e = ns.enemies and ns.enemies[key]
  local died = e and (e.lastDeath or e.diedAt)
  if not died or t <= died or e.voted == died then
    return
  end
  -- Up again without a spirit guide since (or just before) this death.
  if e.revivedAt and e.revivedAt >= died - 2 then
    e.voted = died
    return
  end
  local g = Timers.VoteGY(Timers.Other(Timers.MyTeam()), x, y, area)
  if g and Timers.Vote(g, died, t) then
    e.voted = died
    ns.ShareVote(x, y, died, t, area, g)
  end
end

-- Called for every map sighting: guarded without per-call tables.
ns.OnEnemySighted = function(key, x, y, t, wasDead, area)
  if Timers.Enabled() then
    ns.PvPEvents.Call("timers sighted", Timers.EnemyBack, key, x, y, t, area)
  end
end

-- Combat log: enemy deaths (vote start) and Spirit Guide spells.
local GUIDE_TEAM = { ["13116"] = "A", ["13117"] = "H" }
-- Feign Death fakes a death; Reincarnation revives in place.
local NO_GUIDE = { [5384] = true, [20608] = true, [21169] = true }
-- The subevents read below; others skip the guarded call (timers/Driver.lua).
Timers.LOG_SUBEVENTS = { SPELL_RESURRECT = true, SPELL_CAST_SUCCESS = true, SPELL_CAST_START = true,
  SPELL_AURA_APPLIED = true, UNIT_DIED = true }
function Timers.OnCombatLog()
  local _, sub, _, srcGUID, srcName, _, _, _, dstName, _, _, spellID = ns.PvPEvents.Log()
  -- Up without a spirit guide: that death is not a wave (EnemyBack).
  local revived = sub == "SPELL_RESURRECT" and dstName
    or (sub == "SPELL_CAST_SUCCESS" or sub == "SPELL_AURA_APPLIED") and Timers.plain(spellID)
      and NO_GUIDE[spellID] and srcName
  if revived and ns.EnemyKeyByName then
    local key = ns.EnemyKeyByName(revived)
    local e = key and ns.enemies[key]
    if e then
      e.revivedAt = GetTime()
    end
    return
  end
  if sub == "UNIT_DIED" and dstName and ns.EnemyKeyByName then
    local key = ns.EnemyKeyByName(dstName)
    local e = key and ns.enemies[key]
    if e then
      e.lastDeath = GetTime()
    end
    return
  end
  -- Casts first: splitting every creature's GUID made a string per event.
  if not (sub == "SPELL_CAST_SUCCESS" or sub == "SPELL_CAST_START") then
    return
  end
  if type(srcGUID) ~= "string" or not srcGUID:find("^Creature") then
    return
  end
  local npc = select(6, strsplit("-", srcGUID))
  local team = GUIDE_TEAM[npc or ""]
  if not team then
    return
  end
  local now = GetTime()
  if Timers.lastGuide[srcGUID] and now - Timers.lastGuide[srcGUID] < 10 then
    return
  end
  Timers.lastGuide[srcGUID] = now
  Timers.stats.guide = Timers.stats.guide + 1
  local g = Timers.guideGY[srcGUID] or Timers.SingleGY(team)
  if not g and not Timers.ConfiguredGYs() then
    -- Unknown guide: the team's only graveyard, or the one whose clock fits.
    local cands = {}
    for _, gy in ipairs(Timers.gys) do
      if gy.team == team then
        cands[#cands + 1] = gy
      end
    end
    if #cands == 1 then
      g = cands[1]
    else
      for _, gy in ipairs(cands) do
        local nw = Timers.NextWave(gy, now - 2)
        if nw and math.abs(nw - now) < 2 then
          g = gy
        end
      end
      -- Else the estimated (or timer-less) one whose clock is closest.
      if not g then
        local period = Timers.WaveCycle()
        local bestD
        for _, gy in ipairs(cands) do
          if gy.conf ~= "exact" and gy.conf ~= "guide" then
            local nw = Timers.NextWave(gy, now - 15)
            local d = nw and period and math.abs(((nw - now) + period / 2) % period - period / 2) or 14
            if d < 8 and (not bestD or d < bestD) then
              g, bestD = gy, d
            end
          end
        end
      end
    end
  end
  if g then
    Timers.guideGY[srcGUID] = g
    Timers.SetWave(g, now, "guide")
  end
end

-- Spirit guide in front of you (mouseover/target): pin its GUID to the
-- graveyard you're at.
local GUIDE_UNITS = { "mouseover", "target" }
function Timers.ScanGuides()
  for _, unit in ipairs(GUIDE_UNITS) do
    local ok, guid = pcall(UnitGUID, unit)
    if ok and Timers.plain(guid) and type(guid) == "string" and guid:find("^Creature") then
      local team = GUIDE_TEAM[select(6, strsplit("-", guid)) or ""]
      local x, y, area
      if Timers.ConfiguredGYs() then
        x, y = Timers.XY(unit) -- the guide's position, never the observer's landmark
      else
        x, y, area = Timers.Loc("player", UnitName("player"))
      end
      if team and (x or area) and not Timers.guideGY[guid] then
        Timers.guideGY[guid] = Timers.GetGY(team, x, y, true, area)
      end
    end
  end
end
