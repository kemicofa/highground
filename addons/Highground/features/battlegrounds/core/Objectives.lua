local _, ns = ...
local Core = ns.Core

---------------------------------------------------------------------------
-- Objectives: flag / orb carriers and their stacks
--
-- Carrier stacks can't be read off enemy units in Midnight (aura data is
-- secret), so they're simulated like BattleGroundEnemiesFixed does:
--   WSG / Twin Peaks: one shared Focused Assault clock, starts when BOTH flags
--     are held, +1 stack per 30s (15s in Blitz); drops keep it running; a
--     capture, both flags home, or match end resets it.
--   Temple of Kotmogu: per-orb clock, 30% on pickup, +30% per 15s held.
--   Eye of the Storm / Deephaul Ravine: carrier only, no stacking debuff.
-- Carrier identity: localized BG system chat + arena1-4 tokens, which
-- Blizzard assigns to objective carriers in battlegrounds.
---------------------------------------------------------------------------
-- Battleground identity. UI map IDs (C_Map.GetBestMapForUnit) are the ones
-- BattleGroundEnemiesFixed verified in-game; instance IDs (8th return of
-- GetInstanceInfo) are the fallback. What the game actually reports is saved
-- to HighgroundDB.mapSeen so unknown/new maps can be added.
-- Identities and client/mode rules live in config/battlegrounds/*.lua.

-- Rated battleground (RBG): Cata's global, retail's C_PvP query.
function Core.IsRatedBG()
  local fn = ns.Api.Fn("C_PvP", "IsRatedBattleground")
  if not fn then return false end
  local ok, rated = pcall(fn)
  return ok and Core.plain(rated) and rated == true or false
end

-- Runs every tick: resolve again only when the map, instance or mode changes.
local lastUI, lastInst, lastMode
function Core.DetectMap()
  local ui = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  local name, _, _, _, _, _, _, inst = GetInstanceInfo()
  Core.isBlitz = ns.Caps.blitz and C_PvP and C_PvP.IsSoloRBG and C_PvP.IsSoloRBG() or false
  Core.isRated = not Core.isBlitz and Core.IsRatedBG() or false
  local mode = Core.isBlitz and "blitz" or Core.isRated and "rated" or "standard"
  if Core.mapKey and ui == lastUI and inst == lastInst and mode == lastMode then return false end
  lastUI, lastInst, lastMode = ui, inst, mode
  local bg = ns.ResolveBattleground(ui, inst, ns.CLIENT, mode)
  local key = bg and bg.rulesKey or (tostring(ui) .. ":" .. tostring(inst) .. ":" .. tostring(Core.isBlitz))
  if key == Core.mapKey then
    return false
  end
  Core.mapKey = key
  Core.currentBG = bg
  Core.currentProfile = Core.currentBG and Core.currentBG.rules.priority or nil
  Core.db.mapSeen = Core.db.mapSeen or {}
  Core.db.mapSeen[tostring(name)] = { ui = ui, inst = inst, matched = Core.currentBG and Core.currentBG.name or false }
  return true
end

-- A and H track the flag each team can carry. A drop is distinct from
-- a return. A late join starts with both locations unknown.
Core.obj = { trusted = false }
local score = {}

function Core.ObjectiveStart()
  Core.DetectMap()
  Core.obj.mode = Core.currentBG and Core.currentBG.rules.objective or nil
  ns.flagRespawnAt, Core.flagCapturedAt = nil, nil
  Core.playerObjective, Core.obj.flagEnemy = nil, nil
  Core.obj.assaultStart = nil
  -- Joined mid-match: an unseen assault clock may already be running, so
  -- don't trust stack counts until both flags are seen home.
  local runtime = ns.Util.read(GetBattlefieldInstanceRunTime)
  Core.obj.trusted = type(runtime) == "number" and runtime >= 0 and runtime < 90000
  Core.obj.A = Core.obj.trusted and "home" or nil
  Core.obj.H = Core.obj.A
  wipe(score)
  local flags = Core.obj.mode == "flag" and Core.currentBG.rules.flags
  score.ids = flags and flags.scoreWidgets
  if score.ids then Core.ObserveFlagScores() end
end

function Core.FlagStacks()
  if Core.obj.mode ~= "flag" or not Core.obj.assaultStart then
    return nil
  end
  return ns.AssaultStacks(time() - Core.obj.assaultStart, Core.currentBG and Core.currentBG.rules.flags)
end

-- Stack value shown/scored for a carrier: flag stack count, or orb %.
function Core.CarrierStacks(e)
  if e.testStacks then
    return e.testStacks
  end
  if not e.carrier then
    return nil
  end
  if Core.obj.mode == "flag" then
    return Core.FlagStacks()
  elseif Core.obj.mode == "orb" and e.orbSince then
    local rules = Core.currentBG and Core.currentBG.rules.orbs
    if rules then
      return rules.initialPercent + math.floor((time() - e.orbSince) / rules.interval) * rules.stepPercent
    end
  end
end

function Core.EnemyByChatName(name)
  if type(name) ~= "string" or not Core.plain(name) then return nil end
  name = name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  local _, key = ns.UnitTokens.Participant(name)
  return key and Core.enemies[key] or nil
end

function Core.ClearCarriers()
  Core.obj.flagEnemy, Core.playerObjective = nil, nil
  for _, e in pairs(Core.enemies) do
    e.carrier, e.orbSince, e.carrierSeen = false, nil, nil
  end
end

local function SetFlagEnemy(e)
  local previous = Core.obj.flagEnemy
  if e == previous then return end
  if previous then previous.carrier = false end
  if e then e.carrier = true end
  Core.obj.flagEnemy = e
end

function Core.ResetAssault()
  Core.obj.assaultStart, Core.obj.A, Core.obj.H, Core.obj.trusted = nil, "home", "home", true
end

local function FlagState(team, state)
  local obj = Core.obj
  if not team or obj.mode ~= "flag" or obj[team] == state then return end
  obj[team] = state
  if obj.A == "home" and obj.H == "home" then
    Core.ResetAssault()
  elseif obj.trusted and obj.A == "held" and obj.H == "held" and not obj.assaultStart then
    obj.assaultStart = time()
  end
end

-- Either source can arrive first. Only the first observation starts a
-- countdown and a sample for learning the next capture-to-return gap.
local function Capture(fromScore, captured)
  Core.ClearCarriers()
  Core.ResetAssault()
  if fromScore and ns.Flags then ns.Flags.BackAtBase() end
  if score.final or Core.MatchOver() then
    Core.flagCapturedAt, ns.flagRespawnAt = nil, nil
    return
  end
  local now = GetTime()
  -- Five seconds is the shortest return the learner accepts. An unknown
  -- duration still needs to absorb chat and widget events for one capture.
  if Core.flagCapturedAt and (now - Core.flagCapturedAt < 5 or ns.flagRespawnAt and now < ns.flagRespawnAt) then
    return
  end
  local seconds = ns.Timers and ns.Timers.FlagRespawnTime()
  Core.flagCapturedAt, ns.flagRespawnAt = now, seconds and (now + seconds) or nil
  if not fromScore and score.limit then
    score.awaiting = captured == "Horde" and "A" or captured == "Alliance" and "H" or nil
  end
end

-- Joining, recovering from a partial read and correcting the score are
-- baselines. Only one new point with the same limit witnesses a capture.
function Core.ObserveFlagScores(event, widget)
  local ids = score.ids
  if not ids or not (ns.Timers and ns.Timers.FlagScores) or Core.obj.mode ~= "flag" then return end
  if event == "UPDATE_UI_WIDGET" then
    if not (Core.plain(widget) and type(widget) == "table") then return end
    local id = widget.widgetID
    if not Core.plain(id) or id ~= ids[1] and id ~= ids[2] then return end
  end
  local a, h, limit = ns.Timers.FlagScores(ids)
  local left, right, max = score.a, score.h, score.limit
  if a == left and h == right and limit == max then return end
  score.a, score.h, score.limit = a, h, limit
  local awaiting = score.awaiting
  score.awaiting = nil
  if not limit then return end
  score.final = a == limit or h == limit
  if score.final then
    Capture(true)
  elseif limit == max then
    local team = a == left + 1 and h == right and "A" or h == right + 1 and a == left and "H"
    if team and team ~= awaiting then Capture(true) end
  end
end

function Core.OnObjectiveChat(event, msg)
  if not Core.active or not Core.obj.mode or type(msg) ~= "string" or Core.issecret(msg) then
    return
  end
  if ns.LocalizedChat then msg = ns.LocalizedChat(msg) end
  if msg:find("|", 1, true) then msg = msg:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
  if Core.obj.mode == "carry" then
    -- Eye of the Storm (and Deephaul Ravine): one neutral flag.
    --   "X has taken the flag!"  "The flag has been dropped."
    --   "The Alliance have captured the flag!"  (respawns after 21s)
    local taker = msg:match("^(.+) has taken the flag!")
    if taker then
      Core.flagCapturedAt, ns.flagRespawnAt = nil, nil
      SetFlagEnemy(Core.EnemyByChatName(taker))
      return
    end
    if msg:find("flag has been dropped") or msg:find("flag has been reset") or msg:find("captured the [Ff]lag") then
      Core.ClearCarriers()
      local now, Timers = GetTime(), ns.Timers
      if msg:find("captured the [Ff]lag") then
        local over = Core.MatchOver()
        local seconds = Timers and not over and Timers.FlagRespawnTime()
        Core.flagCapturedAt, ns.flagRespawnAt = not over and now or nil, seconds and (now + seconds) or nil
      elseif msg:find("flag has been reset") and Core.flagCapturedAt then
        -- The capture's flag is back: learn the gap for the next countdown.
        if Timers then Timers.LearnFlagRespawn(now - Core.flagCapturedAt) end
        Core.flagCapturedAt, ns.flagRespawnAt = nil, nil
      else
        Core.flagCapturedAt, ns.flagRespawnAt = nil, nil
      end
      return
    end
  end
  if event == "CHAT_MSG_BG_SYSTEM_NEUTRAL" and (msg:find("placed at their bases") or msg:find("%f[%a]wins%f[%A]")) then
    Core.ResetAssault()
    Core.ClearCarriers()
    -- Flags back after a capture: learn the gap for the next countdown.
    local Timers = ns.Timers
    if Core.flagCapturedAt and Timers and msg:find("placed at their bases") then
      Timers.LearnFlagRespawn(GetTime() - Core.flagCapturedAt)
    end
    Core.flagCapturedAt, ns.flagRespawnAt = nil, nil
    return
  end
  -- "The Horde flag was picked up by X": the flag's name, not the chat
  -- channel (the carrier's character faction in cross-faction games).
  local flagName = msg:match("The (%a+) [Ff]lag")
  local team = flagName == "Horde" and "A" or flagName == "Alliance" and "H" or nil

  if Core.obj.mode == "orb" then
    local who = msg:match("^(.-) has taken the")
    if who and Core.IsMe(who) then Core.playerObjective = GetTime() end
    local e = who and Core.EnemyByChatName(who)
    if e then
      e.carrier, e.orbSince, e.carrierSeen = true, e.orbSince or time(), GetTime()
    end
    return
  end

  local picker = msg:match("picked up by (.+)!")
  local dropper = msg:match("dropped by (.+)!")
  if picker then
    if team ~= ns.Util.MyTeam() then SetFlagEnemy(Core.EnemyByChatName(picker)) end
    Core.flagCapturedAt, ns.flagRespawnAt = nil, nil
    FlagState(team, "held")
  elseif dropper then
    if ns.Flags and ns.Flags.OlderDrop(team, dropper) then return end
    if team ~= ns.Util.MyTeam() then SetFlagEnemy(nil) end
    FlagState(team, "dropped")
  elseif msg:find("returned to its base") then
    if team and team ~= ns.Util.MyTeam() then SetFlagEnemy(nil) end
    FlagState(team, "home")
  else
    local captured = msg:match("captured the (%a+) [Ff]lag")
    if captured and Core.obj.mode == "flag" then Capture(false, captured)
    elseif captured then Core.ClearCarriers() end
  end
end

-- Arena tokens point at objective carriers anywhere on the map.
function Core.ScanCarrierTokens()
  if not Core.obj.mode then return end
  local now, U = GetTime(), ns.Util
  if Core.obj.mode ~= "orb" then
    local flags = ns.Flags
    if not flags then return end
    flags.Refresh(now)
    if Core.obj.mode == "flag" then
      local a, h = flags.carriers.A, flags.carriers.H
      if a then FlagState("A", a.name and "held" or "dropped") end
      if h then FlagState("H", h.name and "held" or "dropped") end
    end
    local carrier = flags.carriers[ns.Timers.Other(U.MyTeam())]
    local e = carrier and carrier.key and Core.enemies[carrier.key]
    SetFlagEnemy(e and not e.dead and e or nil)
    return
  end
  -- A dropped orb has no reliable announcement. Keep it through brief
  -- visibility gaps but never reapply one from a dead or friendly token.
  for _, e in pairs(Core.enemies) do
    if e.carrier and (e.dead or now - (e.carrierSeen or 0) > 3) then
      e.carrier, e.orbSince, e.carrierSeen = false, nil, nil
    end
  end
  for i = 1, 4 do
    local unit = ns.UnitTokens.arena[i]
    if U.read(UnitExists, unit) and U.read(UnitCanAttack, "player", unit) then
      local key = Core.TickKey(unit)
      local e = key and Core.enemies[key]
      if e then
        if e.dead or U.read(UnitIsDeadOrGhost, unit) then
          e.carrier, e.orbSince, e.carrierSeen = false, nil, nil
        else
          e.carrier, e.orbSince, e.carrierSeen = true, e.orbSince or time(), now
        end
      end
    end
  end
end
