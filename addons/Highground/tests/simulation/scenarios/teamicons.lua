local test, new, equal = ...

-- Team icons (core/TeamIcons.lua, ui/TeamIconMarks.lua, ui/TeamIcons.lua):
-- the group leader gives teammates icons outside a match; everyone sees
-- them above nameplates and on raid frames, also in a battleground.

local function forever(s)
  s.env.GetBuildInfo = function() return "1.60.1", "70532", "Oct 22 2026", 16001 end
  s.env.loadstring_untainted = nil
  s.secureSnippets = false
end

-- Your party in the open world: you lead (unless leader = false), with a
-- warrior and a priest. The warrior has a nameplate and a raid frame.
local function party(sim, leader)
  sim.members = 3
  local units = {
    party1 = { name = "Brann", classID = 1, guid = "Player-1-01" },
    party2 = { name = "Lunara", classID = 5, guid = "Player-1-02" },
  }
  for token, unit in pairs(units) do sim.units[token] = unit end
  sim.env.IsInGroup = function() return true end
  sim.env.UnitIsGroupLeader = function(unit) return unit == "player" and leader ~= false end
  sim.units.nameplate5 = units.party1
  sim.plates.nameplate5 = sim.env.CreateFrame("Frame", nil, sim.env.UIParent)
  sim.units.nameplate6 = units.party2
  sim.plates.nameplate6 = sim.env.CreateFrame("Frame", nil, sim.env.UIParent)
  local frame = sim.env.CreateFrame("Button", "CompactPartyFrameMember2", sim.env.UIParent)
  frame.unit = "party1"
  frame:SetFrameStrata("LOW"); frame:SetFrameLevel(5)
  return units, frame
end

local function last(sim) return sim.messages[#sim.messages] or "" end

local function shown(pool)
  local list = {}
  for _, b in pairs(pool) do if b:IsShown() then list[#list + 1] = b end end
  return list
end

-- The shown badge above a nameplate.
local function badgeOn(C, plate)
  for _, b in ipairs(C.teamIconPlates) do if b:IsShown() and b.anchor == plate then return b end end
end

test("The group leader gives teammates icons; the same icon gets its own outline colour", function()
  local sim = new("retail", nil, forever)
  local C = sim.ns.Core
  local _, frame = party(sim)
  -- Badges find teammates' plates from their group tokens, without reading
  -- a nameplate's identity: WoW Forever keeps some of it secret.
  for _, name in ipairs({ "UnitIsFriend", "UnitIsPlayer" }) do
    local read = sim.env[name]
    sim.env[name] = function(a, b)
      if tostring(b or a):find("^nameplate") then return nil end
      return read(a, b)
    end
  end
  equal(C.TeamIconLock(), nil, "the leader of a group outside a match may change icons")
  assert(C.SetTeamIcon("party1", "flag"), "the warrior carries the flag")
  local plate = badgeOn(C, sim.plates.nameplate5)
  assert(plate, "a badge above the warrior's nameplate")
  equal(plate.icon.texture, C.TEAM_ICON_SHEET, "a symbol from the icon sheet")
  local framed = C.teamIconFrames.CompactPartyFrameMember2
  assert(framed and framed:IsShown() and framed.anchor == frame, "and on the warrior's party frame")
  equal(framed:GetFrameStrata(), "LOW", "in the frame's strata, so the world map covers it")
  assert(framed:GetFrameLevel() > 5, "above the frame")
  -- Without raid style the game pools its party frames under PartyFrame.
  local pool = sim.env.CreateFrame("Frame", "PartyFrame", sim.env.UIParent)
  local member = sim.env.CreateFrame("Button", nil, pool)
  member.unit, member.Portrait = "party1", member:CreateTexture()
  pool.MemberFrame1 = member
  sim:advance(1.1)
  local pooled = C.teamIconFrames["PartyFrame.MemberFrame1"]
  assert(pooled and pooled:IsShown() and pooled.anchor == member, "and on the game's party frame without raid style")
  equal(pooled:GetFrameStrata(), member:GetFrameStrata(), "in the party frame's strata")

  assert(C.SetTeamIcon("party2", "flag"), "a second flag icon")
  local marks = C.TeamIconMarks()
  equal(marks[C.CanonUnit("party1")].color, 1, "the first keeps the first colour")
  equal(marks[C.CanonUnit("party2")].color, 2, "the second gets the next")
  equal(badgeOn(C, sim.plates.nameplate6).ring.wbToken, "teamIcon2", "drawn in that colour")
  assert(C.SetTeamIcon("party2", "PRIEST"), "a class icon")
  equal(marks[C.CanonUnit("party2")].color, 1, "the only priest icon: the first colour again")
  assert(badgeOn(C, sim.plates.nameplate6).icon.texture ~= C.TEAM_ICON_SHEET, "class icons come from the game")
  frame.unit = "party2"; sim:advance(1.1)
  equal(C.teamIconFrames.CompactPartyFrameMember2.iconID, "PRIEST", "a frame moved to another member follows within a second")
  frame.unit = "party1"; sim:advance(1.1)

  equal(select(2, C.SetTeamIcon("party1", "nothing")), "icon", "an unknown icon is refused")
  sim.units.stranger = { name = "Stranger", classID = 4 }
  equal(select(2, C.SetTeamIcon("stranger", "tank")), "unit", "only group members get icons")
  assert(C.SetTeamIcon("party1", nil), "clearing")
  sim:advance(1.1)
  equal(#shown(C.teamIconPlates), 1, "the warrior's badge is gone")
  equal(#shown(C.teamIconFrames), 0, "from the frame too")
  sim:assertHealthy()
end)

test("Only the group leader, and never in a match; icons set before stay through the battleground", function()
  local sim = new("retail", nil, forever)
  local C = sim.ns.Core
  party(sim, false)
  equal(C.TeamIconLock(), "leader", "a member can't change icons")
  equal(select(2, C.SetTeamIcon("party1", "tank")), "leader", "and is told why")
  sim.env.UnitIsGroupLeader = function(unit) return unit == "player" end
  assert(C.SetTeamIcon("party1", "tank"), "the leader can")
  sim.chatLockdown = true
  equal(C.TeamIconLock(), "blocked", "not while the game blocks addon messages")
  sim.chatLockdown = false

  sim:join()
  equal(C.TeamIconLock(), "match", "not in a battleground")
  equal(select(2, C.SetTeamIcon("party1", "healer")), "match", "a change is refused")
  sim:advance(1.1)
  local badge = badgeOn(C, sim.plates.nameplate5)
  assert(badge, "the icon set before the match still shows")
  equal(badge.iconID, "tank", "unchanged")
  sim:event("GROUP_LEFT", 2)
  assert(next(C.TeamIconMarks()), "leaving the battleground's group keeps the icons")
  sim:leave()
  sim.env.IsInGroup = function() return false end
  sim:event("GROUP_LEFT", 1)
  equal(next(C.TeamIconMarks()), nil, "leaving your own group drops them")
  equal(C.TeamIconLock(), "group", "and outside a group nobody changes them")
  sim:assertHealthy()
end)

test("In a match a team icon replaces the green healer cross, in the cross's place", function()
  local sim = new("retail")
  local C = sim.ns.Core
  local units, frame = party(sim)
  units.party2.role = "HEALER"
  frame.unit = "party2"
  local plate = sim.plates.nameplate6
  local function cross(pool, anchor)
    for _, m in ipairs(pool) do if m:IsShown() and m.anchor == anchor then return m end end
  end
  local function at(f) local p = f.points[#f.points]; return p[1], p[2], p[3], p[4], p[5] end
  sim:join(); sim:advance(1.1)
  local mark = cross(C.healerMarks, plate)
  assert(mark, "a healer without an icon has the green cross")
  assert(cross(C.frameHealerMarks, frame), "on the raid frame too")
  local where = { at(mark) }

  -- The leader's icons, sent before the match.
  C.ReplaceTeamIcons(C.TeamKey("player"), nil, { [C.CanonUnit("party2")] = { icon = "squadA", color = 1, t = 0 } })
  sim:advance(0.3)
  local badge = badgeOn(C, plate)
  assert(badge, "the healer's icon shows")
  assert(not cross(C.healerMarks, plate), "instead of the green cross")
  local point, anchor, relative, x, y = at(badge)
  equal(point .. relative, where[1] .. where[3], "anchored like the cross")
  assert(anchor == plate and x == where[4] and y == where[5], "in the cross's place")
  assert(C.teamIconFrames.CompactPartyFrameMember2:IsShown(), "the frame shows the icon")
  assert(not cross(C.frameHealerMarks, frame), "without the frame's cross")

  -- A capture bar lifts the icon as it lifts the cross; the bars are frozen here.
  C.UpdateCaptureBars = function() end
  local bar = sim.env.CreateFrame("StatusBar", nil, sim.env.UIParent)
  bar.anchor = plate; bar:Show()
  table.insert(C.capPlates, bar)
  sim:advance(0.3)
  equal(select(5, at(badge)), 24, "over a capture bar it rises like the cross")
  bar:Hide(); sim:advance(0.3)
  equal(select(5, at(badge)), where[5], "and settles back")

  units.party2.dead = true; sim:advance(0.3)
  assert(not badgeOn(C, plate) and not cross(C.healerMarks, plate), "a dead teammate shows neither, like the cross")
  units.party2.dead = nil; sim:advance(0.3)
  assert(badgeOn(C, plate), "back once alive")

  sim.env.HighgroundDB.teamIconPlates = false; sim:advance(1.1)
  assert(not badgeOn(C, plate), "Team icons on nameplates off hides plate badges")
  assert(cross(C.healerMarks, plate), "and the cross returns")
  sim.env.HighgroundDB.teamIconPlates = nil
  sim.env.HighgroundDB.teamIcons = false; sim:advance(1.1)
  equal(#shown(C.teamIconPlates) + #shown(C.teamIconFrames), 0, "Team icons off hides them all")
  assert(cross(C.frameHealerMarks, frame), "the frame's cross returns too")
  sim:assertHealthy()
end)

test("/hg icon, the picker and the Team icons window set the same icons", function()
  local sim = new("retail", nil, forever)
  local C, W = sim.ns.Core, sim.ns.TeamIcons
  party(sim)
  sim:command("icon brann tank")
  equal(C.TeamIconMarks()[C.CanonUnit("party1")].icon, "tank", "by name and icon, any case")
  assert(last(sim):find("Brann now has the Tank team icon", 1, true), "and says so")
  sim:command("icon Brann clear")
  equal(C.TeamIconMarks()[C.CanonUnit("party1")], nil, "clear removes it")
  sim:command("icon Nobody tank")
  assert(last(sim):find("Nobody", 1, true), "an unknown name is reported")
  sim.units.target = sim.units.party2
  sim:command("icon healer")
  equal(C.TeamIconMarks()[C.CanonUnit("party2")].icon, "healer", "without a name: your target")

  sim.units.mouseover = sim.units.party1
  sim.env.Highground_TeamIcon()
  assert(W.PickerShown(), "the key opens the picker for the member under the mouse")
  local mage
  for _, b in ipairs(sim.ns.TeamIconPicker.frame.buttons) do if b.icon == "MAGE" then mage = b end end
  assert(mage, "class icons are offered")
  mage:Click()
  equal(C.TeamIconMarks()[C.CanonUnit("party1")].icon, "MAGE", "a click sets it")
  assert(not W.PickerShown(), "and closes the picker")

  sim:command("icons")
  assert(W.win:IsShown(), "the window opens")
  equal(#W.items, 3, "one row per group member, you included")
  local rows, brann = shown(W.win.list.rows)
  for _, row in ipairs(rows) do if row.item.unit == "party1" then brann = row end end
  assert(brann.badge:IsShown(), "a member's icon shows in their row")
  brann:Click()
  assert(W.PickerShown(), "a row opens the picker")
  sim.ns.TeamIconPicker.frame.none:Click()
  equal(C.TeamIconMarks()[C.CanonUnit("party1")], nil, "No icon clears it")
  assert(not brann.badge:IsShown(), "the open window follows")

  sim:command("icons clear")
  equal(next(C.TeamIconMarks()), nil, "/hg icons clear clears every icon")
  sim.env.UnitIsGroupLeader = function() return false end
  sim:event("PARTY_LEADER_CHANGED")
  assert(not brann:IsEnabled(), "rows lock for a member")
  assert(W.win.hint:GetText():find("leader", 1, true), "and say why")
  W.Close()
  sim:assertHealthy()
end)

test("/hg icons test shows sample teammates without saving their icons", function()
  local sim = new("retail", nil, forever)
  local W = sim.ns.TeamIcons
  sim:command("icons test")
  assert(W.IsSample(), "the sample opens without a group")
  equal(#W.items, 6, "six sample teammates")
  local rows = shown(W.win.list.rows)
  rows[6]:Click()
  sim.ns.TeamIconPicker.frame.buttons[1]:Click()
  assert(W.sampleMarks[rows[6].item.key], "a sample row takes an icon")
  equal(W.sampleMarks["sample:Thornik"].color, 2, "the second healer has the second colour")
  equal(next(sim.ns.Scope.Saved("teamIcons", "social").marks or {}), nil, "nothing is saved")
  sim:command("icons test")
  assert(not W.win:IsShown(), "running it again stops the sample")

  local H, O = sim.ns.Hub, sim.ns.Options
  H.Open("battlegrounds-previews")
  local button
  for _, b in ipairs(O.byKey["battlegrounds-previews"].previews) do if b.cmd == "icons test" then button = b end end
  assert(button, "the Previews page offers the sample")
  button:Click()
  assert(W.IsSample(), "Start opens it")
  W.Close()
  sim:assertHealthy()
end)

test("While the game hides friendly nameplates, the window and quick panel offer to show them", function()
  local sim = new("retail", nil, function(s) forever(s); dofile("../../tools/wowsim/geometry.lua")(s) end)
  local C, W, P = sim.ns.Core, sim.ns.TeamIcons, sim.ns.TeamIconPanel
  party(sim)
  assert(C.TeamIconPlatesHidden(), "the game hides friendly player nameplates by default")
  sim:command("icons")
  local notice = W.win.plates
  assert(notice:IsShown(), "the window says icons show only on frames")
  local function edge(f, side) local _, y = f:GetCenter(); return y + side * f:GetHeight() / 2 end
  assert(edge(W.win.area, -1) >= edge(notice, 1), "the list ends above the notice")
  assert(edge(notice, -1) >= edge(W.win.hint, 1), "which sits above the hint")
  sim.combat = true
  notice.button:Click()
  equal(sim.cvars.nameplateShowFriendlyPlayers, "0", "not in combat")
  assert(last(sim):find("combat", 1, true), "and says why")
  sim.combat = false
  notice.button:Click()
  equal(sim.cvars.nameplateShowFriendlyPlayers, "1", "the button turns friendly player nameplates on")
  assert(not notice:IsShown(), "and the notice goes")
  W.Close()

  sim:command("nameplates friends off")
  P.Show()
  assert(P.frame.plates:IsShown(), "the quick panel says so too")
  local tall = P.frame:GetHeight()
  sim:command("nameplates friends on")
  assert(not P.frame.plates:IsShown(), "/hg nameplates friends on hides it")
  assert(P.frame:GetHeight() < tall, "and the panel shrinks")
  sim:command("nameplates friends off")
  sim.env.HighgroundDB.teamIconPlates = false
  equal(C.TeamIconPlatesHidden(), false, "no notice while Team icons on nameplates is off")
  P.Hide()
  sim:assertHealthy()
end)
