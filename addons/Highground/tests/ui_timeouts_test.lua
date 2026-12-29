-- Run from addons/Highground with luajit tests/ui_timeouts_test.lua.
local t = dofile("../../tools/harness.lua")("timed controls")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("a refused timeout never leaves a destructive action armed", function()
  local s, deleted = new("retail", {}), 0
  local b = s.ns.Kit.ConfirmButton(s.env.UIParent, "Delete", {
    timeout = 5, onConfirm = function() deleted = deleted + 1 end,
  })
  s.env.C_Timer.After = function() return false end
  s.env.C_Timer.NewTimer = nil
  b:Click()
  assert(b:IsArmed(), "the first click asks for confirmation")
  s:advance(5.1)
  b:Click()
  t.equal(deleted, 0, "the late click must request fresh confirmation")
  assert(b:IsArmed())
  s:assertHealthy()
end)

local function action(s)
  local subject, completed = "one", {}
  local b = s.ns.Kit.ConfirmButton(s.env.UIParent, "Delete", {
    timeout = 5, subject = function() return subject end,
    onConfirm = function() completed[#completed + 1] = subject end,
  })
  return b, completed, function(value) subject = value end
end

local function input(s, value)
  local K = s.ns.Kit
  local field = K.Input(s.env.UIParent, 220, value)
  K.Dropdown.Attach(field, function(prefix)
    return prefix, { { text = value } }
  end)
  field:SetFocus()
  return field
end

local function fire(b, event, ...)
  if b.scripts[event] then b.scripts[event](b, ...) end
  for _, fn in ipairs(b.hooks[event] or {}) do fn(b, ...) end
end

t.test("moving a focused form respects visibility and keeps clients independent", function()
  local s, other = new("forever", {}), new("cata", {})
  local frame = s.env.CreateFrame
  local root = frame("Frame", nil, s.env.UIParent)
  local panel = frame("Frame", nil, root)
  local field, second = input(s, "Kick"), input(other, "Gouge")
  local lost = 0
  field:HookScript("OnEditFocusLost", function() lost = lost + 1 end)
  field:SetParent(panel)
  root:Hide()
  field:SetFocus()
  assert(not field:HasFocus() and not field.focusLine:IsShown(), "hidden form cannot keep focus")
  assert(second:HasFocus() and second.focusLine:IsShown(), "other client still editing")
  root:Show()
  assert(not field:HasFocus(), "reopening the form leaves the keyboard free")
  field:SetFocus()
  local hidden = frame("Frame", nil, s.env.UIParent)
  hidden:Hide()
  assert(field:HasFocus(), "an unrelated window has no effect")
  panel:SetParent(hidden)
  root:Hide()
  t.equal(lost, 2, "one blur per visible-to-hidden transition")
  s:advance(0.3)
  assert(not s.ns.Kit.Dropdown.IsShown() and other.ns.Kit.Dropdown.IsShown())
  s:assertHealthy(); other:assertHealthy()
end)

for _, client in ipairs({ "cata", "retail", "forever" }) do
  t.test(client .. " clearing team icons applies only to the assignments reviewed", function()
    local s = new(client, {})
    local C, W = s.ns.Core, s.ns.TeamIcons
    s.members = 2
    s.units.party1 = { name = "Brann", guid = "Player-1-01", classID = 1 }
    s.env.IsInGroup = function(kind) return kind ~= s.env.LE_PARTY_CATEGORY_INSTANCE end
    s.env.UnitIsGroupLeader = function(unit) return unit == "player" end
    s:event("GROUP_ROSTER_UPDATE")
    s:command("icon Brann flag"); s:command("icons")
    local clear = W.win.clear
    clear:Click(); assert(clear:IsArmed())
    s:command("icon Brann caller")
    assert(not clear:IsArmed(), "the leader updated an icon")
    clear:Click(); assert(clear:IsArmed())
    t.equal(C.TeamIconMarks()[C.CanonUnit("party1")].icon, "caller", "one click cannot clear the new icon")
    W.Open(true)
    assert(not clear:IsArmed(), "a live confirmation cannot carry into the sample")
    clear:Click(); assert(clear:IsArmed())
    W.Open(false)
    assert(not clear:IsArmed(), "a sample confirmation cannot clear live icons")
    clear:Click(); clear:Click()
    t.equal(next(C.TeamIconMarks()), nil, "the current assignments can still be cleared")
    W.Close()
    s:assertHealthy()
  end)

  t.test(client .. " a late timer never confirms on a stale click or resets a newer one", function()
    local s = new(client, {})
    local b, completed = action(s)
    local callbacks = {}
    local function capture(_, fn)
      callbacks[#callbacks + 1] = fn
      return { Cancel = function() end }
    end
    s.env.C_Timer.After, s.env.C_Timer.NewTimer = capture, capture
    b:Click()
    s.now = s.now + 5 -- a busy frame: the click arrives before timer dispatch
    b:Click()
    t.equal(#completed, 0, "expired before timer dispatch")
    callbacks[1]()
    assert(b:IsArmed(), "retired callback cannot cancel a later request")
    b:Click()
    t.equal(completed[1], "one", "new request may be confirmed")
    callbacks[2]()
    assert(not b:IsArmed())
    s:assertHealthy()
  end)

  t.test(client .. " no timer API still gives a confirmation a deadline", function()
    local s = new(client, {})
    local b, completed, subject = action(s)
    s.env.C_Timer = nil
    b:Click(); s:advance(5.2)
    assert(not b:IsArmed(), "fallback disarms without a click")
    b:Click(); subject(nil); b:Click()
    assert(not b:IsArmed(), "a missing subject cannot be armed")
    subject("two")
    b:Click(); b:Hide(); b:Show(); b:Click()
    t.equal(#completed, 0, "hiding disarmed the action")
    b:Disable(); b:Enable(); b:Click(); b:Click()
    t.equal(completed[1], "two", "two fresh clicks")
    s:assertHealthy()
  end)

  t.test(client .. " focus loss allows a row click without a native timer", function()
    local s = new(client, {})
    local D = s.ns.Kit.Dropdown
    local field = input(s, "Kick")
    s.env.C_Timer = nil
    field:ClearFocus()
    assert(D.IsShown(), "click may still land on the suggestion")
    D.Frame().rows[1]:Click()
    t.equal(field:GetText(), "Kick", "the row inserted the suggestion")
    field:SetFocus(); field:ClearFocus()
    s:advance(0.25)
    assert(not D.IsShown(), "a real blur dismisses it")
    s:assertHealthy()
  end)

  t.test(client .. " each focus loss gets its own full grace period", function()
    local s = new(client, {})
    local D = s.ns.Kit.Dropdown
    local field = input(s, "Kick")
    field:ClearFocus(); s:advance(0.15)
    field:SetFocus(); field:ClearFocus(); s:advance(0.1)
    assert(D.IsShown(), "first blur must not cut the second short")
    s:advance(0.15); assert(not D.IsShown())
    s.env.C_Timer.After = function() return false end
    s.env.C_Timer.NewTimer = nil
    field:SetFocus(); field:ClearFocus(); s:advance(0.25)
    assert(not D.IsShown(), "a rejected alarm cannot strand the menu")
    s:assertHealthy()
  end)

  t.test(client .. " keys from a previous field cannot select or dismiss someone else's menu", function()
    local s, chosen = new(client, {}), 0
    local K = s.ns.Kit
    local old = input(s, "Kick")
    local current = input(s, "Gouge")
    assert(current:HasFocus() and not old:HasFocus() and not old.wbFocused)
    fire(old, "OnEnterPressed")
    t.equal(current:GetText(), "", "no edit from another input")
    assert(K.Dropdown.IsShown())
    local menu = K.Button(s.env.UIParent, "Actions")
    K.Dropdown.Open(menu, { { text = "Remove" } }, function() chosen = chosen + 1 end)
    fire(current, "OnTabPressed")
    t.equal(chosen, 0, "Tab does not run an unrelated action")
    fire(current, "OnEscapePressed")
    assert(K.Dropdown.IsShown(), "a stale field cannot dismiss the menu")
    s:advance(0.3); assert(K.Dropdown.IsShown(), "an old delay cannot close this menu")
    K.Dropdown.Hide()
    s:assertHealthy()
  end)

  t.test(client .. " completion cannot overwrite a different edit or cursor position", function()
    local s = new(client, {})
    local D = s.ns.Kit.Dropdown
    local box = input(s, "Gouge")
    box:SetText("Go")
    box:SetCursorPosition(0)
    assert(not D.Accept(), "a stale position is retired")
    t.equal(box:GetText(), "Go", "no stale insertion")
    box:SetText("Go")
    box.wbColoring = true; box:SetText("Other"); box.wbColoring = nil
    assert(not D.Accept(), "a stale prefix is retired")
    t.equal(box:GetText(), "Other", "the new text is intact")
    s:assertHealthy()
  end)
end

t.finish("Timed controls: " .. t.tests .. " tests, " .. t.failures .. " failures")
