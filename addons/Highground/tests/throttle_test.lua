local t = dofile("../../tools/harness.lua")("throttle")

-- Real Util and Throttle against a stub clock and one-shot timers.
local function Fixture(withTimers)
  local s = { now = 10, timers = {}, runs = 0 }
  local env = setmetatable({ GetTime = function() return s.now end }, { __index = _G })
  if withTimers then
    env.C_Timer = { After = function(delay, fn) s.timers[#s.timers + 1] = { due = s.now + delay, fn = fn } end }
  end
  s.env, s.ns = env, {}
  for _, file in ipairs({ "Util", "Events", "Throttle" }) do
    setfenv(assert(loadfile("libs/core/" .. file .. ".lua")), env)("Highground", s.ns)
  end
  function s:advance(dt)
    self.now = self.now + dt
    local due = {}
    for i = #self.timers, 1, -1 do
      if self.timers[i].due <= self.now then table.insert(due, 1, table.remove(self.timers, i)) end
    end
    for _, timer in ipairs(due) do timer.fn() end
  end
  s.throttle = s.ns.Throttle.New(0.5, function() s.runs = s.runs + 1 end, "test")
  return s
end

t.test("the first request runs at once and a burst shares one trailing run", function()
  local s = Fixture(true)
  s.throttle:Request()
  t.equal(s.runs, 1, "quiet window runs immediately")
  for _ = 1, 50 do s.throttle:Request() end
  t.equal(s.runs, 1, "burst waits")
  t.equal(#s.timers, 1, "one timer for the whole burst")
  s:advance(0.25)
  t.equal(s.runs, 1, "nothing runs before the window ends")
  s:advance(0.25)
  t.equal(s.runs, 2, "trailing run at the end of the window")
  s:advance(1)
  t.equal(s.runs, 2, "no repeat without requests")
  s.throttle:Request()
  t.equal(s.runs, 3, "a request after a quiet window runs at once")
end)

t.test("direct runs restart the window and stale timers cannot run early", function()
  local s = Fixture(true)
  s.throttle:Request()
  s:advance(0.25)
  s.throttle:Request() -- waits for 10.5
  s.throttle:Run() -- interval update at 10.25
  t.equal(s.runs, 2, "direct run")
  s:advance(0.1)
  s.throttle:Request() -- waits for 10.75
  s:advance(0.15)
  t.equal(s.runs, 2, "the earlier timer at 10.5 does not run the later window")
  s:advance(0.25)
  t.equal(s.runs, 3, "the later window runs once")
end)

t.test("cancel drops a waiting run; failures are guarded and recorded", function()
  local s = Fixture(true)
  s.throttle:Request()
  s.throttle:Request()
  s.throttle:Cancel()
  s:advance(1)
  t.equal(s.runs, 1, "cancelled run never happens")
  local broken = s.ns.Throttle.New(0.5, function() error("broken", 0) end, "broken stage")
  t.equal(broken:Request(), false, "failure reported")
  t.equal(s.ns.Util.GuardStats["broken stage"].errors, 1, "failure recorded under its stage")
  t.equal(pcall(s.ns.Throttle.New, 0, function() end), false, "a window is required")
end)

t.test("a delayed timer cannot consume a restart before the new deadline", function()
  local s = Fixture(true)
  local throttle = s.throttle
  throttle:Request()
  throttle:Request()
  local first = s.timers[1]
  throttle:Cancel()
  s:advance(0.3)
  throttle:Run()
  throttle:Request()
  s:advance(0.2)
  first.fn()
  t.equal(s.runs, 2, "stale callbacks leave the new window alone")
  s:advance(0.3)
  t.equal(s.runs, 3, "the current window completes once")
end)

t.test("without timers every request runs", function()
  local s = Fixture(false)
  for _ = 1, 3 do s.throttle:Request() end
  t.equal(s.runs, 3, "no deferred work without a timer API")
end)

t.test("refused timers leave no stuck refresh or duplicate run", function()
  for _, mode in ipairs({ "throws", "declines", "early" }) do
    local s, stale = Fixture(true)
    local after = s.env.C_Timer.After
    s.env.C_Timer.After = function(_, fn)
      stale = fn
      if mode == "throws" then error("timer denied") end
      if mode == "early" then fn(); return end
      return false
    end
    s.env.C_Timer.NewTimer = function(delay, fn)
      after(delay, fn)
      return { Cancel = function() end }
    end
    local throttle = s.throttle
    throttle:Request()
    for _ = 1, 200 do throttle:Request() end
    t.equal(#s.timers, 1, "one fallback timer")
    t.equal(s.runs, 1, "no immediate duplicate")
    s:advance(0.5)
    stale()
    t.equal(s.runs, 2, "one refresh after a " .. mode .. " timer")
    s.env.C_Timer.After = after
    throttle:Request()
    s:advance(0.5)
    t.equal(s.runs, 3, "the next burst still runs")
  end
end)

t.test("early or lost callbacks preserve the window and cannot block a later request", function()
  local s = Fixture(true)
  local throttle = s.throttle
  throttle:Request()
  throttle:Request()
  s.now = s.now + 0.2
  table.remove(s.timers, 1).fn()
  t.equal(s.runs, 1, "an early timer waits out the window")
  t.equal(#s.timers, 1, "only the remaining interval is armed")
  local late = table.remove(s.timers, 1)
  s:advance(1)
  throttle:Request()
  t.equal(s.runs, 2, "a quiet request need not wait for a lost timer")
  late.fn()
  t.equal(s.runs, 2, "an overdue callback cannot repeat a direct refresh")
end)

t.test("isolated hosts without a usable timer or frame never lose a request", function()
  local s = Fixture(true)
  s.env.C_Timer.After = function() return false end
  for _ = 1, 3 do s.throttle:Request() end
  t.equal(s.runs, 3, "nothing can be deferred")
end)

t.test("a burst arriving on the deadline lets the pending callback finish", function()
  local s = Fixture(true)
  s.throttle:Request()
  s.throttle:Request()
  s.now = s.now + 0.5
  for _ = 1, 25 do s.throttle:Request() end
  t.equal(s.runs, 1, "no extra leading call on the boundary")
  t.equal(#s.timers, 1, "same-frame events add no timers")
  s:advance(0)
  t.equal(s.runs, 2, "trailing refresh ran once")
  s:advance(1)
  t.equal(s.runs, 2, "no spurious next window")
end)

t.test("a refused reused callback cannot take a later window", function()
  local s, stale = Fixture(true)
  local after = s.env.C_Timer.After
  s.throttle:Run()
  s.throttle:Request()
  local delivered = s.timers[1].fn
  s:advance(0.5)
  s.env.C_Timer.After = function(_, fn) stale = fn; return false end
  s.throttle:Request()
  t.equal(stale, delivered, "reuse only after delivery")
  s.env.C_Timer.After = after
  s.throttle:Request()
  t.equal(s.runs, 3, "refusal falls back to one direct refresh")
  s.now = s.now + 0.5
  stale()
  t.equal(s.runs, 3, "refused callback cannot run even on a later deadline")
  s:advance(0)
  t.equal(s.runs, 4, "next accepted callback still runs")
end)

t.test("a burst uses a single bounded timer allocation", function()
  local s = Fixture(true)
  s.throttle:Request()
  local compiling = jit and jit.status()
  if compiling then jit.off() end
  collectgarbage("collect"); collectgarbage("stop")
  local before = collectgarbage("count")
  for _ = 1, 500 do s.throttle:Request() end
  local grown = collectgarbage("count") - before
  collectgarbage("restart")
  if compiling then jit.on() end
  assert(grown < 0.5, "requests allocated " .. grown .. " KiB")
end)

t.test("successive completed windows reuse their callback without growing the heap", function()
  local s, wake = Fixture(true)
  -- Keep the fake timer allocation-free so this measures addon work.
  s.env.C_Timer.After = function(_, fn) wake = fn end
  local function Burst()
    s.throttle:Request()
    s.now = s.now + 0.5
    local ready = wake
    wake = nil
    ready()
  end
  local compiling = jit and jit.status()
  if compiling then jit.off() end
  s.throttle:Run()
  for _ = 1, 10 do Burst() end
  collectgarbage("collect"); collectgarbage("stop")
  local before = collectgarbage("count")
  for _ = 1, 1000 do Burst() end
  local grown = collectgarbage("count") - before
  collectgarbage("restart")
  if compiling then jit.on() end
  t.equal(s.runs, 1011, "each window refreshes once")
  assert(grown < 1, "repeated refreshes allocated " .. grown .. " KiB")
end)

t.finish("Throttle: " .. t.tests .. " tests, " .. t.checks .. " checks")
