local _, ns = ...

-- Bursty native events (nameplates appearing in a fight, enemies changing
-- targets, roster updates) often request the same refresh many times a
-- second. A throttle runs the first request at once and folds the rest of
-- each window into one trailing call. Repeated requests share one timer.
local Throttle = {}
Throttle.__index = Throttle
ns.Throttle = Throttle

-- fn runs guarded under stage. gap is the shortest time between runs.
function Throttle.New(gap, fn, stage)
  assert(type(gap) == "number" and gap > 0 and type(fn) == "function", "Throttle.New(gap, fn[, stage])")
  local self = setmetatable({ gap = gap, fn = fn, stage = stage or "throttle", last = -math.huge,
    runs = 0 }, Throttle)
  self.delay = ns.Util.Delay(self.stage, false, true)
  self.invoke = function()
    self.last, self.runs = GetTime(), self.runs + 1
    return self.fn()
  end
  self.trailing = function()
    if GetTime() + 0.001 < self.last + self.gap then return self:Request() end
    return self.invoke()
  end
  return self
end

-- Run now, regardless of the window; a waiting trailing call is dropped.
function Throttle:Run()
  self.delay.Stop()
  return ns.Util.RunGuarded(self.stage, self.invoke)
end

-- Run now when the window has passed, else once at its end. Without timers
-- (older clients, isolated tests) every request runs at once.
function Throttle:Request()
  local wait = self.last + self.gap - GetTime()
  -- A native event and the trailing alarm can be delivered in either
  -- order on the same frame. Give that alarm its turn at the deadline.
  if self.delay.pending and wait >= -0.000001 then return end
  if wait <= 0 or not (C_Timer and (C_Timer.After or C_Timer.NewTimer)) then return self:Run() end
  if self.delay.Start(wait, self.trailing) == false then return self:Run() end
end

-- Forget a waiting call, e.g. when the feature turns off or the zone changes.
function Throttle:Cancel()
  self.delay.Stop()
end
