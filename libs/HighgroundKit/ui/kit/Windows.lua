local _, ns = ...
local Kit = ns.Kit

-- Shared across embedded kit copies. Every ordinary dialog is a route;
-- gameplay HUDs are not registered. The router owns nested return history.
local Windows = _G.HighgroundWindowCoordinator
if Windows then Kit.Windows = Windows; return end
Windows = { entries = {}, frames = {}, serial = 0, router = ns.Router.New({ limit = 100 }) }
_G.HighgroundWindowCoordinator = Windows
Kit.Windows = Windows

local function Root(frame)
  local root, parent = frame, frame:GetParent()
  while parent do
    if Windows.entries[parent] then root = parent end
    parent = parent.GetParent and parent:GetParent()
  end
  return root
end

local function Switching(run)
  local previous = Windows.switching
  Windows.switching = true
  local ok, err = pcall(run)
  Windows.switching = previous
  if not ok then error(err, 0) end
end

local function HideOthers(root)
  -- OnHide can expose a different root. It can also reopen the dialog
  -- we just hid. Bound the number of handoffs, including pairs of windows
  -- that reopen one another.
  local changed, remaining = true, Windows.serial
  while changed do
    changed = false
    for other in pairs(Windows.entries) do
      if other ~= root and Root(other) == other and other:IsVisible() then
        if remaining == 0 then return false end
        remaining = remaining - 1
        other:Hide()
        if other:IsVisible() and Root(other) == other then return false end
        changed = true
      end
    end
  end
  return true
end

local function Location(frame)
  return { name = Windows.entries[frame].route, params = { root = Windows.entries[Root(frame)].route } }
end

local function Present(to, _, action)
  local frame = Windows.frames[to.name]
  local root = Windows.frames[to.params.root] or frame
  if not frame or not root then return false, ns.Locale:Get("shared.windows.window_is_unavailable.fbe169") end
  local shown
  Switching(function()
    local rootEntry, leafEntry = Windows.entries[root], Windows.entries[frame]
    local prepare = leafEntry.prepare
    if prepare then
      leafEntry.prepare = nil
      if Windows.activeRoot ~= root and not HideOthers(root) then return end
      prepare()
    end
    local returning = not prepare and (action == "POP" or action == "REFRESH")
    if returning and not root:IsVisible() and rootEntry.resume then rootEntry.resume(root) else root:Show() end
    if frame ~= root and not frame:IsVisible() then
      if returning and leafEntry.resume then leafEntry.resume(frame) else frame:Show() end
    end
    -- Returning a borrowed page can reparent it during OnHide; recheck roots.
    shown = HideOthers(root)
  end)
  if not shown then return false, ns.Locale:Get("shared.windows.window_is_unavailable.fbe169") end
  Windows.active, Windows.activeRoot = frame, root
  return true
end

Windows.router:Register("closed", { enter = function()
  local closed
  Switching(function() closed = HideOthers(nil) end)
  if not closed then return false, ns.Locale:Get("shared.windows.window_is_unavailable.fbe169") end
  Windows.active, Windows.activeRoot = nil, nil
end })

local function Activate(frame, prepare)
  if Windows.switching or not prepare and not frame:IsVisible() then return end
  local root, entry, previous = Root(frame), Windows.entries[frame], Windows.active
  local opener = previous and Root(previous)
  local target, router = Location(frame), Windows.router
  if entry.prepare then return false, ns.Router._Failure("busy") end
  entry.prepare = prepare
  local ok, failure
  if root ~= frame then
    ok, failure = router:Replace(target) -- hosted pages occupy their owner's slot
  elseif opener and opener ~= root and (entry.child or Windows.entries[opener].host) then
    -- Children, and any tool opened from a host window, return to it.
    ok, failure = router:Navigate(target)
  elseif previous == frame then
    ok, failure = router:Navigate(target, { refresh = true })
  else
    ok, failure = router:Reset(target) -- a new primary tool abandons old editors
  end
  if entry.prepare then
    -- A guard refused or redirected. Let the host know its page did
    -- not mount without overriding a new destination.
    entry.prepare = nil
    if ok then return false, ns.Router._Failure("blocked", ns.Locale:Get("shared.windows.window_is_unavailable.fbe169")) end
    return false, failure
  end
  if not ok then
    if frame ~= previous then Switching(function() frame:Hide() end) end
    local current = router:Current()
    if previous and current then Present(current, nil, "REFRESH") end
  end
  return ok, failure
end

local function Closed(frame)
  if Windows.switching or frame:IsShown() then return end
  local active, root, router = Windows.active, Windows.activeRoot, Windows.router
  if not active or (active ~= frame and root ~= frame) then return end
  if active == frame and root ~= frame then
    local parent = frame:GetParent()
    while parent do
      if Windows.entries[parent] and parent:IsVisible() then return Activate(parent) end
      parent = parent.GetParent and parent:GetParent()
    end
  end
  local ok
  -- Only children and tools opened from a host add history.
  if router:CanGo(-1) then
    Windows.restoring = true
    ok = router:Back()
    Windows.restoring = nil
    if ok then router:TrimForward() end
  else
    ok = router:Reset("closed")
  end
  if not ok then Present(router:Current(), nil, "REFRESH") end
end

function Windows.Register(frame, opts)
  if Windows.entries[frame] then return end
  opts = opts or {}
  Windows.serial = Windows.serial + 1
  local name = "window:" .. Windows.serial
  Windows.entries[frame] = { route = name, child = opts.child, host = opts.host, resume = opts.onResume }
  Windows.frames[name] = frame
  Windows.router:Register(name, { enter = Present, beforeEnter = opts.beforeEnter, beforeLeave = opts.beforeLeave,
    meta = { label = opts.title or (frame.GetName and frame:GetName()) or name } })
  frame:HookScript("OnShow", function(self) Activate(self) end)
  frame:HookScript("OnHide", Closed)
end

function Windows.SetResume(frame, resume) Windows.entries[frame].resume = resume end

-- Legacy Show/Hide and Escape use the same routes as explicit window opens.
function Windows.Show(frame, prepare)
  local switching = Windows.switching
  -- A host lends its content area to the new page. Check dialog guards
  -- before changing parents, releasing the current page or showing it.
  if prepare and not switching and Windows.entries[frame].host then return Activate(frame, prepare) end
  Switching(function()
    if prepare then prepare() end
    local root = Root(frame)
    if root ~= frame then root:Show() end
    frame:Show()
  end)
  if not switching then return Activate(frame) end
end

-- Retiring a hidden editor removes it from the return history. Its review
-- then goes straight to the original owner, preserving that owner's draft.
function Windows.Close(frame)
  local entry = Windows.entries[frame]
  if entry and not frame:IsShown() then Windows.router:Forget(entry.route) end
  frame:Hide()
end

-- A ruleset/account change must discard return paths into the old data.
function Windows.Forget(frame)
  local entry, router = Windows.entries[frame], Windows.router
  if not entry then return end
  local current = router:Current()
  if current and (current.name == entry.route or current.params.root == entry.route) then
    return router:Reset("closed")
  end
  return router:Forget(entry.route)
end

function Windows.Active() return Windows.active end
