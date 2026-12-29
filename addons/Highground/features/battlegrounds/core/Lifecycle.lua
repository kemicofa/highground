local _, ns = ...
local Core = ns.Core

---------------------------------------------------------------------------
-- Main loop: the 0.25s tick while active, turning on and off with the
-- battleground. The tick runs the battleground engine (scoreboard, units,
-- nameplates, carriers, captures), then the kill order and its displays.
-- A build that leaves out the kill order (Highground Battlegrounds) has no
-- main panel, scope or target buttons: their stages and calls are skipped.
---------------------------------------------------------------------------

-- Each stage runs protected: one failing stage must not freeze the panel.
-- Errors are kept in HighgroundDB.errors (read after /reload) and in /hg err.
-- Returns only whether fn succeeded; see ns.Util.Guard for results and args.
function Core.Guard(stage, fn)
  return ns.Util.RunGuarded(stage, fn)
end

-- Stages after the live scans, in order: { guard name, Core function }.
-- The function is looked up each tick; a stage this build lacks is skipped.
Core.TICK_STAGES = {
  { "plates", "ScanPlates" }, -- core/Auras.lua
  { "capplates", "UpdateCaptureBars" }, -- ui/CapPlates.lua, below
  { "teamhealers", "InspectTeam" }, -- core/HealerTags.lua
  { "teamicons", "TickTeamIcons" }, -- ui/TeamIconMarks.lua, before the crosses it replaces
  { "healermarks", "UpdateHealerMarks" }, -- ui/HealerMarks.lua
  { "burstmarks", "UpdateBurstMarks" }, -- ui/BurstMarks.lua
  { "dock", "Dock" }, -- ui/Dock.lua
  { "score", "Recompute" }, -- core/Scoring.lua
  { "targetbtn", "UpdateTargetButton" }, -- ui/Actions.lua
  { "render", "Render" }, -- ui/Render.lua
  { "nearby", "PaintNearbyFight" }, -- core/World.lua
}

-- Capture nameplate bars sit under Battleground timers on the General page:
-- off with it, like its other parts (the timers tick stops).
function Core.UpdateCaptureBars()
  if not Core.UpdateCapPlates then return end
  if Core.context ~= "world" and Core.On("timers") then Core.UpdateCapPlates() else Core.HideCapPlates() end
end

-- The error notice, built again only when the theme's colour changes. The
-- render stage rewrites the subtitle each tick, so the notice follows it.
local errorHex, errorLocale, errorText
local function ErrorText()
  local hex, locale = ns.Theme.Hex("danger"), ns.Locale:GetLocale()
  if hex ~= errorHex or locale ~= errorLocale then
    errorHex, errorLocale = hex, locale
    errorText = ns.Locale:Format("battlegrounds.lifecycle.value1_error_r_hg_err.fdd05a", { value1 = hex })
  end
  return errorText
end

function Core.Tick()
  if not Core.active then
    return
  end
  Core.tickAt = GetTime()
  Core.OpenTickKeys()
  if not Core.testMode and Core.context == "world" then
    -- Open-world fights (core/World.lua): Nearby's roster, no objectives.
    Core.Guard("roster", Core.RefreshWorldRoster)
    Core.Guard("scan", Core.ScanUnits)
    Core.Guard("allies", Core.ScanAllyTargets)
    Core.Guard("capture", Core.PruneCasts)
  elseif not Core.testMode then
    if Core.DetectMap() then
      Core.ObjectiveStart()
    end
    -- Poll the scoreboard too: UPDATE_BATTLEFIELD_SCORE doesn't always fire
    -- (e.g. in the starting area before gates open). A recent event-driven
    -- read counts (Core.RefreshRoster sets Core.rosterAt).
    if Core.rosterDirty or GetTime() - (Core.rosterAt or 0) >= 2 then
      Core.Guard("roster", Core.RefreshRoster)
    end
    Core.Guard("carriers", Core.ScanCarrierTokens)
    Core.Guard("scan", Core.ScanUnits)
    Core.Guard("allies", Core.ScanAllyTargets)
    Core.Guard("capture", Core.ScanGroupCasts)
    Core.Guard("capture", Core.ExpireCaptures)
    Core.Guard("capture", Core.PruneCasts)
  end
  for _, stage in ipairs(Core.TICK_STAGES) do
    local fn = Core[stage[2]]
    if fn then Core.Guard(stage[1], fn) end
  end
  if Core.lastError and Core.subtitle then
    Core.subtitle:SetText(ErrorText())
  end
  Core.CloseTickKeys()
end

-- The 0.25 s ticker skips a pass that a target change has just run.
local TICK_GAP = 0.1
function Core.TimedTick()
  if GetTime() - (Core.tickAt or -math.huge) < TICK_GAP then return end
  Core.Tick()
end

-- Kill-order displays on and off (main panel, scope); none without them.
local function ShowPanel(on)
  if Core.frame then Core.frame:SetShown(on) end
end

local ticker, scoreTicker
function Core.SetActive(on, restart)
  if on == Core.active and not (on and restart) then
    return
  end
  Core.active = on
  -- Strangers' healers show the cross only while active (core/TeamIconRules.lua).
  if Core.TeamIconsChanged then Core.TeamIconsChanged() end
  if on then
    Core.UpdateMe()
    local bg = not Core.testMode and Core.context ~= "world"
    if bg then
      if Core.MatchOver() then Core.matchEnded = true end
      Core.ObjectiveStart()
    end
    if InCombatLockdown() then
      Core.layoutPending = true
    else
      ShowPanel(Core.PanelWanted())
    end
    -- The tick has individual guarded stages for the profilers.
    ticker = ticker or ns.Util.Ticker(0.25, Core.TimedTick)
    ticker.Start()
    if bg then
      scoreTicker = scoreTicker or ns.Util.Ticker(5, Core.RequestScores, "score request")
      scoreTicker.Start()
      Core.RequestScores()
      if Core.RequestSpecTags then Core.RequestSpecTags() end
    elseif scoreTicker then scoreTicker.Stop() end
    Core.Tick()
  else
    Core.ResetMatchCallbacks()
    if ticker then ticker.Stop() end
    if scoreTicker then scoreTicker.Stop() end
    if Core.sniper then
      Core.sniper:Hide()
      Core.sniper.soundKey = nil
    end
    if Core.UpdateHealerMarks then Core.UpdateHealerMarks() end
    if Core.UpdateBurstMarks then Core.UpdateBurstMarks() end
    if Core.HideCapPlates then Core.HideCapPlates() end
    if InCombatLockdown() then
      Core.layoutPending = true
    else
      ShowPanel(false)
    end
  end
  ns.PvPEvents.Refresh()
end


-- Team sizes: bg10 (up to 10v10, Blitz included), bg15, bg40 (larger,
-- 35v35 Ashran included). nil when the size is unknown.
function Core.SizeBracket(size)
  if not size then return nil end
  return size <= 10 and "bg10" or size <= 15 and "bg15" or "bg40"
end

-- A battleground Highground doesn't know yet falls back to the game's
-- player limit for the instance.
function Core.TeamSize()
  local ui = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  local _, _, _, _, maxPlayers, _, _, inst = GetInstanceInfo()
  local blitz = ns.Caps.blitz and C_PvP and C_PvP.IsSoloRBG and C_PvP.IsSoloRBG() or false
  local rated = not blitz and Core.IsRatedBG and Core.IsRatedBG() or false
  local bg = ns.ResolveBattleground(ui, inst, ns.CLIENT, blitz and "blitz" or rated and "rated" or "standard")
  if bg then return bg.size end
  return type(maxPlayers) == "number" and Core.plain(maxPlayers) and maxPlayers > 0 and maxPlayers or nil
end

-- The size of the battleground you are in, or nil outside one.
function Core.CurrentBracket()
  if select(2, IsInInstance()) ~= "pvp" then return nil end
  return Core.SizeBracket(Core.TeamSize())
end

-- Where Highground runs, per character (HighgroundCharDB.battlegroundSizes):
-- each battleground size, unrated 10v10 matches and open-world fights.
function Core.SizeEnabled(key)
  local sizes = Core.pos and Core.pos.battlegroundSizes
  return not (type(sizes) == "table" and sizes[key] == false)
end

function Core.SetSizeEnabled(key, on)
  if not Core.RUN_KEYS[key] or not Core.pos then return false end
  ns.Saved.Table(Core.pos, "battlegroundSizes")[key] = on and true or false
  Core.CheckZone()
  if ns.PvPEvents then ns.PvPEvents.Refresh() end
  if ns.Options and ns.Options.RefreshFeatures then ns.Options.RefreshFeatures() end
  return true
end

function Core.SizeOn()
  local bracket = Core.SizeBracket(Core.TeamSize())
  return not bracket or Core.SizeEnabled(bracket)
end

function Core.InRatedBG()
  if ns.Modules and not ns.Modules.Active("battlegrounds") then return false end
  local _, instanceType = IsInInstance()
  if instanceType ~= "pvp" or not Core.SizeOn() then
    return false
  end
  -- 15v15 and epic matches are never rated; unrated 10v10 has its switch
  -- where rated play exists.
  if Core.SizeBracket(Core.TeamSize()) ~= "bg10" or not ns.Caps.rated or Core.SizeEnabled("unrated") then
    return true
  end
  if not C_PvP then return false end
  return (C_PvP.IsRatedBattleground and C_PvP.IsRatedBattleground())
    or (C_PvP.IsRatedMap and C_PvP.IsRatedMap())
    or (C_PvP.IsSoloRBG and C_PvP.IsSoloRBG())
    or false
end

-- Apply the Target recommendations switch to the secure main panel.
function Core.ApplyKillOrder()
  if InCombatLockdown() then
    Core.layoutPending = true -- applied when combat ends
    return
  end
  ShowPanel(Core.PanelWanted())
  if Core.UpdateTargetButton then Core.UpdateTargetButton() end
end

-- Disarm stale row, hero and keyboard actions as soon as the roster
-- changes, even before the next render pass.
function Core.RefreshBoundTargets()
  if Core.UpdateTargetButton then Core.UpdateTargetButton() end
  if Core.ArmCalls then
    if InCombatLockdown() then Core.callsPending = true else Core.ArmCalls() end
  end
end

-- Roster replacement also retires the sticky target and the actions bound
-- to it. A new match can contain the same name with different observations.
function Core.ClearRoster()
  local hadTargets = Core.callEntry or Core.boundKey or next(Core.enemies)
  if Core.specPicker and Core.specPicker:IsShown() then Core.HideSpecPicker() end
  wipe(Core.enemies)
  wipe(Core.order)
  wipe(Core.displayOrder)
  Core.callEntry, Core.killNow = nil, nil
  Core.rosterAt, Core.rosterDirty = nil, nil
  if not hadTargets then return end
  if ns.MapRosterChanged then ns.MapRosterChanged() end
  Core.RefreshBoundTargets()
end

function Core.ResetMatchCallbacks()
  if Core.DiscardReports then Core.DiscardReports() end
  if Core.ResetTargetTick then Core.ResetTargetTick() end
end

function Core.ClearMatch()
  Core.matchEnded = nil
  Core.ResetMatchCallbacks()
  Core.ClearRoster()
  wipe(Core.recentCasts)
  wipe(Core.ownCast)
  wipe(Core.logCaps)
  wipe(Core.allyCaps)
  if Core.ClearCapProbe then Core.ClearCapProbe() end
  if Core.ReleaseDruidModel then Core.ReleaseDruidModel() end
  Core.allyFaction, Core.currentBG, Core.currentProfile, Core.mapKey = nil, nil, nil, nil
  Core.obj.mode, Core.obj.assaultStart, Core.obj.flagEnemy, Core.playerObjective = nil, nil, nil, nil
  ns.flagRespawnAt, Core.flagCapturedAt = nil, nil
end

function Core.CheckZone(entering)
  if Core.testMode then
    return
  end
  local on = Core.InRatedBG()
  local world = not on and Core.WorldFight and Core.WorldFight()
  -- An open-world fight and two consecutive battlegrounds can all keep
  -- the engine active. Each new destination needs its own panel and timers.
  local context = on and "bg" or world and "world" or nil
  local restart = entering == true or context ~= Core.context
  if not context or entering == true or Core.context and restart then Core.ClearMatch() end
  Core.context = context
  Core.SetActive(context ~= nil, restart)
  -- A world fight edits and shows the Open world size's settings.
  if ns.CharacterSettings then ns.CharacterSettings.Update() end
end
