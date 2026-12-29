-- Run from addons/Highground with luajit tests/window_hooks_test.lua.
local t = dofile("../../tools/harness.lua")("window hooks")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("replacing or clearing a script drops earlier hooks for that script", function()
  local s, calls = new("forever", {}), {}
  local f = s.env.CreateFrame("Frame", nil, s.env.UIParent)
  local function record(name)
    return function() calls[#calls + 1] = name end
  end
  f:HookScript("OnHide", record("stale"))
  f:HookScript("OnShow", record("show"))
  f:SetScript("OnHide", record("hide"))
  f:HookScript("OnHide", record("after"))
  f:Hide(); f:Show()
  f:SetScript("OnHide", nil)
  f:Hide(); f:Show()
  t.equal(table.concat(calls, ","), "hide,after,show,show", "only current callbacks")
  s:assertHealthy()
end)

t.test("a hook added during a click starts with the next click", function()
  local s, calls = new("cata", {}), 0
  local button = s.env.CreateFrame("Button", nil, s.env.UIParent)
  button:SetScript("OnClick", function(self)
    if self.installed then return end
    self.installed = self:HookScript("OnClick", function() calls = calls + 1 end)
  end)
  button:Click()
  t.equal(calls, 0, "an in-flight click keeps its own callbacks")
  button:Click()
  t.equal(calls, 1, "the next click uses the new hook once")
  s:assertHealthy()
end)

t.test("hooks are dispatched on events, clock steps and secure mouse phases", function()
  local s, calls = new("forever", {}), {}
  local f = s.env.CreateFrame("Frame", nil, s.env.UIParent)
  local function event(self, name, value)
    assert(self == f and name == "TEST_SCRIPT" and value == 12, "event arguments")
    calls[#calls + 1] = "event"
  end
  f:RegisterEvent("TEST_SCRIPT")
  assert(f:HookScript("OnEvent", event))
  f:HookScript("OnUpdate", function(self, elapsed)
    assert(self == f and elapsed > 0)
    calls[#calls + 1] = "step"
  end)
  s:event("TEST_SCRIPT", 12)
  s:advance(0.05)
  f:SetScript("OnEvent", nil); f:SetScript("OnUpdate", nil)
  s:event("TEST_SCRIPT", 12)
  s:advance(0.05)
  local button = s.env.CreateFrame("Button", nil, s.env.UIParent, "SecureActionButtonTemplate")
  button:RegisterForClicks("AnyUp")
  button:HookScript("PreClick", function(self, key, down)
    assert(self == button and key == "LeftButton" and not down)
    calls[#calls + 1] = "before"
  end)
  button:HookScript("PostClick", function() calls[#calls + 1] = "after" end)
  s:click(button)
  t.equal(table.concat(calls, ","), "event,step,before,after", "hook-only scripts")
  s:assertHealthy()
end)

for _, client in ipairs({ "cata", "retail", "forever" }) do
  t.test(client .. " opening a tool keeps the active window and cleans up its effects", function()
    local s = new(client, {})
    local ns, K = s.ns, s.ns.Kit
    local board = ns.Bounty.Board.Build()
    local macros = ns.Macros.Window.Build()
    local reputation = ns.Reputation.Build()
    for _, win in ipairs({ macros, board, reputation, macros, reputation, board }) do
      win:Show()
      assert(win:IsVisible() and K.Windows.Active() == win, "direct Show selects the tool")
      for _, other in ipairs({ board, macros, reputation }) do
        assert(other:IsVisible() == (win == other), "only one primary tool")
      end
      s:advance(0.1)
      assert(win.sweep.light:IsShown(), "the entrance plays")
      win:Hide()
      assert(not win.sweep.light:IsShown() and not ns.Motion.IsPlaying(win.sweep), "the entrance stops")
    end
    s:assertHealthy()
  end)

  t.test(client .. " poster cleanup closes only the tooltip that belongs to it", function()
    local s = new(client, {})
    local B, tip = s.ns.Bounty, s.env.GameTooltip
    local b = assert(B.Add("Watcher", 10))
    B.Proof.Show(b, "observed killing blow")
    local w = B.Proof.win
    tip:Hide()
    s:runScript(w, "OnEnter")
    assert(tip:IsShown() and tip:GetOwner() == w)
    w:Hide()
    assert(not tip:IsShown() and not w.item, "the tooltip and the record are released")
    B.Proof.Show(assert(B.Add("Second", 10)), "observed killing blow")
    tip:SetOwner(s.env.UIParent, "ANCHOR_TOP"); tip:Show()
    w:Hide()
    assert(tip:IsShown() and not w.item, "no interference with another tooltip")
    s:assertHealthy()
  end)
end

t.finish("Window hooks: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
