local _, ns = ...
local Core = ns.Core

---------------------------------------------------------------------------
-- Slash
---------------------------------------------------------------------------
-- /hg probe: report which APIs return readable vs secret values right now,
-- on your target. Results are also saved to HighgroundDB.lastProbe.
local function Pack(...) return { n = select("#", ...), ... } end
function Core.Probe(say)
  local out = {}
  local function show(label, f, ...)
    -- Count results explicitly: # is unreliable when a result is nil.
    local res = Pack(pcall(f, ...))
    local text
    if not res[1] then
      text = ns.Locale:Format("highground.diagnostics.error_value2.731725", { value2 = tostring(res[2]) })
    else
      local parts = {}
      for i = 2, math.max(res.n, 2) do
        local v = res[i]
        if Core.issecret(v) then
          parts[#parts + 1] = ns.Locale:Get("shared.copy.secret.3c3b27")
        elseif v == nil then
          parts[#parts + 1] = "nil"
        elseif type(v) == "table" then
          local okLen, n = pcall(function() return #v end)
          parts[#parts + 1] = okLen and Core.plain(n) and ("table#" .. n) or ns.Locale:Get("highground.diagnostics.table_secret_len.2b8979")
        else
          parts[#parts + 1] = tostring(v)
        end
      end
      text = table.concat(parts, ", ")
    end
    out[#out + 1] = label .. " = " .. text
    say(label .. " = " .. ns.Theme.TipHex("gold") .. text .. "|r")
  end
  local _, instanceType = IsInInstance()
  show("instance", function() return instanceType end)
  local pvp, auras = C_PvP or {}, C_UnitAuras or {}
  show("IsRatedBattleground", pvp.IsRatedBattleground)
  show("IsSoloRBG", pvp.IsSoloRBG)
  show("GetActiveMatchState", pvp.GetActiveMatchState)
  show(ns.Locale:Get("highground.diagnostics.addon_active_enemies_allyfaction.8511f9"), function()
    local n = 0
    for _ in pairs(Core.enemies) do n = n + 1 end
    return Core.active, n, tostring(Core.allyFaction)
  end)
  if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
    show("InChatMessagingLockdown", C_ChatInfo.InChatMessagingLockdown)
  end
  show("NumBattlefieldScores", GetNumBattlefieldScores)
  local count, legacy = ns.Api.ScoreCount(), {}
  show(ns.Locale:Get("highground.diagnostics.rows_per_team_faction_count.6f7513"), function()
    local counts = {}
    for i = 1, count do
      local info = ns.Api.ScoreInfo(i, legacy)
      local f = info and info.faction
      if Core.plain(f) and (f == 0 or f == 1) then
        counts[f] = (counts[f] or 0) + 1
      end
    end
    local parts = {}
    for f, c in pairs(counts) do
      parts[#parts + 1] = f .. ":" .. c
    end
    return table.concat(parts, " ")
  end)
  if count > 0 then
    show("score[1].name/class/spec/faction", function()
      local i = ns.Api.ScoreInfo(1, legacy)
      if i then return i.name, i.classToken, i.talentSpec, i.faction end
    end)
  end
  local u = "target"
  if not UnitExists(u) then
    say(ns.Locale:Get("highground.diagnostics.no_target_target_an_enemy_player_and.38123f"))
  else
    show("UnitName", UnitName, u)
    show("UnitClass", UnitClass, u)
    show("UnitIsPlayer", UnitIsPlayer, u)
    show("UnitCanAttack", UnitCanAttack, "player", u)
    show(ns.Locale:Get("highground.diagnostics.canonunit_in_roster.12afb7"), function()
      local k = Core.CanonUnit(u)
      return k, k and Core.enemies[k] ~= nil
    end)
    show("UnitIsDeadOrGhost", UnitIsDeadOrGhost, u)
    show("UnitHealthPercent", UnitHealthPercent, u, true)
    show(ns.Locale:Get("highground.diagnostics.big_defensive_auras.8141dc"), auras.GetUnitAuras, u, "HELPFUL|BIG_DEFENSIVE")
    show(ns.Locale:Get("highground.diagnostics.external_defensive_auras.d8be86"), auras.GetUnitAuras, u, "HELPFUL|EXTERNAL_DEFENSIVE")
    show(ns.Locale:Get("highground.diagnostics.crowd_control_auras.2c5213"), auras.GetUnitAuras, u, "HARMFUL|CROWD_CONTROL")
    show(ns.Locale:Get("highground.diagnostics.important_non_def_auras.acc18a"), auras.GetUnitAuras, u, "HELPFUL|IMPORTANT|!BIG_DEFENSIVE|!EXTERNAL_DEFENSIVE")
    show("GetRaidTargetIndex", GetRaidTargetIndex, u)
    show(ns.Locale:Get("highground.diagnostics.unitpowermax_mana.6d9b00"), UnitPowerMax, u, 0)
    show("UnitHealthMax", UnitHealthMax, u)
    show("UnitPowerType", UnitPowerType, u)
    show(ns.Locale:Get("highground.diagnostics.target_s_target_is_you.c61417"), UnitIsUnit, u .. "target", "player")
    show(ns.Locale:Get("highground.diagnostics.raid1target_name.db2421"), UnitName, "raid1target")
    show(ns.Locale:Get("highground.diagnostics.nearest_band_yards_secret_answer.8743d7"), Core.NearestBand, u)
  end
  show(ns.Locale:Get("highground.diagnostics.rows_bound_row1_macro.155a1a"), function()
    return HighgroundRow1 and HighgroundRow1:GetAttribute("macrotext1")
  end)
  Core.db.lastProbe = { t = date("%Y-%m-%d %H:%M:%S"), lines = out }
  say(ns.Locale:Get("highground.diagnostics.saved_to_savedvariables_written_on_reload_or.f5faa5"))
end

-- Opt-in, finite capture for problems that cannot be reproduced in the
-- simulator. Nothing is wrapped or scheduled until /hg perf start is used.
-- Both recorders instrument the same two guard functions. Remove a hook
-- from the middle as well as the top when they stop in a different order.
-- An external wrapper can retain a retired callback, so leave a pass-through
-- there without retaining the report, timer, observers or their closures.
local active = {}
function Core.InstallCaptureHook(hooks, owner, key, observe)
  if type(owner) ~= "table" or type(owner[key]) ~= "function" then return end
  local h = { owner = owner, key = key, original = owner[key], observe = observe }
  function h.wrapper(...)
    if h.observe then return h.observe(h.original, ...) end
    return h.original(...)
  end
  hooks[#hooks + 1], active[h], owner[key] = h, true, h.wrapper
end

function Core.RemoveCaptureHooks(hooks)
  for i = #hooks, 1, -1 do
    local h = hooks[i]
    if h.owner[h.key] == h.wrapper then h.owner[h.key] = h.original end
    -- Fixed inventories of addon callbacks, scanned only on stop.
    active[h], hooks[i] = nil, nil
    for other in pairs(active) do
      if other.original == h.wrapper then other.original = h.original end
    end
    h.observe, h.owner, h.wrapper = nil, nil, nil
  end
end

local capture
local U = ns.Util
local function Reading(value)
  local n = U.Number(value)
  if n and n >= 0 then return n end
end

function Core.CaptureClock()
  if debugprofilestop then return Reading(U.read(debugprofilestop)) end
  local now = Reading(U.read(GetTime))
  return now and now * 1000
end

local function Heap(s)
  local kb = Reading(U.read(s.heap, "count"))
  if not kb then s.report.partial = true end
  return kb
end

local function Delta(s, before, after)
  if before and after then return math.max(0, after - before) end
  s.report.partial = true
  return 0
end

local function Count(values)
  local n = 0
  for _ in pairs(type(values) == "table" and values or {}) do n = n + 1 end
  return n
end

local function Buffers()
  local W, B, N = ns.Reputation or {}, ns.Bounty or {}, ns.Nearby or {}
  local P = B.Public or {}
  local errors = 0
  local records = U.ErrorRecords(Core.db)
  for _, row in pairs(records or {}) do errors = errors + row.count end
  return { enemies = Count(Core.enemies), nearby = Count(N.seen), errors = errors,
    errorKeys = Count(records), reputationQueue = Count(W.outbox), reputationPeers = Count(W.peers),
    reputationProbes = Count(W.probes), reputationIncoming = Count(W.incoming),
    bountyQueue = Count(P.outbox), bountyPeers = Count(P.peers), bountyIncoming = Count(P.incoming) }
end

local function AddonMemory()
  U.call(ns.Api.Fn("C_AddOns", "UpdateAddOnMemoryUsage"))
  local value = U.read(ns.Api.Fn("C_AddOns", "GetAddOnMemoryUsage"), ns.ADDON or "Highground")
  return Reading(value)
end

local function UIState()
  local W, H, J = ns.Reputation and ns.Reputation.UI or {}, ns.Hub or {}, ns.EnemyJournal or {}
  local function State(frame)
    return not frame and "unbuilt" or frame:IsVisible() and "visible" or frame:IsShown() and "parent-hidden" or "hidden"
  end
  return { hub = State(H.win), hubPage = H.current, reputation = State(W.window),
    report = State(W.report), reason = State(W.reason), details = State(W.details), journal = State(J.win) }
end

local function Elapsed(s)
  local now = Reading(U.read(GetTime))
  if now and s.started and now >= s.started then return now - s.started end
  s.report.partial = true
  return s.ticks
end

local function Sample(s)
  local r = s.report
  local fps = Reading(U.read(GetFramerate))
  if type(fps) == "number" then
    r.fpsSamples, r.fpsTotal = r.fpsSamples + 1, r.fpsTotal + fps
    r.fpsMin = math.min(r.fpsMin or fps, fps)
  end
  r.elapsed = math.max(r.elapsed or 0, Elapsed(s))
  r.heapEnd = Heap(s)
  if #r.samples < 8 and r.elapsed >= s.nextSample then
    r.samples[#r.samples + 1] = { seconds = r.elapsed, heapKB = r.heapEnd, fps = fps, ui = UIState() }
    s.nextSample = s.nextSample + 10
  end
end

local function HeapChange(r, format)
  local startKB, endKB = Reading(r.heapStart), Reading(r.heapEnd)
  return startKB and endKB and string.format(format, (endKB - startKB) / 1024) or "?"
end

function Core.StopPerformance(say)
  local s = capture
  if not s then return false end
  capture = nil
  Core.RemoveCaptureHooks(s.hooks)
  U.call(s.cancel, s.timer)
  Sample(s)
  local r = s.report
  r.running, r.finished = false, date("%Y-%m-%d %H:%M:%S")
  r.buffersEnd, r.addonEndKB, r.uiEnd = Buffers(), AddonMemory(), UIState()
  if say then
    say(ns.Locale:Format("highground.diagnostics.performance_capture_finished_r_elapsed_s_value2.456c6f", { r_elapsed = string.format("%.0f", r.elapsed), value2 = HeapChange(r, "%.1f"), value3 = string.format("%s", r.fpsMin and ns.Locale:Format("highground.diagnostics.lowest_sampled_fps_r_fpsmin.51817c", { r_fpsMin = string.format("%.0f", r.fpsMin) }) or "") }))
    if r.partial then say(ns.Locale:Get("commands.perf.partial")) end
    say(ns.Locale:Get("highground.diagnostics.use_hg_perf_for_the_largest_callbacks.afdd74"))
  end
  return true
end

function Core.StartPerformance(say)
  if capture then say(ns.Locale:Get("highground.diagnostics.performance_capture_is_already_running_it_stops.daedc6")); return end
  if not Core.db or type(collectgarbage) ~= "function" or not C_Timer or not C_Timer.NewTicker then
    say(ns.Locale:Get("highground.diagnostics.this_client_does_not_expose_the_apis.501690")); return
  end
  local memory = Reading(U.read(collectgarbage, "count"))
  if not memory then say(ns.Locale:Get("highground.diagnostics.lua_memory_measurement_is_unavailable_on_this.38253f")); return end
  local r = { version = 2, started = date("%Y-%m-%d %H:%M:%S"), running = true,
    stages = {}, details = {}, routes = {}, routeKeys = 0, samples = {}, work = {}, fpsSamples = 0, fpsTotal = 0, keys = 0,
    buffersStart = Buffers(), addonStartKB = AddonMemory(), uiStart = UIState() }
  local s = { report = r, hooks = {}, heap = collectgarbage, nextSample = 0, inside = false, say = say, ticks = 0 }
  -- Acquire a finite timer before wrapping anything. Even a failed Cancel
  -- cannot keep a report alive or stop the next capture from an old tick.
  local function Tick()
    local current = capture
    if not current or current.tick ~= Tick then return end
    current.ticks = current.ticks + 1
    if current.ticks >= 60 or Elapsed(current) >= 60 then Core.StopPerformance(current.say)
    else Sample(current) end
  end
  s.tick = Tick
  s.timer = U.read(C_Timer.NewTicker, 1, Tick, 60)
  s.cancel = U.read(function() return s.timer and s.timer.Cancel end)
  if type(s.cancel) ~= "function" then
    say(ns.Locale:Get("highground.diagnostics.this_client_does_not_expose_the_apis.501690"))
    return
  end
  local function Finish(row, memoryBefore, timeBefore, ...)
    if capture ~= s then return ... end
    local kb, ms = Delta(s, memoryBefore, Heap(s)), Delta(s, timeBefore, Core.CaptureClock())
    row.calls, row.kb, row.ms = row.calls + 1, row.kb + kb, row.ms + ms
    row.maxKB, row.maxMS = math.max(row.maxKB, kb), math.max(row.maxMS, ms)
    s.inside = false
    return ...
  end
  for _, key in ipairs({ "Guard", "RunGuarded" }) do
    Core.InstallCaptureHook(s.hooks, U, key, function(original, stage, fn, ...)
      if capture == s and stage == "router:enter" then
        local to = ...
        local name = type(to) == "table" and to.name
        if type(name) == "string" then
          local windows = ns.Kit and ns.Kit.Windows
          local frame = windows and windows.frames[name]
          if frame then name = "window:" .. (frame:GetName() or name) end
          name = ns.Text.ClipBytes(name, 80)
          if not r.routes[name] then
            if r.routeKeys >= 15 then name = "other"
            else r.routeKeys = r.routeKeys + 1 end
          end
          r.routes[name] = (r.routes[name] or 0) + 1
        end
      end
      if capture ~= s or s.inside then return original(stage, fn, ...) end
      local label = type(stage) == "string" and stage or "unknown"
      if #label > 80 then label = ns.Text.ClipBytes(label, 80) end
      if not r.stages[label] and r.keys >= 63 then label = "other" end
      local row = r.stages[label]
      if not row then
        row = { calls = 0, kb = 0, ms = 0, maxKB = 0, maxMS = 0 }
        r.stages[label] = row
        if label ~= "other" then r.keys = r.keys + 1 end
      end
      s.inside = true
      return Finish(row, Heap(s), Core.CaptureClock(), original(stage, fn, ...))
    end)
  end
  -- Inclusive suboperations explain the aggregate sync row. They may nest,
  -- so never add these rows to each other or to the outer stage totals.
  local W = ns.Reputation
  local function DetailFinish(row, memory, started, ...)
    if capture ~= s then return ... end
    row.calls = row.calls + 1
    row.kb = row.kb + Delta(s, memory, Heap(s))
    row.ms = row.ms + Delta(s, started, Core.CaptureClock())
    return ...
  end
  for _, entry in ipairs({ { W, "Reconcile", "reputation scope/access" },
    { W, "Discover", "reputation discovery" }, { W, "RequestSync", "reputation update requests" },
    { W, "GuildDiscoveryTick", "reputation guild announcements" },
    { W, "PumpSnapshots", "reputation snapshots" }, { W, "Flush", "reputation transport" },
    { W and W.UI, "Refresh", "reputation UI" }, { W and W.UI, "RefreshDialogs", "reputation dialogs" } }) do
    local owner, key, label = unpack(entry)
    if owner and type(owner[key]) == "function" then
      local row = { calls = 0, kb = 0, ms = 0 }
      r.details[label] = row
      Core.InstallCaptureHook(s.hooks, owner, key, function(original, ...)
        if capture ~= s then return original(...) end
        return DetailFinish(row, Heap(s), Core.CaptureClock(), original(...))
      end)
    end
  end
  -- Count addon work without intercepting or replacing native game APIs.
  for _, entry in ipairs({ { ns.Organizations, "Members", "rosterBuilds" },
    { ns.Organizations, "Member", "memberLookups" }, { ns.Organizations, "List", "organizationLists" },
    { ns.Guild, "ReadRoster", "guildRosterReads" } }) do
    local owner, key, name = unpack(entry)
    if owner and type(owner[key]) == "function" then
      r.work[name] = 0
      Core.InstallCaptureHook(s.hooks, owner, key, function(original, ...)
        if capture == s then r.work[name] = r.work[name] + 1 end
        return original(...)
      end)
    end
  end
  Core.db.lastPerformance, capture = r, s
  s.started, r.heapStart = Reading(U.read(GetTime)), Heap(s) or memory
  Sample(s)
  say(ns.Locale:Get("highground.diagnostics.capturing_highground_for_60_seconds_keep_playing.a07a5b"))
end

function Core.PerformanceReport(say)
  local r = Core.db and Core.db.lastPerformance
  if type(r) ~= "table" or not Reading(r.heapStart) then
    say(ns.Locale:Get("highground.diagnostics.use_hg_perf_start_to_capture_60.cb1229"))
    return
  end
  local status = capture and capture.report == r and "commands.perf.running"
    or r.running == true and "commands.perf.interrupted" or "commands.perf.complete"
  say(ns.Locale:Format("highground.diagnostics.performance_value1_value2_s_lua_heap_value3.1ce209", {
    value1 = ns.Locale:Get(status), value2 = string.format("%.0f", Reading(r.elapsed) or 0), value3 = HeapChange(r, "%+.1f") }))
  if r.partial then say(ns.Locale:Get("commands.perf.partial")) end
  local samples, total, low = Reading(r.fpsSamples), Reading(r.fpsTotal), Reading(r.fpsMin)
  if samples and samples >= 1 and samples % 1 == 0 and total and low then
    say(ns.Locale:Format("highground.diagnostics.sampled_fps_average_value1_lowest_r_fpsmin.902e04", {
      value1 = string.format("%.0f", total / samples), r_fpsMin = string.format("%.0f", low) }))
  end
  local startKB, endKB = Reading(r.addonStartKB), Reading(r.addonEndKB)
  if startKB and endKB then
    say(ns.Locale:Format("highground.diagnostics.highground_memory_value1_value2_mib.6486e9", {
      value1 = string.format("%.1f", startKB / 1024), value2 = string.format("%.1f", endKB / 1024) }))
  end
  local rows = {}
  for name, value in pairs(type(r.stages) == "table" and r.stages or {}) do
    if type(name) == "string" and type(value) == "table" then
      local kb, ms, calls, peak = Reading(value.kb), Reading(value.ms), Reading(value.calls), Reading(value.maxMS)
      if kb and ms and calls and calls % 1 == 0 and peak then
        rows[#rows + 1] = { name = name, kb = kb, ms = ms, calls = calls, peak = peak }
      end
    end
  end
  table.sort(rows, function(a, b)
    if a.kb == b.kb then return a.name < b.name end
    return a.kb > b.kb
  end)
  for i = 1, math.min(6, #rows) do
    local row = rows[i]
    say(ns.Locale:Format("highground.diagnostics.row_name_value_kb_kib_value_ms.d097f9", {
      row_name = U.ErrorLine(row.name, 80), value_kb = string.format("%.1f", row.kb),
      value_ms = string.format("%.1f", row.ms), value_calls = string.format("%d", row.calls), value_maxMS = string.format("%.1f", row.peak) }))
  end
  say(ns.Locale:Get("highground.diagnostics.callback_allocations_are_lower_bounds_if_gc.8a0f50"))
end
