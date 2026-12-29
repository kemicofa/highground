local t = dofile("../../tools/harness.lua")("bounty screenshots")
local fixture = dofile("tests/bounties/public/fixture.lua")

local function New(build)
  local s = fixture.new("Hunter", { build = build, client = build == 40402 and "cata" or "retail" })
  local B = s.ns.Bounty
  s.screenshots = 0
  s.env.Screenshot = function() s.screenshots = s.screenshots + 1 end
  function s:poster(name)
    local b = assert(B.Add(name, 1))
    B.Proof.Show(b, "observed killing blow")
    return B.Proof.win
  end
  return s, B.Proof
end

-- The simulator checks inherited visibility but dispatches scripts for
-- explicit Show and Hide only. Deliver the parent transition as well.
local function Visible(s, w, shown)
  s.env.UIParent:SetShown(shown)
  s:runScript(w, shown and "OnShow" or "OnHide")
end

for _, build in ipairs({ 40402, 120100, 16001 }) do
  t.test(build .. ": an interrupted render waits for a new visible frame", function()
    local s, p = New(build)
    local w = s:poster("First")
    s:advance(0.1)
    Visible(s, w, false)
    s:poster("Second")
    s:advance(1)
    t.equal(s.screenshots, 0, "hidden parent")
    t.equal(w.item.bounty.name, "First-Realm", "original poster retained")
    Visible(s, w, true)
    s:advance(0.15)
    t.equal(s.screenshots, 0, "allow the visible poster time to render")
    s:advance(0.15)
    t.equal(s.screenshots, 1, "first poster")
    s:event("SCREENSHOT_SUCCEEDED")
    t.equal(w.item.bounty.name, "Second-Realm", "queued poster follows")
    s:advance(0.3)
    s:event("SCREENSHOT_SUCCEEDED")
    t.equal(s.screenshots, 2, "one request per poster")
    assert(w.check:IsShown() and not p.active)
    s:assertHealthy()
  end)

  t.test(build .. ": restoring the UI cannot retry a failed screenshot", function()
    local s, p = New(build)
    local w = s:poster("First")
    s:advance(0.3)
    Visible(s, w, false)
    s:event("SCREENSHOT_FAILED")
    Visible(s, w, true)
    s:advance(1)
    t.equal(s.screenshots, 1, "retry requires a click")
    assert(not p.active and w.retry:IsEnabled() and w.retry:IsVisible())
    w.retry:Click()
    s:advance(0.3)
    s:event("SCREENSHOT_SUCCEEDED")
    t.equal(s.screenshots, 2, "explicit retry")
    assert(w.check:IsShown() and not p.active)
    s:assertHealthy()
  end)

  t.test(build .. ": refused timers still allow a deadline and a manual retry", function()
    local s, p = New(build)
    local timers = s.env.C_Timer
    local after, native = timers.After, timers.NewTimer
    local function Denied(seconds, fn)
      if seconds == 0.25 or seconds == 8 then return false end
      return native(seconds, fn)
    end
    timers.After, timers.NewTimer = Denied, Denied
    local w = s:poster("First")
    s:advance(0.4)
    t.equal(s.screenshots, 1, "render delay falls back to a frame")
    assert(p.active and not w.check:IsShown())
    s:advance(9)
    t.equal(w.item.captureState, "failed", "timeout survives timer refusal")
    assert(w.close:IsEnabled() and w.retry:IsEnabled() and not p.active)
    timers.After, timers.NewTimer = after, native
    w.retry:Click()
    s:advance(0.3)
    s:event("SCREENSHOT_SUCCEEDED")
    assert(w.check:IsShown() and not p.active)
    s:assertHealthy()
  end)
end

t.test("explicit rejection and errors offer a retry without waiting for a timeout", function()
  local s, p = New(16001)
  local attempts = 0
  s.env.Screenshot = function()
    attempts = attempts + 1
    if attempts == 1 then return false end
    if attempts == 2 then error("unavailable") end
  end
  local w = s:poster("First")
  for i = 1, 2 do
    s:advance(0.3)
    t.equal(w.item.captureState, "failed", "rejection " .. i)
    assert(w.retry:IsVisible() and w.retry:IsEnabled() and not p.active)
    w.retry:Click()
  end
  s:advance(0.3)
  s:event("SCREENSHOT_SUCCEEDED")
  t.equal(attempts, 3, "one call per attempt")
  assert(w.check:IsShown() and not p.active)
  s:assertHealthy()
end)

t.test("a synchronous completion cannot steal the next poster's deadline", function()
  local s, p = New(40402)
  s.env.Screenshot = function()
    s.screenshots = s.screenshots + 1
    if s.screenshots == 1 then s:event("SCREENSHOT_SUCCEEDED") end
  end
  local w = s:poster("First")
  s:poster("Second")
  s:advance(0.75)
  t.equal(s.screenshots, 2, "both requested")
  assert(not w.check:IsShown() and p.active)
  s:advance(9)
  t.equal(w.item.captureState, "failed", "second timeout belongs to second item")
  assert(w.retry:IsEnabled() and w.close:IsEnabled() and not p.active)
  s:assertHealthy()
end)

t.test("a brief interruption restarts the full render delay and a scope change cancels it", function()
  local s, p = New(16001)
  local w = s:poster("First")
  s:advance(0.2)
  Visible(s, w, false)
  Visible(s, w, true)
  s:advance(0.1)
  t.equal(s.screenshots, 0, "the old render delay cannot submit a screenshot")
  s:poster("Second")
  s.ruleset = "RP-PvP"
  s:event("PLAYER_ENTERING_WORLD")
  s:advance(1)
  t.equal(s.screenshots, 0, "scope change cancels both posters")
  assert(not p.active and not w.item and not w:IsShown() and #p.queue == 0)
  s:poster("Third")
  s:advance(0.3)
  s:event("SCREENSHOT_SUCCEEDED")
  t.equal(s.screenshots, 1, "new scope can capture normally")
  s:assertHealthy()
end)

t.test("a hidden waiting poster retires even when no second OnHide arrives", function()
  local s, p = New(16001)
  local w = s:poster("First")
  Visible(s, w, false)
  -- A frame under an invisible parent is already hidden.
  w:SetScript("OnHide", nil)
  s.ruleset = "Hardcore"
  s:event("PLAYER_ENTERING_WORLD")
  assert(not p.active and not w.item and #p.queue == 0)
  s.env.UIParent:Show()
  s:poster("Second")
  s:advance(0.3)
  t.equal(s.screenshots, 1, "stale waiting state does not block the new scope")
  s:event("SCREENSHOT_SUCCEEDED")
  s:assertHealthy()
end)

t.test("a sample retry can finish beside a real request with both timer APIs unavailable", function()
  local s, p = New(16001)
  local demo = s.ns.Bounty.Preview
  local w = s:poster("First")
  local timers = s.env.C_Timer
  s.env.C_Timer = nil
  s:command("bounty test proof")
  s:advance(0.4)
  assert(p.previewWin.check:IsShown() and not w.check:IsShown())
  demo.Capture("failed")
  p.previewWin.retry:Click()
  s:advance(0.7)
  assert(p.previewWin.check:IsShown() and not w.check:IsShown())
  s:command("bounty test stop")
  s.env.C_Timer = timers
  assert(p.active and not p.previewWin:IsShown())
  s:event("SCREENSHOT_SUCCEEDED")
  t.equal(s.screenshots, 1, "only the live request used Screenshot")
  assert(w.check:IsShown() and not p.active)
  s:assertHealthy()
end)

t.test("a screenshot already in progress cannot certify the next poster", function()
  local s, p = New(120100)
  s:event("SCREENSHOT_STARTED")
  local w = s:poster("First")
  s:advance(0.35)
  t.equal(s.screenshots, 0, "wait for the existing screenshot")
  s:event("SCREENSHOT_SUCCEEDED")
  assert(not w.check:IsShown() and p.active)
  t.equal(s.screenshots, 1, "request the poster only after the other screenshot")
  s:event("SCREENSHOT_STARTED")
  s:event("SCREENSHOT_SUCCEEDED")
  assert(w.check:IsShown() and not p.active)
  s:assertHealthy()
end)

t.test("overlapping saves without identifiers remain unconfirmed until a clean retry", function()
  local s, p = New(40402)
  local w = s:poster("First")
  s:advance(0.3)
  s:event("SCREENSHOT_STARTED")
  s:event("SCREENSHOT_STARTED")
  s:event("SCREENSHOT_SUCCEEDED")
  assert(not w.check:IsShown() and p.active, "wait for both results")
  s:event("SCREENSHOT_SUCCEEDED")
  assert(not w.check:IsShown() and not p.active and w.retry:IsEnabled())
  assert(w.captureStatus:GetText():find("not confirmed", 1, true))
  w.retry:Click()
  s:advance(0.3)
  s:event("SCREENSHOT_STARTED")
  s:event("SCREENSHOT_SUCCEEDED")
  assert(w.check:IsShown() and not p.active)
  s:assertHealthy()
end)

t.test("a missing completion for another screenshot cannot permanently block the queue", function()
  local s, p = New(16001)
  s:event("SCREENSHOT_STARTED")
  local w = s:poster("First")
  s:advance(9)
  assert(not p.active and not w.check:IsShown() and w.retry:IsEnabled())
  w.retry:Click()
  s:advance(0.3)
  s:event("SCREENSHOT_SUCCEEDED")
  t.equal(s.screenshots, 1, "stale start expired before retry")
  assert(w.check:IsShown() and not p.active)
  s:assertHealthy()
end)

t.test("closing a poster releases the wait without starting another capture", function()
  local s, p = New(16001)
  s:event("SCREENSHOT_STARTED")
  local w = s:poster("First")
  s:advance(0.3)
  w:Hide()
  s:event("SCREENSHOT_SUCCEEDED")
  t.equal(s.screenshots, 0, "closing released the request")
  assert(not p.active and not w.item)
  s:assertHealthy()
end)

t.finish("Bounty screenshots: " .. t.tests .. " scenarios")
