local test, new, equal = ...

-- Quick ways to give team icons: the panel offered when you lead a new group
-- (ui/TeamIconPanel.lua) and the Team icon entry in right-click menus
-- (ui/TeamIconMenu.lua).

-- Retail menus, collected per tag as the game would call them.
local function menus(s)
  s.menus = {}
  s.env.Menu = { ModifyMenu = function(tag, callback)
    s.menus[tag] = s.menus[tag] or {}
    table.insert(s.menus[tag], callback)
  end }
end

local function node(text, run)
  local n = { text = text, run = run, children = {} }
  function n:CreateButton(label, fn)
    local child = node(label, fn)
    self.children[#self.children + 1] = child
    return child
  end
  function n:CreateDivider() self.children[#self.children + 1] = { divider = true, children = {} } end
  function n:CreateTitle() end
  return n
end

-- The Team icon entry of a unit's menu, or nil.
local function entry(sim, tag, unit)
  local root = node()
  for _, callback in ipairs(sim.menus[tag] or {}) do callback(nil, root, { unit = unit }) end
  for _, child in ipairs(root.children) do
    if child.text == "Team icon" then return child end
  end
end

local function find(n, text)
  for _, child in ipairs(n.children) do
    if child.text and child.text:find(text, 1, true) then return child end
  end
end

local function party(sim, leader)
  sim.members = 3
  sim.units.party1 = { name = "Brann", classID = 1, guid = "Player-1-01" }
  sim.units.party2 = { name = "Lunara", classID = 5, guid = "Player-1-02" }
  sim.env.IsInGroup = function(kind) return kind ~= sim.env.LE_PARTY_CATEGORY_INSTANCE end
  sim.env.UnitIsGroupLeader = function(unit) return unit == (leader or "player") end
end

test("Leading a new group offers the quick panel once; X, a battleground or leaving closes it", function()
  local sim = new("retail")
  local C, P = sim.ns.Core, sim.ns.TeamIconPanel
  party(sim)
  sim:event("GROUP_ROSTER_UPDATE")
  assert(P.Shown(), "the leader of a new group sees the panel")
  assert(P.frame.text:GetText():find("role icon automatically", 1, true), "it says unpicked teammates get their role icon")
  local rows, brann = {}, nil
  for _, row in ipairs(P.frame.list.rows) do if row:IsShown() then rows[#rows + 1] = row end end
  equal(#rows, 3, "one row per group member, you included")
  for _, row in ipairs(rows) do if row.item.unit == "party1" then brann = row end end
  assert(brann.note:GetText():find("automatic", 1, true), "a member without an icon shows their automatic one")
  brann:Click()
  local picker = sim.ns.TeamIconPicker.frame
  assert(picker:IsShown(), "a row opens the picker")
  local flag
  for _, b in ipairs(picker.buttons) do
    if b.icon == "tank" then assert(not b:IsShown(), "without role icons: those are automatic") end
    if b.icon == "flag" then flag = b end
  end
  assert(flag:IsShown(), "with the special icons")
  flag:Click()
  equal(C.TeamIconMarks()[C.CanonUnit("party1")].icon, "flag", "a click gives the icon")
  equal(brann.note:GetText(), "Flag carrier", "and the row shows it")
  P.frame.remove:Click()
  equal(next(C.TeamIconMarks()), nil, "Remove all clears your icons")
  P.frame.close:Click()
  assert(not P.Shown(), "X closes it")
  sim:event("GROUP_ROSTER_UPDATE")
  assert(not P.Shown(), "it stays closed for this group")

  sim:command("icons panel")
  assert(P.Shown(), "/hg icons panel brings it back")
  sim:command("icons panel")
  assert(not P.Shown(), "and hides it again")
  sim:command("icons")
  sim.ns.TeamIcons.win.panel:Click()
  assert(P.Shown(), "so does the window's Quick panel button")
  sim.ns.TeamIcons.Close()

  sim:join()
  assert(not P.Shown(), "entering a battleground closes it")
  sim:leave()
  sim.env.IsInGroup = function() return false end
  sim:event("GROUP_LEFT", 1)
  party(sim)
  sim:event("GROUP_ROSTER_UPDATE")
  assert(P.Shown(), "a new group offers it again")
  sim:assertHealthy()
end)

test("Members and players who turned it off never see the panel by itself", function()
  local sim = new("retail")
  local P = sim.ns.TeamIconPanel
  party(sim, "party1")
  sim:event("GROUP_ROSTER_UPDATE"); sim:event("PARTY_LEADER_CHANGED")
  assert(not P.Shown(), "not for a member")
  sim:command("icons panel")
  local row
  for _, r in ipairs(P.frame.list.rows) do if r:IsShown() then row = r end end
  assert(row and not row:IsEnabled(), "shown by hand, its rows are locked for a member")
  assert(not P.frame.remove:IsEnabled(), "and Remove all")
  assert(P.frame.status:GetText():find("leader", 1, true), "it says why")
  P.Hide()

  sim.env.HighgroundDB.teamIconPanel = false
  sim.env.UnitIsGroupLeader = function(unit) return unit == "player" end
  sim:event("PARTY_LEADER_CHANGED")
  assert(not P.Shown(), "the Quick panel switch keeps it away")
  sim.env.HighgroundDB.teamIconPanel = nil
  sim:event("PARTY_LEADER_CHANGED")
  assert(P.Shown(), "becoming leader offers it when the switch is on")
  sim:assertHealthy()
end)

test("Right-click a group member: Team icon sets roles at once, others in a submenu", function()
  local sim = new("retail", nil, menus)
  local C = sim.ns.Core
  party(sim)
  local menu = entry(sim, "MENU_UNIT_PARTY", "party1")
  assert(menu, "the leader's menu for a party member has Team icon")
  local tank = find(menu, "Tank")
  assert(tank and tank.text:find("|T", 1, true), "roles at the first level, with their icon")
  tank.run()
  equal(C.TeamIconMarks()[C.CanonUnit("party1")].icon, "tank", "a click sets it")
  local other = find(menu, "Other")
  assert(find(other, "Flag carrier") and #other.children == #C.TEAM_ICON_OTHERS, "the other icons in a submenu")
  equal(find(menu, "Class"), nil, "no class icons: those are only automatic")
  find(menu, "No icon").run()
  equal(C.TeamIconMarks()[C.CanonUnit("party1")].icon, "none", "No icon hides it")
  find(entry(sim, "MENU_UNIT_PARTY", "party1"), "Automatic").run()
  equal(C.TeamIconMarks()[C.CanonUnit("party1")], nil, "Automatic gives back the automatic icon")
  assert(entry(sim, "MENU_UNIT_SELF", "player"), "you can mark yourself")

  sim.units.stranger = { name = "Stranger", classID = 4 }
  equal(entry(sim, "MENU_UNIT_PLAYER", "stranger"), nil, "nothing for players outside the group")
  sim.env.UnitIsGroupLeader = function() return false end
  equal(entry(sim, "MENU_UNIT_PARTY", "party1"), nil, "nothing for a member")
  sim.env.UnitIsGroupLeader = function(unit) return unit == "player" end
  sim:join()
  equal(entry(sim, "MENU_UNIT_RAID_PLAYER", "party1"), nil, "nothing in a battleground, where it would break the menu")
  sim:assertHealthy()
end)
