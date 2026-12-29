local addon, ns = ...
local Util = ns.Util

-- Guarded calls, error records, event frames and interval timers on ns.Util.
-- Loads right after core/Util.lua in every host; callers keep using
-- Util.Guard, Util.Events, Util.Every and the rest unchanged.
---------------------------------------------------------------------------
-- Protected calls
---------------------------------------------------------------------------
-- Per-stage failure counters: GuardStats[stage] = { errors, lastError };
-- lastError is the first "stage: message" key (read by Timers.Errors).
Util.GuardStats = {}

local function Message(value)
  if Util.secret(value) then return "?" end
  if type(value) == "string" then return value end
  local text = Util.read(tostring, value)
  return type(text) == "string" and text or "?"
end

local function Trace(e)
  return Message(e) .. "\n" .. (Util.read(debugstack, 4, 6, 0) or "")
end

-- Error text can contain chat escapes, line breaks or long filenames.
-- Display it literally and keep the original trace for saved diagnostics.
function Util.ErrorLine(value, limit)
  local text = Message(value):gsub("[%c]", " ")
  limit = limit or 320
  if #text > limit then text = ns.Text.ClipBytes(text, limit - 3) .. "..." end
  return (text:gsub("|", "||"))
end

-- The host addon's version, read once the client API wrapper has loaded.
local version
local function Version()
  if version == nil and ns.Api then version = ns.Api.AddOnVersion(addon) or false end
  return version or nil
end

Util.ERROR_LIMIT = 64
local validated
local MAX_COUNT = 9007199254740991 -- largest exact incrementable range for Lua doubles

local function Count(value)
  local n = Util.Number(value)
  if n and n > 0 and n <= MAX_COUNT and n % 1 == 0 then return n end
end

local function Field(text)
  if type(text) == "string" and text ~= "" then return text end
end

-- Valid legacy records may have just a time, or no build. Rebuild only
-- this diagnostic table so a broken alias cannot change another setting.
function Util.RepairErrors(db)
  local source = db.errors
  local dropped = Count(db.errorsDropped)
  validated = nil
  if type(source) == "table" and source ~= db then
    local keys = {}
    for key, row in pairs(source) do
      if Field(key) and type(row) == "table" and row ~= db and row ~= source and Count(row.count) then
        keys[#keys + 1] = key
      end
    end
    if #keys > Util.ERROR_LIMIT then
      -- Keep the first records, as the recorder does at runtime.
      table.sort(keys, function(a, b)
        local first, other = Field(source[a].first) or "", Field(source[b].first) or ""
        if first == other then return a < b end
        return first < other
      end)
    end
    if #keys > 0 then validated = {} end
    for i, key in ipairs(keys) do
      local row = source[key]
      local count = Count(row.count)
      if i <= Util.ERROR_LIMIT then
        validated[key] = { count = count, first = Field(row.first), version = Field(row.version), trace = Field(row.trace) }
      else
        dropped = math.min(MAX_COUNT, (dropped or 0) + count)
      end
    end
  end
  db.errors, db.errorsDropped = validated, dropped
end

-- Also handle an early guarded error before the addon's normal load pass
-- and a replacement log. Repeated failures do not scan the saved table.
function Util.ErrorRecords(db)
  if db.errors ~= validated then Util.RepairErrors(db) end
  return validated
end

-- Store a failure in HighgroundDB.errors (read after /reload and by /hg err):
-- errors["stage: first line"] = { count, first = "YYYY-MM-DD HH:MM:SS",
-- version, trace }, at most 64 keys (later new ones only count in
-- errorsDropped). Records stay until /hg clearerr, so the date and version
-- tell old ones apart. Every new message, saved or not, sets Core.lastError.
-- No saved table yet: stats only.
function Util.RecordError(stage, err)
  stage = Message(Util.value(stage) or "?")
  local trace = Message(err)
  local key = stage .. ": " .. trace:match("^[^\r\n]*")
  local stats = Util.GuardStats[stage] or { errors = 0 }
  Util.GuardStats[stage] = stats
  stats.errors, stats.lastError = stats.errors + 1, stats.lastError or key
  local Core = ns.Core
  local db = Core and Core.db or _G[ns.SAVED_VARIABLE or "HighgroundDB"]
  if type(db) ~= "table" then return end
  local records = Util.ErrorRecords(db)
  if not records then
    records = {}
    db.errors, validated = records, records
  end
  local rec = records[key]
  local count = type(rec) == "table" and Count(rec.count)
  if count then rec.count = math.min(MAX_COUNT, count + 1); return end
  if Core then Core.lastError = key end
  local kept = 0
  for _ in pairs(records) do kept = kept + 1 end
  if rec == nil and kept >= Util.ERROR_LIMIT then
    db.errorsDropped = math.min(MAX_COUNT, (Count(db.errorsDropped) or 0) + 1)
    return
  end
  records[key] = { count = 1, first = date and date("%Y-%m-%d %H:%M:%S") or "", version = Version(), trace = trace }
end

-- Forget recorded failures (saved errors, Core.lastError, GuardStats).
function Util.ClearErrors()
  local Core = ns.Core
  local db = Core and Core.db or _G[ns.SAVED_VARIABLE or "HighgroundDB"]
  if type(db) == "table" then db.errors, db.errorsDropped = nil, nil end
  if Core then Core.lastError = nil end
  Util.GuardStats, validated = {}, nil
end

-- Lua 5.1's xpcall takes no arguments. Every event runs through Guard, so
-- arguments wait in reused per-depth slots, not a new closure and tables.
local slots, depth = {}, 0
local function Store(slot, i, n, value, ...)
  if i > n then return end
  slot[i] = value
  return Store(slot, i + 1, n, ...)
end
local function RunSlot()
  local slot = slots[depth]
  return slot.fn(unpack(slot, 1, slot.n))
end
local function Finish(stage, ok, ...)
  if not ok then Util.RecordError(stage, (...)) end
  return ok, ...
end
local function Release(stage, ok, ...)
  local slot = slots[depth]
  for i = 1, slot.n do slot[i] = nil end
  slot.fn, slot.n = nil, 0
  depth = depth - 1
  return Finish(stage, ok, ...)
end

-- Run fn(...) protected. Returns true plus fn's results, or false plus the
-- traceback after recording it (Util.RecordError).
function Util.Guard(stage, fn, ...)
  local n = select("#", ...)
  if n == 0 then return Finish(stage, xpcall(fn, Trace)) end
  depth = depth + 1
  local slot = slots[depth]
  if not slot then slot = {}; slots[depth] = slot end
  slot.fn, slot.n = fn, n
  Store(slot, 1, n, ...)
  return Release(stage, xpcall(RunSlot, Trace))
end

-- Only whether fn succeeded, for callbacks that ignore results.
function Util.RunGuarded(stage, fn)
  return (Finish(stage, xpcall(fn, Trace)))
end

---------------------------------------------------------------------------
-- Frames: events and throttled updates
---------------------------------------------------------------------------
-- A standalone addon on standby (ns.STANDBY, Highground is loaded) or a
-- disabled module registers nothing.
function Util.ModuleEnabled(module)
  return not ns.STANDBY and (not ns.Modules or ns.Modules.Active(module))
end

-- Frame that runs handlers[event](event, ...) through Util.Guard (stage is
-- name, else the event). A handler is a function, or { fn = f, unit = "player" }
-- / { fn = f, unit = { "party1", "party2" } } for RegisterUnitEvent (two units
-- at most; plain RegisterEvent where the client lacks it). Events the client
-- does not know are skipped. frame.handlers[event] can be swapped later.

function Util.Events(handlers, name, module)
  local frame = CreateFrame("Frame")
  frame.handlers = {}
  if not Util.ModuleEnabled(module) then return frame end
  for event, h in pairs(handlers) do
    local fn, unit = h, nil
    if type(h) == "table" then fn, unit = h.fn, h.unit end
    frame.handlers[event] = fn
    if unit then
      local units = type(unit) == "table" and unit or { unit }
      pcall(frame.RegisterUnitEvent or frame.RegisterEvent, frame, event, units[1], units[2])
    else
      pcall(frame.RegisterEvent, frame, event)
    end
  end
  frame:SetScript("OnEvent", function(self, event, ...)
    local fn = self.handlers[event]
    if fn then Util.Guard(name or event, fn, event, ...) end
  end)
  return frame
end

-- A timer can keep a queued callback even after cancellation. Its closure
-- only retains the active tick, and is armed once we have a usable handle.
local function CancelMethod(timer) return timer.Cancel end
local function Schedule(seconds, tick)
  local run
  local timer = Util.read(C_Timer.NewTicker, seconds, function() if run then run() end end)
  local cancel = timer and Util.read(CancelMethod, timer)
  if type(cancel) ~= "function" then return end
  run = tick
  return timer, function()
    run = nil
    Util.call(cancel, timer)
  end
end

-- Construct a stopped ticker for a panel or feature with its own lifetime.
-- Start always begins a fresh interval. Standby never schedules work.
function Util.Ticker(seconds, fn, name, module)
  local handle = { running = false, elapsed = 0 }
  local elapsed, last, stop
  local function Run() fn(elapsed) end
  local function Invoke(dt)
    elapsed = dt
    -- Composite ticks leave timing to their own named stages.
    if name then Util.RunGuarded(name, Run) else Finish("every", xpcall(Run, Trace)) end
  end
  local function Tick()
    local now = Util.Number(Util.read(GetTime))
    if not now then return end
    local dt = now - last
    if dt < 0 then last = now; return end
    if dt + 0.000001 < seconds then return end
    last = now
    -- Roundoff between timestamps must not delay downstream accumulators.
    Invoke(math.max(seconds, dt))
  end
  function handle.Stop()
    handle.running = false
    if stop then stop(); stop, handle.timer = nil, nil end
    if handle.update then
      handle.update = nil
      handle.frame:SetScript("OnUpdate", nil)
      if handle.frame.Hide then handle.frame:Hide() end
    end
  end
  function handle.Start()
    handle.Stop()
    handle.running, handle.elapsed = true, 0
    if seconds > 0 and C_Timer and C_Timer.NewTicker then
      last = Util.Number(Util.read(GetTime))
      if last then handle.timer, stop = Schedule(seconds, Tick) end
      if stop then return end
    end
    -- Zero intervals and clients without a working native ticker. Reuse
    -- the frame across starts, even if a later native request succeeds.
    local function Update(_, dt)
      if handle.update ~= Update then return end
      handle.elapsed = handle.elapsed + (dt or 0)
      if handle.elapsed + 0.000001 >= seconds then
        dt, handle.elapsed = handle.elapsed, 0
        Invoke(math.max(seconds, dt))
      end
    end
    local frame = handle.frame or CreateFrame("Frame")
    handle.frame, handle.update = frame, Update
    if frame.Show then frame:Show() end
    frame:SetScript("OnUpdate", Update)
  end
  if not Util.ModuleEnabled(module) then handle.Start = function() end end
  return handle
end

-- Like Ticker, but starts immediately and always has its own timing stage.
function Util.Every(seconds, fn, name, module)
  local handle = Util.Ticker(seconds, fn, name or "every", module)
  handle.Start()
  return handle
end

-- One reusable alarm per owner. Only a successful schedule arms its
-- callback. Stop releases the work even on clients with only After.
function Util.Delay(name, cancellable, reuse)
  local handle, task, timer, cancel, frame = {}
  local spare, arming, early
  local function Clear()
    handle.pending, task, timer, cancel = nil, nil, nil, nil
    if frame then frame:SetScript("OnUpdate", nil); frame:Hide() end
  end
  function handle.Stop()
    if not handle.pending then return end
    local stop, old = cancel, timer
    Clear()
    if stop then Util.call(stop, old) end
  end
  local function Fire()
    local fn = task
    Clear()
    Util.RunGuarded(name, fn)
  end
  -- A throttle can reuse a one-shot callback after delivery. Never
  -- reuse cancelled or rejected callbacks, which could still arrive.
  local function Callback()
    local function Ready()
      if arming == Ready then
        early = true
      elseif handle.pending == Ready then
        if reuse then spare = Ready end
        Fire()
      end
    end
    return Ready
  end
  local function Try(api, seconds, native)
    if type(api) ~= "function" then return end
    local ready = spare or Callback()
    spare, arming, early = nil, ready, false
    local ok, result = pcall(api, seconds, ready)
    arming = nil
    if not ok or early or Util.secret(result) or result == false then return end
    if native then
      local method = result and Util.read(CancelMethod, result)
      if type(method) ~= "function" then return end
      timer, cancel = result, method
    end
    handle.pending = ready
    return true
  end
  function handle.Start(seconds, fn)
    handle.Stop()
    task = fn
    if C_Timer and (cancellable and Try(C_Timer.NewTimer, seconds, true)
        or Try(C_Timer.After, seconds) or not cancellable and Try(C_Timer.NewTimer, seconds, true)) then
      return timer
    end
    -- Last resort when both client APIs are absent or refuse the request.
    -- Drop the handler as soon as the alarm fires or is cancelled.
    if not frame and not CreateFrame then Clear(); return false end
    local function Update(_, elapsed)
      if handle.pending ~= Update then return end
      seconds = seconds - elapsed
      if seconds <= 0.000001 then Fire() end
    end
    frame = frame or CreateFrame("Frame")
    handle.pending = Update
    frame:SetScript("OnUpdate", Update)
    frame:Show()
  end
  return handle
end
