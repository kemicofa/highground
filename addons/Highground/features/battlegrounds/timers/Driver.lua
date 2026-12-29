local _, ns = ...
local Timers = ns.Timers

---------------------------------------------------------------------------
-- Timers driver: the 0.25s tick (scans, windows, sharing every 2s), game
-- events, received timer messages (core/Comms.lua) and /hg timers status.
---------------------------------------------------------------------------
local Util, Guard = ns.Util, ns.Util.Guard
local Call = ns.PvPEvents.Call -- guarded steps without per-call tables

-- A preview (/hg bg test) keeps its windows until a battleground starts.
local slowT, sendT = 0, 0
local function Idle()
  if Timers.currentMap then
    Timers.Reset(nil)
  end
  Timers.HideWindows()
end
-- POI and announcement events can arrive before the first timer update.
-- Start the match before recording them so the next update keeps them.
local function PrepareMatch()
  local mapID = Timers.MapID()
  if mapID ~= Timers.currentMap or Timers.RulesKey() ~= Timers.currentRulesKey or ns.MatchSerial ~= Timers.currentMatch then
    Timers.Reset(mapID)
  end
  return mapID
end
local function Tick(dt)
  local live = ns.IsActive and ns.IsActive()
  if Timers.previewing then
    if ns.Core.testMode or (not live and select(2, IsInInstance()) ~= "arena") then return end
    Timers.previewing = nil
  end
  if not live or not Timers.Enabled() then return Idle() end
  local mapID = PrepareMatch()
  slowT, sendT = slowT + dt, sendT + dt
  Call("timers team", Timers.ScanTeam)
  Call("timers window", Timers.UpdateWindow, GetTime())
  if slowT >= 1 then
    slowT = 0
    Call("timers graveyards", Timers.SyncConfiguredGYs, mapID)
    Call("timers nodes", Timers.ScanNodes, mapID)
    Call("timers guides", Timers.ScanGuides)
  end
  if sendT >= 2 then
    sendT = 0
    Call("timers send", Timers.Flush)
  end
end
local function Live()
  return Timers.Enabled() and ns.IsActive and ns.IsActive()
end
-- Runs in a tracked battleground or while previewing; stopping clears it.
ns.PvPEvents.Every(0.25, Tick, "timers", function() return Timers.previewing or Live() end, "battlegrounds", Idle)
local function NodeChat(event, msg)
  if Live() then
    PrepareMatch()
    Guard("timers node announcement", Timers.OnNodeChat, event, msg)
  end
end
local handlers = {
  GROUP_ROSTER_UPDATE = function() Timers.groupChanged = true end,
  AREA_POIS_UPDATED = function()
    if Live() then
      Call("timers nodes", Timers.ScanNodes, PrepareMatch())
    end
  end,
  CHAT_MSG_BG_SYSTEM_ALLIANCE = NodeChat,
  CHAT_MSG_BG_SYSTEM_HORDE = NodeChat,
  CHAT_MSG_BG_SYSTEM_NEUTRAL = NodeChat,
}
Util.Events(handlers, "timers events", "battlegrounds")
-- Share the existing widget listener. On flag maps a score also retires
-- carriers, so keep watching when the timer panel is off.
local function FlagMatch()
  return ns.Core.obj and ns.Core.obj.mode == "flag" and not ns.Core.matchEnded
end
local function WatchScores()
  return Live() or FlagMatch() and ns.IsActive()
end
local function ScoresChanged(event, widget)
  if event ~= "UPDATE_BATTLEFIELD_SCORE" and FlagMatch() then
    ns.Core.ObserveFlagScores(event, widget)
  else
    Timers.ScoresChanged(widget)
  end
end
ns.PvPEvents.Listen({ UPDATE_UI_WIDGET = ScoresChanged, UPDATE_ALL_UI_WIDGETS = ScoresChanged,
  UPDATE_BATTLEFIELD_SCORE = ScoresChanged }, "timers scores", WatchScores, "battlegrounds")
-- Only clients that deliver the combat log to addons (ns.Caps.combatLog).
if ns.Caps.combatLog then
  ns.PvPEvents.Listen({ COMBAT_LOG_EVENT_UNFILTERED = function() Timers.OnCombatLog() end }, "timers combatlog",
    Live, "battlegrounds", Timers.LOG_SUBEVENTS)
end
ns.Comms.Listen(Timers.PREFIX, function(text, channel, sender)
  if Live() and ns.Comms.FromGroup(channel) then Timers.Receive(text, sender) end
end, "timers receive", "battlegrounds")

local function ErrorText()
  local n, first = Timers.Errors()
  if not n then return "" end
  return ns.Locale:Format("battlegrounds.driver.value2_error_x_n_first_r.611499", { value2 = ns.Theme.TipHex("error"), n = n, first = first })
end

function ns.TimersStatus()
  local nA, nH, known = 0, 0, 0
  for _, g in ipairs(Timers.gys) do
    if Timers.Available(g) and (g.team == "A" or g.team == "H") then
      if g.team == Timers.MyTeam() then
        nA = nA + 1
      else
        nH = nH + 1
      end
      if Timers.NextWave(g, GetTime()) then known = known + 1 end
    end
  end
  local n = 0
  for _ in pairs(Timers.nodes) do
    n = n + 1
  end
  local shared = Timers.SharedClock()
  local clock = ns.Locale:Format("battlegrounds.driver.res_every_value1_s_value2.6afa22", { value1 = string.format("%s", tostring(Timers.WavePeriod() or "?") .. (Timers.Downtime() > 0 and string.format("+%.1f", Timers.Downtime()) or "")), value2 = string.format("%s", shared == true and ns.Locale:Get("battlegrounds.driver.one_battleground_clock.d2d911") or shared == false and ns.Locale:Get("battlegrounds.driver.clock_per_graveyard.cb1e8e") or ns.Locale:Get("battlegrounds.driver.clock_sharing_unknown.864bbf")) })
  return ns.Locale:Format("battlegrounds.driver.timers_bases_n_captures_timers_stats_caps.159810", { n = string.format("%d", n), Timers_stats_caps = string.format("%d", Timers.stats.caps), value3 = string.format("%s", tostring(Timers.CapTime() or "?")), clock = string.format("%s", clock), nA = string.format("%d", nA), nH = string.format("%d", nH), known = string.format("%d", known), Timers_stats_waves = string.format("%d", Timers.stats.waves), Timers_stats_guide = string.format("%d", Timers.stats.guide), Timers_stats_votes = string.format("%d", Timers.stats.votes), Timers_stats_sent = string.format("%d", Timers.stats.sent), Timers_stats_recv = string.format("%d", Timers.stats.recv), value13 = string.format("%s", (function()
      local l = Timers.GameGraveyards(Timers.MapID())
      return l and (#l .. " (" .. (l[1].name or tostring(l[1].id or ns.Locale:Get("shared.exchange.unknown.bc7819"))) .. ", ...)") or ns.Locale:Get("shared.copy.none.71f8e7")
    end)()), value14 = string.format("%s", ErrorText()) }) .. ns.Comms.RefusedNote(Timers.stats.unsent)
end
