local _, ns = ...
local Timers = ns.Timers

local TEAM_NAME = ns.Localization.Define({}, { A = "shared.copy.alliance.a21193", H = "shared.copy.horde.cf9229" })

-- Row models and working lists reused on every refresh (Timers.RowPool).
local pool = Timers.RowPool()
local NONE = {}
local clicks, caps, phases = {}, {}, {}
-- Format arguments, refilled on every refresh (translated text is formatted
-- each time, so a language change shows on the next refresh).
local args = { from = {} }
local function ByCapFinish(a, b) return a.c.finish < b.c.finish end
local function ByCapEnd(a, b) return (a.capEnd or math.huge) < (b.capEnd or math.huge) end
local function ByPhaseEnd(a, b) return (a.holdEnd or a.resetEnd) < (b.holdEnd or b.resetEnd) end
local clickEntries = {}
local function Click(e, c)
  local k = clickEntries[#clicks + 1] or {}
  clickEntries[#clicks + 1] = k
  k.e, k.c = e, c
  clicks[#clicks + 1] = k
end

function Timers.ObjectiveRows(now)
  local out = pool:Begin()
  local rules = Timers.Rules()
  Timers.UpdateNodePhases(now)
  -- Enemies clicking a banner right now (their capture cast).
  wipe(clicks)
  for _, e in pairs(ns.enemies or NONE) do
    local c = ns.Capping and ns.Capping(e)
    if c then Click(e, c) end
  end
  table.sort(clicks, ByCapFinish)
  for _, k in ipairs(clicks) do
    local left = math.max(0, k.c.finish - now)
    local row = pool:Add()
    k.e.short = k.e.short or k.e.display:match("^[^-]+")
    Timers.Tag(row, "CAPPING").team = Timers.Other(Timers.MyTeam())
    row.color = Timers.TeamColor(row.team)
    row.text = k.c.node and (k.e.short .. "  " .. k.c.node) or k.e.short
    row.who, row.place = k.e.short, k.c.node
    row.enemy, row.deadline = k.e.key, k.c.finish
    row.left, row.total, row.est = left, k.c.finish - k.c.start, k.c.est
    row.time = string.format("%s%.1fs", k.c.est and "~" or "", left)
  end
  -- Teammates (and you) clicking a banner.
  if ns.AllyCaptures then
    for _, a in ipairs(ns.AllyCaptures()) do
      local left = math.max(0, a.finish - now)
      local node = a.node or a.me and ns.NodeForArea and ns.MyArea and ns.NodeForArea(ns.MyArea()) or nil
      local row = pool:Add()
      Timers.Tag(row, "CAPPING").team = Timers.MyTeam()
      row.color = Timers.TeamColor(row.team)
      row.text = (a.me and ns.Locale:Get("battlegrounds.objectives.you.905cb3") or a.name) .. (node and ("  " .. node) or "")
      row.who, row.place = a.name, node
      row.ally, row.deadline = a.key, a.finish
      row.left, row.total, row.est = left, a.finish - a.start, a.est
      row.time = string.format("%s%.1fs", a.est and "~" or "", left)
    end
  end
  -- Captures in progress.
  wipe(caps)
  for _, n in pairs(Timers.nodes) do
    -- (a capture 20s past its timer that the map never resolved: drop it)
    if n.assault and not n.resolution and not (n.capEnd and now - n.capEnd > 20) then
      caps[#caps + 1] = n
    end
  end
  table.sort(caps, ByCapEnd)
  for _, n in ipairs(caps) do
    local row = pool:Add()
    Timers.Tag(row, "CAP").color, row.team, row.node = Timers.TeamColor(n.assault), n.assault, n
    args.from.value2 = n.owner and TEAM_NAME[n.owner]
    row.text = n.name .. (n.owner and n.owner ~= n.assault and ns.Locale:Format("battlegrounds.objectives.from_value2.47ce47", args.from) or "")
    row.place = n.name
    row.deadline = n.capEnd
    row.left = n.capEnd and n.capEnd - now
    row.total = n.capEnd and n.capStart and (n.capEnd - n.capStart) or Timers.CapTime()
  end
  local capture = rules.capture or NONE
  wipe(phases)
  for _, n in pairs(Timers.nodes) do
    if n.holdEnd or n.resetEnd then phases[#phases + 1] = n end
  end
  table.sort(phases, ByPhaseEnd)
  for _, n in ipairs(phases) do
    local row = pool:Add()
    Timers.Tag(row, n.holdEnd and "LOCK" or "RESET")
    row.color, row.team = n.owner and Timers.TeamColor(n.owner) or ns.Theme.Rgb("textMuted"), n.owner
    row.node, row.deadline = n, n.holdEnd or n.resetEnd
    row.text, row.place, row.left, row.est = n.name, n.name, row.deadline - now, true
    row.total = n.holdEnd and capture.holdSeconds or capture.resetSeconds
  end
  if ns.flagRespawnAt and ns.flagRespawnAt > now then
    local row = pool:Add()
    Timers.Tag(row, "FLAG")
    row.color, row.left, row.icon = ns.Theme.Rgb("white"), ns.flagRespawnAt - now, Timers.FLAG_ICON
    row.text = ns.Locale:Get("battlegrounds.objectives.respawn.1b63d8")
    row.deadline, row.total = ns.flagRespawnAt, Timers.FlagRespawnTime()
  end
  if Timers.AddOverview then Timers.AddOverview(out, now, pool) end
  if Timers.Mechanics then Timers.Mechanics.Append(out, now, pool) end
  return out
end

---------------------------------------------------------------------------
-- Share a countdown or the forecast as one chat line, with
-- team names where the window says YOU or OURS, sent on the call channel
-- or with Ctrl on Forever to the group (core/Calling.lua). In
-- combat the game keeps the button from changing its message. The preview
-- and the guide only print the sample.
---------------------------------------------------------------------------
-- Only the match (or local sample) that painted the window may use it.
function Timers.CanReport(w)
  if Timers.previewing then return true end
  if w.reportPreview or w.reportMatch ~= ns.MatchSerial or not ns.IsActive()
    or not Timers.Enabled() or Timers.MatchOver() then return false end
  if w == Timers.foreWin then return ns.Core.On("forecast") end
  if w == Timers.objWin then return ns.Core.On("objectives") end
  return true
end

-- A timer row or the forecast block on parent. text(data) is its line, or
-- nil; data is the frame's current row (frame.data).
function Timers.ShareFrame(parent, text)
  local function Line(f)
    if f.data and Timers.CanReport(parent) then return text(f.data) end
  end
  return ns.Chat.ShareButton(parent, function(f, group)
    if Timers.previewing then return end
    local macro = ns.Core.ShareMacro(Line(f), group)
    -- Only the requested channel is observable. A macro is not a receipt.
    if macro and ns.GAME == "forever" then Timers.reportChannel = macro:match("^%S+") end
    return macro
  end, function(f, group, action)
    if action and not InCombatLockdown() and not Timers.previewing then return end
    local line = Line(f)
    if not line then return end
    if Timers.previewing then
      Timers.sampleShared = line
      ns.Util.Say(ns.Locale:Format("battlegrounds.share.sample", { text = line }))
    elseif InCombatLockdown() and (action or ns.GAME == "forever") then
      ns.Util.Say(ns.Locale:Get("battlegrounds.share.combat"))
    elseif not action and ns.Core.ShareInChat then
      ns.Core.ShareInChat(line, group)
    end
  end)
end

-- Look up the event behind the last painted row only on hover or click.
-- Repaint owns the reusable rows. Never rebuild them from a click handler.
local function SameWave(row, now)
  local g = row.graveyard
  if g.team ~= row.team or not Timers.CurrentGraveyard(g) then return false end
  local name = Timers.GYName(g)
  if row.place ~= (name ~= "" and name or nil) then return false end
  local at, estimate = Timers.NextWave(g, now)
  return at and math.abs(at - row.deadline) < 0.001 and estimate == row.est
end

local reading = {}
local function StillCasting(unit, key, start, finish)
  -- A player can stop, be delayed, or lose their nameplate between the
  -- last scan and this click. Do not rely on the cached bar alone.
  if not unit or ns.Core.CanonUnit(unit) ~= key then return false end
  local c = ns.Core.CaptureCastOf(unit, reading)
  return c and c.start == start and c.finish == finish
end

local function SameAttempt(row)
  if row.enemy then
    local e = ns.enemies[row.enemy]
    local c = e and ns.Capping(e)
    return c and c.finish == row.deadline and c.node == row.place and c.est == row.est
      and (c.est or StillCasting(e.unit, row.enemy, c.start, c.finish))
  end
  for _, a in ipairs(ns.AllyCaptures()) do
    if a.key == row.ally then
      return a.finish == row.deadline and a.name == row.who and (not a.node or a.node == row.place)
        and a.est == row.est and (not a.unit or StillCasting(a.unit, a.key, a.start, a.finish))
    end
  end
  return false
end

local function ReportTime(row)
  if not row.deadline then
    -- Preview samples use relative times, independent of any live match.
    return row.time ~= "" and row.time or row.left and ((row.est and "~" or "") .. Timers.Clock(row.left)) or nil
  end
  local now, kind = GetTime(), row.kind
  local left = row.deadline - now
  if kind == "CAPPING" then
    if left < 0.05 or not SameAttempt(row) then return nil end
    return string.format("%s%.1fs", row.est and "~" or "", left)
  end
  if left < 0.5 then return nil end
  if row.graveyard then
    if not SameWave(row, now) then return nil end
  elseif kind == "FLAG" then
    if row.deadline ~= ns.flagRespawnAt then return nil end
  elseif row.node then
    local n = row.node
    if Timers.nodes[row.place] ~= n then return nil end
    if kind == "CAP" and (n.assault ~= row.team or n.capEnd ~= row.deadline) then return nil end
    if kind == "LOCK" and (n.owner ~= row.team or n.holdEnd ~= row.deadline) then return nil end
    if kind == "RESET" and n.resetEnd ~= row.deadline then return nil end
  end
  return (row.est and "~" or "") .. Timers.Clock(left)
end

local share = {}
local function ShareArgs(row)
  wipe(share)
  share.team, share.place, share.who = row.team and TEAM_NAME[row.team], row.place, row.who
  share.time = ReportTime(row)
  return share
end

-- Resurrection rows: only a timed wave is worth sharing.
function Timers.ResChatText(row)
  local a = ShareArgs(row)
  if row.kind == "RES" or not (a.team and a.time) then return nil end
  return ns.Locale:Format(a.place and "battlegrounds.share.res" or "battlegrounds.share.res_unplaced", a)
end

-- Countdowns only: scores, base owners, game status and announcements are
-- already on everyone's screen.
local ROW_KEYS = { CAP = "battlegrounds.share.cap", LOCK = "battlegrounds.share.lock",
  RESET = "battlegrounds.share.reset", FLAG = "battlegrounds.share.flag" }
function Timers.ObjectiveChatText(row)
  local a, kind = ShareArgs(row), row.kind
  if not a.time then return nil end
  if kind == "CAPPING" then
    return a.who and a.team and ns.Locale:Format(a.place and "battlegrounds.share.capping" or "battlegrounds.share.capping_unplaced", a) or nil
  end
  if ROW_KEYS[kind] and (a.place or kind == "FLAG") and (a.team or kind ~= "CAP") then
    return ns.Locale:Format(ROW_KEYS[kind], a)
  end
end

-- The resurrection and timers windows, made on first use (named
-- <prefix>TimersFrame and <prefix>BasesFrame: Highground or the folder).
-- The win forecast has its own panel (timers/Forecast.lua).
function Timers.Windows()
  if not Timers.resWin then
    local prefix = ns.FRAME_PREFIX or "Highground"
    Timers.resWin = Timers.MakeWindow(prefix .. "TimersFrame", ns.Locale:Get("battlegrounds.objectives.resurrection.b90edc"), "timersPoint", { "TOP", "TOP", 0, -150 })
    Timers.objWin = Timers.MakeWindow(prefix .. "BasesFrame", ns.Locale:Get("battlegrounds.objectives.timers.94baf9"), "basesPoint",
      { "TOP", "TOP", Timers.THEME.timers.spacing, -150 })
    Timers.resWin.chatText, Timers.objWin.chatText = Timers.ResChatText, Timers.ObjectiveChatText
    -- Titles follow a language change.
    ns.Localization.Bind(Timers.resWin.title, "battlegrounds.objectives.resurrection.b90edc")
    ns.Localization.Bind(Timers.objWin.title, "battlegrounds.objectives.timers.94baf9")
  end
  return Timers.resWin, Timers.objWin
end

function Timers.UpdateWindow(now)
  local resWin, objWin = Timers.Windows()
  Timers.ShowRows(resWin, Timers.Rows(now))
  local db = Timers.DB()
  local rows = Timers.ObjectiveRows(now)
  if db and ns.Core.On("objectives") and #rows > 0 then
    Timers.ShowRows(objWin, rows)
  else
    objWin:Hide()
  end
  local forecast = db and ns.Core.On("forecast") and Timers.Forecast(now)
  if forecast then Timers.ShowForecast(forecast) elseif Timers.foreWin then Timers.foreWin:Hide() end
end
function Timers.HideWindows()
  -- Other plain HUD windows, such as quick callouts, own their visibility.
  if Timers.resWin then Timers.resWin:Hide() end
  if Timers.objWin then Timers.objWin:Hide() end
  if Timers.foreWin then Timers.foreWin:Hide() end
end
ns.Test = ns.Test or {}
ns.Test.timersRows = Timers.Rows
ns.Test.objectiveRows = Timers.ObjectiveRows
ns.Test.predict = function(now)
  local sc = Timers.Scores(now)
  return sc, Timers.Predict(sc, now, false), Timers.Predict(sc, now, true)
end
