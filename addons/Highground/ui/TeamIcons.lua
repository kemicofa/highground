local _, ns = ...
local Core, Kit, Theme = ns.Core, ns.Kit, ns.Theme

---------------------------------------------------------------------------
-- Team icons window (/hg icons): your automatic icon switches, then one
-- row per group member with their icon. The group leader clicks a row to
-- choose an icon in the picker (ui/TeamIconPicker.lua); everyone else sees
-- the icons and why they can't change them. The picker also opens at the
-- cursor from the Set team icon key and /hg icon. /hg icons test shows
-- sample teammates, two of them outside your group, whose icons and
-- switches stay in the window.
---------------------------------------------------------------------------
local W = { items = {}, units = {}, list = {}, sampleResolved = {} }
ns.TeamIcons = W
local ROW, GAP, BADGE, LIST_BOTTOM = 30, 4, 22, 76
local Picker = ns.TeamIconPicker
W.ROW, W.GAP, W.BADGE = ROW, GAP, BADGE

-- Sample teammates: two with the same icon show the second outline colour;
-- Thornik's spec is unknown, so he gets his class icon. Sylra and Vex are
-- outside your group, as strangers are in a battleground.
local function Samples()
  local marks = {}
  local list = {
    { key = "sample:Brann", name = "Brann", class = "WARRIOR", role = "tank", icon = "flag" },
    { key = "sample:Lunara", name = "Lunara", class = "PRIEST", role = "healer", icon = "healer" },
    { key = "sample:Mirra", name = "Mirra", class = "PALADIN", role = "healer", icon = "healer" },
    { key = "sample:Thornik", name = "Thornik", class = "SHAMAN" },
    { key = "sample:Kael", name = "Kael", class = "MAGE", role = "caster", icon = "squadA" },
    { key = "sample:Sylra", name = "Sylra", class = "DRUID", role = "caster", stranger = true },
    { key = "sample:Vex", name = "Vex", class = "ROGUE", role = "melee", stranger = true },
  }
  for _, item in ipairs(list) do
    if item.icon then Core.MarkTeamIcon(marks, item.key, item.icon) end
  end
  return list, marks
end

-- Automatic icon switches: the sample's own, or your settings.
local SWITCHES = { auto = "teamIconAuto", everyone = "teamIconStrangers", dungeons = "teamIconPvE" }
local function Switch(name)
  if W.sample then return W.sampleSwitches[name] end
  return Core.On(SWITCHES[name])
end

-- The hand marks and icons on show: the sample's or your group's.
local function HandMarks()
  if W.sample then return W.sampleMarks end
  return Core.TeamIconMarks()
end
function W.Icons()
  if not W.sample then return Core.TeamIconsResolved() end
  local auto, everyone = Switch("auto"), Switch("auto") and Switch("everyone")
  wipe(W.list)
  for i, item in ipairs(W.samples) do
    W.list[i] = { key = item.key, stranger = item.stranger,
      auto = auto and (everyone or not item.stranger) and (item.role or item.class) or nil }
  end
  return Core.ResolveTeamIcons(W.sampleResolved, W.sampleMarks, W.list)
end

-- Why the window can't change icons now, else nil. Samples always can.
function W.Lock()
  if W.sample then return end
  return Core.TeamIconLock()
end

-- Your group's members as rows: unit, key, name and class.
function W.Members(out, units)
  wipe(out)
  for _, unit in ipairs(Core.TeamUnits(units)) do
    local key = Core.CanonUnit(unit)
    local _, class = ns.Util.call(UnitClass, unit)
    if key then
      out[#out + 1] = { unit = unit, key = key, name = Core.DisplayName(Core.FullUnitName(unit)),
        class = Core.plain(class) and class or nil }
    end
  end
  return out
end

local function Items()
  if not W.sample then return W.Members(W.items, W.units) end
  wipe(W.items)
  for _, item in ipairs(W.samples) do W.items[#W.items + 1] = item end
  return W.items
end

local WHY = {
  unit = "highground.teamicons.hover_over_or_target_a_player_in.08365c",
}
function W.WhyText(why)
  return Core.TeamIconLockText(why) or ns.Locale:Get(WHY[why] or WHY.unit)
end

-- Open the picker for a row's teammate (or a sample) beside anchor, or at
-- the cursor; others: only the special icons (the quick panel). A choice is
-- saved and sent like /hg icon.
function W.OpenPicker(target, anchor, others)
  local current = W.Icons()[target.key]
  Picker.Open(target.name, current and not current.auto and current.icon or nil, function(icon)
    if target.sample then
      W.win.clear:Disarm()
      Core.MarkTeamIcon(W.sampleMarks, target.key, icon)
      W.Refresh()
    else
      local ok, why = Core.SetTeamIconFor(target.key, icon)
      if not ok then ns.Util.Say(W.WhyText(why)) end
    end
  end, anchor, others)
end

-- The player under the mouse, else your target.
function W.Hovered()
  return ns.Util.read(UnitExists, "mouseover") and ns.Util.read(UnitIsPlayer, "mouseover") and "mouseover" or "target"
end

-- The key binding and /hg icon without a name: the picker for the group
-- member under the mouse, else your target.
function W.PickHovered(say)
  return W.PickFor(W.Hovered(), say)
end

function W.PickFor(unit, say)
  say = say or ns.Util.Say
  local lock = Core.TeamIconLock()
  if lock then return say(Core.TeamIconLockText(lock)) end
  local key = Core.TeamIconMember(unit)
  if not key then return say(W.WhyText("unit")) end
  -- Keep the key even when the mouse or group order changes.
  W.OpenPicker({ key = key, name = Core.DisplayName(Core.FullUnitName(unit)) })
end

Highground_TeamIcon = function() W.PickHovered() end
ns.Localization.Define(_G, { BINDING_NAME_HIGHGROUND_TEAM_ICON = "highground.teamicons.set_the_team_icon_of_the_group.641459" })

-- Icons above teammates need friendly player nameplates. When the game
-- hides them, a line says so above a button that turns them on: the
-- same setting as Battlegrounds > Settings > Nameplates and
-- /hg nameplates friends on. Used by this window and the quick panel.
local PLATES = { text = "highground.teamicons.friendly_player_nameplates_are_off_so_icons.10ebf6",
  button = "highground.teamicons.show_friendly_nameplates.0a5088" }

function W.ShowFriendlyPlates()
  local on, why = ns.Nameplates.Set("friends", true)
  if on == nil then ns.Util.Say(why) end
end

-- A notice frame; place it by its left and right edges. Update() shows or
-- hides it and returns its height (0 when hidden).
function W.PlatesNotice(parent)
  local n = CreateFrame("Frame", nil, parent)
  n.text = Theme.Text(n, "body", "textMuted")
  n.text:SetPoint("TOPLEFT"); n.text:SetPoint("TOPRIGHT")
  n.text:SetJustifyH("LEFT"); n.text:SetWordWrap(true)
  ns.Localization.Bind(n.text, PLATES.text)
  n.button = Kit.Button(n, ns.Locale:Get(PLATES.button), 1, nil, { onClick = W.ShowFriendlyPlates })
  ns.Localization.Bind(n.button, PLATES.button)
  n.button:SetPoint("TOPLEFT", n.text, "BOTTOMLEFT", 0, -Theme.Space("xs"))
  n:Hide()
  function n.Update()
    local show = Core.TeamIconPlatesHidden()
    n:SetShown(show)
    if not show then return 0 end
    Kit.FitButton(n.button, 120)
    local height = math.ceil(n.text:GetStringHeight() + Theme.Space("xs") + n.button:GetHeight())
    n:SetHeight(height)
    return height
  end
  return n
end

-- Turn an automatic icon switch on or off from the window: the same
-- setting as Battlegrounds > Settings > Targets and
-- /hg icons auto|everyone|dungeons.
local function SetSwitch(name, on)
  if W.sample then
    W.sampleSwitches[name] = on
    return W.Refresh()
  end
  Core.SetFeature(SWITCHES[name], on)
end

-- A member row's badge, name and note. A leader's icon shows its name; an
-- automatic one says so, and whether its player is outside your group.
function W.PaintRow(row, item, icons)
  row.item = item
  local c = item.class and ns.Util.ClassColor(item.class)
  local name = item.name or "?"
  row:SetText(c and c.colorStr and ("|c" .. c.colorStr .. name .. "|r") or name)
  local icon = icons[item.key]
  if icon then
    Core.PaintTeamIcon(row.badge, icon.icon, icon.color)
    row.badge:Show()
    local label = Core.TeamIconName(icon.icon) or ""
    if icon.stranger then
      row.note:SetText(ns.Locale:Format("highground.teamicons.icon_automatic_outside_your_group.d7aac5", { icon = label }))
    elseif icon.auto then
      row.note:SetText(ns.Locale:Format("highground.teamicons.icon_automatic.107c7d", { icon = label }))
    else
      row.note:SetText(label)
    end
  else
    row.badge:Hide()
    row.note:SetText(ns.Locale:Get("highground.teamicons.no_icon.95553b"))
  end
end

-- A clickable member row with a badge on the left and a note on the right.
function W.MemberRow(body, height, badge, onClick)
  local row = Kit.Button(body, "", 200, height, { onClick = onClick })
  row.badge = Core.MakeTeamIcon(row, badge)
  row.badge:SetPoint("LEFT", Theme.Space("md"), 0)
  row.note = Theme.Text(row, "body", "textMuted")
  row.note:SetPoint("RIGHT", -Theme.Space("md"), 0); row.note:SetJustifyH("RIGHT")
  row.label:ClearAllPoints()
  row.label:SetPoint("LEFT", Theme.Space("md") * 2 + badge, 0)
  row.label:SetPoint("RIGHT", row.note, "LEFT", -Theme.Space("md"), 0)
  row.label:SetJustifyH("LEFT")
  return row
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local function Build()
  if W.win then return W.win end
  local w = ns.Localization.BindWidget(Kit.Dialog("HighgroundTeamIcons", { title = ns.Locale:Get("highground.teamicons.team_icons.c632c4"),
    sub = ns.Locale:Get("highground.teamicons.the_group_leader_gives_teammates_icons_so.4d972d"),
    width = 400, height = 500, savedKey = "teamIcons",
    onClose = function() W.sample = false; Picker.Hide() end }),
    { title = "highground.teamicons.team_icons.c632c4", sub = "highground.teamicons.the_group_leader_gives_teammates_icons_so.4d972d" })
  W.win = w
  w.auto = Kit.Toggle(w.content, ns.Locale:Get("shared.battlegrounds.automatic_role_icons.f2a622"), { width = 360,
    onChange = function(_, on) SetSwitch("auto", on) end })
  ns.Localization.Bind(w.auto.label, "shared.battlegrounds.automatic_role_icons.f2a622")
  w.auto:SetPoint("TOPLEFT")
  w.everyone = Kit.Toggle(w.content, ns.Locale:Get("shared.battlegrounds.icons_for_the_whole_battleground_team.1567ad"), { width = 340,
    onChange = function(_, on) SetSwitch("everyone", on) end })
  ns.Localization.Bind(w.everyone.label, "shared.battlegrounds.icons_for_the_whole_battleground_team.1567ad")
  w.everyone:SetPoint("TOPLEFT", w.auto, "BOTTOMLEFT", 20, 0)
  w.dungeons = Kit.Toggle(w.content, ns.Locale:Get("shared.battlegrounds.automatic_icons_in_dungeons_and_raids.1a0aac"), { width = 340,
    onChange = function(_, on) SetSwitch("dungeons", on) end })
  ns.Localization.Bind(w.dungeons.label, "shared.battlegrounds.automatic_icons_in_dungeons_and_raids.1a0aac")
  w.dungeons:SetPoint("TOPLEFT", w.everyone, "BOTTOMLEFT", 0, 0)
  w.area = Kit.ScrollArea(w.content)
  w.area:SetPoint("TOPLEFT", w.dungeons, "BOTTOMLEFT", -20, -Theme.Space("md")); w.area:SetPoint("BOTTOMRIGHT", 0, LIST_BOTTOM)
  w.list = Kit.VirtualList(w.area, { rowHeight = ROW, gap = GAP, inset = 2, max = 40,
    create = function(body)
      return W.MemberRow(body, ROW, BADGE, function(self)
        if self.item and not W.Lock() then
          W.OpenPicker({ key = self.item.key, name = self.item.name, sample = W.sample }, self)
        end
      end)
    end,
    render = function(row, item)
      W.PaintRow(row, item, W.Icons())
      if W.Lock() then row:Disable() else row:Enable() end
    end })
  w.empty = Theme.Text(w.content, "body", "textMuted")
  w.empty:SetPoint("TOPLEFT", w.area, "TOPLEFT", 0, -8); w.empty:SetPoint("RIGHT"); w.empty:SetJustifyH("LEFT"); w.empty:SetWordWrap(true)
  ns.Localization.Bind(w.empty, "highground.teamicons.no_group_members_yet_join_a_group.52df22")
  w.clear = Kit.ConfirmButton(w.content, { key = "highground.teamicons.clear_all_icons.8c2748" }, {
    width = 200, confirm = { key = "highground.teamicons.click_again_to_clear.074ed4" }, timeout = 4,
    subject = function()
      if W.sample then return W.sampleMarks end
      return Core.TeamIconState()
    end,
    onConfirm = function()
      if W.sample then
        wipe(W.sampleMarks); W.Refresh()
      else
        local ok, why = Core.ClearTeamIcons()
        if not ok then ns.Util.Say(W.WhyText(why)) end
      end
    end })
  w.clear:SetPoint("BOTTOMRIGHT")
  w.panel = Kit.Button(w.content, ns.Locale:Get("highground.teamicons.quick_panel.bec970"), 140, nil, { onClick = function() ns.TeamIconPanel.Toggle() end })
  ns.Localization.Bind(w.panel, "highground.teamicons.quick_panel.bec970")
  w.panel:SetPoint("BOTTOMLEFT")
  w.hint = Theme.Text(w.content, "body", "textMuted")
  w.hint:SetPoint("BOTTOMLEFT", 0, w.clear:GetHeight() + Theme.Space("md")); w.hint:SetPoint("RIGHT")
  w.hint:SetJustifyH("LEFT"); w.hint:SetWordWrap(true)
  w.plates = W.PlatesNotice(w.content)
  w.plates:SetPoint("BOTTOMLEFT", w.hint, "TOPLEFT", 0, Theme.Space("md"))
  w.plates:SetPoint("BOTTOMRIGHT", w.hint, "TOPRIGHT", 0, Theme.Space("md"))
  return w
end

function W.Refresh()
  local w = W.win
  if not (w and w:IsShown()) then return end
  local items = Items()
  w.empty:SetShown(#items == 0)
  local lock = W.Lock()
  if W.sample then
    ns.Localization.Bind(w.hint, "highground.teamicons.sample_teammates_icons_chosen_here_are_not.06e2be")
  elseif lock then
    w.hint:SetText(Core.TeamIconLockText(lock))
  else
    ns.Localization.Bind(w.hint, "highground.teamicons.click_a_teammate_to_choose_their_icon.aec23b")
  end
  -- The list ends above the nameplate notice while it shows.
  local plates = w.plates.Update()
  if plates ~= w.platesHeight then
    w.platesHeight = plates
    w.area:SetPoint("BOTTOMRIGHT", 0, plates > 0 and LIST_BOTTOM + plates + Theme.Space("md") or LIST_BOTTOM)
  end
  -- Your own switches: never locked.
  w.auto:SetChecked(Switch("auto"), true)
  w.everyone:SetChecked(Switch("everyone"), true)
  w.everyone:SetEnabled(Switch("auto"))
  w.dungeons:SetChecked(Switch("dungeons"), true)
  w.dungeons:SetEnabled(Switch("auto"))
  w.clear:IsArmed() -- retire a confirmation for an earlier assignment
  w.clear:SetEnabled(not lock and next(HandMarks()) ~= nil)
  w.list:SetItems(items)
  w.list:Render()
  if lock and not W.sample then Picker.Hide() end
end
Core.RefreshTeamIcons = W.Refresh

function W.Open(sample)
  local w = Build()
  W.sample = sample and true or false
  if W.sample then
    W.samples, W.sampleMarks = Samples()
    W.sampleSwitches = { auto = true, everyone = true, dungeons = false }
  end
  Kit.Windows.Show(w)
  W.Refresh()
end

function W.Close()
  if W.win then W.win:Hide() end
end

function W.IsSample() return W.sample == true and W.win ~= nil and W.win:IsShown() end
function W.PickerShown() return Picker.Shown() end

-- The game's options, its key binding and /hg nameplates also change
-- friendly nameplates.
ns.Util.Events({
  CVAR_UPDATE = function(_, name)
    if type(name) == "string" and name:lower():find("^nameplateshowfriend") then Core.RefreshTeamIcons() end
  end,
}, "team icons window", "battlegrounds")
