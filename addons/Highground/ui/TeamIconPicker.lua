local _, ns = ...
local Core, Kit, Theme = ns.Core, ns.Kit, ns.Theme

---------------------------------------------------------------------------
-- Team icon picker: role and other icons (the quick panel shows only the
-- others), then No icon, Automatic and Cancel. One at a time, beside a
-- Team icons row or at the cursor (ui/TeamIcons.lua). It only reports the
-- choice: an icon, "none" (no icon, not even an automatic one) or nil
-- (back to the automatic icon). Class icons are only automatic.
---------------------------------------------------------------------------
local Picker = {}
ns.TeamIconPicker = Picker
local COLUMNS, CELL, PAD = 8, 30, 4
local P

local function Choose(icon)
  local pick = P and P.onPick
  P:Hide()
  if pick then pick(icon) end
end

local function IconButton(parent)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(CELL, CELL)
  b.badge = Core.MakeTeamIcon(b, CELL)
  b.badge:SetAllPoints()
  b.badge:Show()
  b.selected = Core.TokenBorder(b, "accent")
  b.selected:Hide()
  local hover = Theme.Fill(b, "HIGHLIGHT", "white", 0.18)
  hover:SetAllPoints()
  b:SetScript("OnClick", function(self) Choose(self.icon) end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    Theme.TipLine(GameTooltip, Core.TeamIconName(self.icon) or "", "text")
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", GameTooltip_Hide)
  return b
end

local SECTIONS = {
  { title = "highground.teamicons.role.c3f104", icons = Core.TEAM_ICON_ROLES, role = true },
  { title = "highground.teamicons.other.6e6a6f", icons = Core.TEAM_ICON_OTHERS },
}

local function Button(key, width, onClick)
  local b = Kit.Button(P, ns.Locale:Get(key), width)
  ns.Localization.Bind(b, key)
  b:SetScript("OnClick", onClick)
  return b
end

local function Build()
  if P then return P end
  P = CreateFrame("Frame", "HighgroundTeamIconPicker", UIParent, "BackdropTemplate")
  Picker.frame = P
  P:SetFrameStrata("DIALOG")
  P:SetClampedToScreen(true)
  P:EnableMouse(true)
  Theme.Backdrop(P)
  P:Hide()
  table.insert(UISpecialFrames, "HighgroundTeamIconPicker")
  local inner = COLUMNS * (CELL + PAD) - PAD
  local md = Theme.Space("md")
  P.title = Theme.Text(P, "label", "text")
  P.title:SetPoint("TOPLEFT", md, -md)
  P.title:SetPoint("RIGHT", -md, 0)
  P.title:SetJustifyH("LEFT")
  P.buttons, P.sections = {}, {}
  for _, section in ipairs(SECTIONS) do
    local caption = Kit.Caption(P, ns.Locale:Get(section.title))
    Kit.OnLocale(caption, function(fs) fs:SetText(ns.Text.Upper(ns.Locale:Get(section.title))) end)
    local group = { caption = caption, buttons = {}, rows = math.ceil(#section.icons / COLUMNS), role = section.role }
    for _, icon in ipairs(section.icons) do
      local b = IconButton(P)
      b.icon = icon
      Core.PaintTeamIcon(b.badge, icon, 1)
      group.buttons[#group.buttons + 1] = b
      P.buttons[#P.buttons + 1] = b
    end
    P.sections[#P.sections + 1] = group
  end
  P.inner = inner
  local third = (inner - PAD * 2) / 3
  P.none = Button("highground.teamicons.no_icon.95553b", third, function() Choose("none") end)
  P.automatic = Button("highground.teamicons.automatic.ac9041", third, function() Choose(nil) end)
  P.automatic:SetPoint("LEFT", P.none, "RIGHT", PAD, 0)
  P.cancel = Button("highground.teamicons.cancel.77dfd2", third, function() P.onPick = nil; P:Hide() end)
  P.cancel:SetPoint("LEFT", P.automatic, "RIGHT", PAD, 0)
  P:SetScript("OnHide", function() P.onPick = nil end)
  return P
end

-- Lay out the sections on show: all, or the others alone.
local function Layout(p, others)
  local md = Theme.Space("md")
  local y = -md - 20
  for _, group in ipairs(p.sections) do
    local show = not (others and group.role)
    group.caption:SetShown(show)
    for _, b in ipairs(group.buttons) do b:SetShown(show) end
    if show then
      group.caption:ClearAllPoints()
      group.caption:SetPoint("TOPLEFT", md, y)
      y = y - 16
      for i, b in ipairs(group.buttons) do
        local col, row = (i - 1) % COLUMNS, math.floor((i - 1) / COLUMNS)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", md + col * (CELL + PAD), y - row * (CELL + PAD))
      end
      y = y - group.rows * (CELL + PAD) - Theme.Space("xs")
    end
  end
  p.none:ClearAllPoints()
  p.none:SetPoint("TOPLEFT", md, y - Theme.Space("xs"))
  p:SetSize(p.inner + md * 2, -y + Theme.Space("xs") + p.none:GetHeight() + md)
end

-- Open for a teammate: name, their current icon from the leader, and
-- onPick(choice). Beside anchor, or at the cursor without one. others:
-- only the special icons, for the quick panel.
function Picker.Open(name, current, onPick, anchor, others)
  local p = Build()
  p.onPick = onPick
  p.title:SetText(name or "")
  Layout(p, others)
  for _, b in ipairs(p.buttons) do b.selected:SetShown(current ~= nil and current == b.icon) end
  p:ClearAllPoints()
  if anchor then
    p:SetPoint("TOPLEFT", anchor, "TOPRIGHT", Theme.Space("sm"), 0)
  else
    local x, y = ns.Util.call(GetCursorPosition)
    local scale = UIParent:GetEffectiveScale()
    if type(x) == "number" and type(y) == "number" and scale > 0 then
      p:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale)
    else
      p:SetPoint("CENTER")
    end
  end
  p:Show()
end

function Picker.Shown() return P ~= nil and P:IsShown() end
function Picker.Hide() if P then P:Hide() end end
