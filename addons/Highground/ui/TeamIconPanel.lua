local _, ns = ...
local Core, Kit, Theme = ns.Core, ns.Kit, ns.Theme

---------------------------------------------------------------------------
-- Team icons quick panel: when you lead a newly formed group, a small panel
-- lists its members so you can give each a special icon (Flag carrier,
-- Caller, Squad A and so on: the picker without role icons). Members you
-- don't pick get their role icon automatically (core/TeamIconRules.lua).
-- Remove all clears your icons. While the game hides friendly nameplates,
-- it also offers to show them, like the Team icons window. X closes it,
-- and so does entering a battleground or arena. It appears once per group
-- (Core.TeamIconOffered); /hg icons panel and the Team icons window's
-- Quick panel button bring it back. The "Quick panel when you lead a group"
-- switch stops it appearing.
---------------------------------------------------------------------------
local Panel = {}
ns.TeamIconPanel = Panel
local WIDTH, KEY, VISIBLE = 320, "teamIconPanel", 6
local f
local items, units = {}, {}

local function Build()
  if f then return f end
  local W = ns.TeamIcons
  f = CreateFrame("Frame", "HighgroundTeamIconPanel", UIParent, "BackdropTemplate")
  Panel.frame = f
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); Kit.SavePoint(KEY, self) end)
  Theme.Backdrop(f)
  f:Hide()
  local md, gap = Theme.Space("md"), Theme.Space("xs")
  f.close = Kit.Button(f, "X", Theme.Size("close"), Theme.Size("close"), { onClick = function() Panel.Hide() end })
  f.close:SetPoint("TOPRIGHT", -gap, -gap)
  Kit.Tooltip(f.close, function() return { ns.Locale:Get("highground.profilereview.close.bbfa77") } end)
  f.title = Theme.Text(f, "label", "text")
  f.title:SetPoint("TOPLEFT", md, -md); f.title:SetPoint("RIGHT", f.close, "LEFT", -gap, 0); f.title:SetJustifyH("LEFT")
  ns.Localization.Bind(f.title, "highground.teamicons.team_icons.c632c4")
  f.text = Theme.Text(f, "body", "textMuted")
  f.text:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -gap); f.text:SetPoint("RIGHT", -md, 0)
  f.text:SetJustifyH("LEFT"); f.text:SetWordWrap(true)
  ns.Localization.Bind(f.text, "highground.teamicons.give_teammates_a_special_icon_to_find.11fcbd")
  f.area = Kit.ScrollArea(f)
  f.area:SetPoint("TOPLEFT", f.text, "BOTTOMLEFT", 0, -md); f.area:SetPoint("RIGHT", -md, 0)
  f.list = Kit.VirtualList(f.area, { rowHeight = W.ROW, gap = W.GAP, inset = 2, max = 40,
    create = function(body)
      return W.MemberRow(body, W.ROW, W.BADGE, function(self)
        if self.item and not Core.TeamIconLock() then
          W.OpenPicker({ key = self.item.key, unit = self.item.unit, name = self.item.name }, self, true)
        end
      end)
    end,
    render = function(row, item)
      W.PaintRow(row, item, Core.TeamIconsResolved())
      if Core.TeamIconLock() then row:Disable() else row:Enable() end
    end })
  f.remove = Kit.Button(f, ns.Locale:Get("highground.teamicons.remove_all.4100ef"), 120, nil,
    { onClick = function()
      local ok, why = Core.ClearTeamIcons()
      if not ok then ns.Util.Say(W.WhyText(why)) end
    end })
  ns.Localization.Bind(f.remove, "highground.teamicons.remove_all.4100ef")
  f.remove:SetPoint("TOPLEFT", f.area, "BOTTOMLEFT", 0, -md)
  f.status = Theme.Text(f, "body", "textMuted")
  f.status:SetPoint("TOPLEFT", f.remove, "BOTTOMLEFT", 0, -gap); f.status:SetPoint("RIGHT", -md, 0)
  f.status:SetJustifyH("LEFT"); f.status:SetWordWrap(true)
  f.plates = W.PlatesNotice(f)
  f.plates:SetPoint("TOPLEFT", f.status, "BOTTOMLEFT", 0, -md)
  f.plates:SetPoint("TOPRIGHT", f.status, "BOTTOMRIGHT", 0, -md)
  f:SetWidth(WIDTH)
  Kit.PlaceWindow(f, KEY, { "TOP", "TOP", 0, -140 })
  return f
end

-- Rows follow the group and who may change icons; the line under them
-- says why you can't.
function Panel.Refresh()
  if not (f and f:IsShown()) then return end
  local W = ns.TeamIcons
  local lock = Core.TeamIconLock()
  W.Members(items, units)
  local shown = math.max(1, math.min(#items, VISIBLE))
  f.area:SetHeight(shown * (W.ROW + W.GAP))
  f.list:SetItems(items)
  f.list:Render()
  f.remove:SetEnabled(not lock and next(Core.TeamIconMarks()) ~= nil)
  f.status:SetText(lock and Core.TeamIconLockText(lock) or "")
  f.status:SetShown(lock ~= nil)
  if lock then ns.TeamIconPicker.Hide() end
  local md, gap = Theme.Space("md"), Theme.Space("xs")
  local plates = f.plates.Update()
  f:SetHeight(math.ceil(md * 2 + f.title:GetStringHeight() + gap + f.text:GetStringHeight() + md
    + f.area:GetHeight() + md + f.remove:GetHeight()
    + gap + (lock and f.status:GetStringHeight() or 0)
    + (plates > 0 and plates + md or 0)))
end

function Panel.Show()
  Build():Show()
  Panel.Refresh()
end
function Panel.Hide() if f then f:Hide() end end
function Panel.Shown() return f ~= nil and f:IsShown() end
function Panel.Toggle()
  if Panel.Shown() then Panel.Hide() else Panel.Show() end
  return Panel.Shown()
end

local function InMatch()
  local _, kind = ns.Util.call(IsInInstance)
  return kind == "pvp" or kind == "arena"
end

-- Once per group, when you lead it with someone else in it.
local function Offer()
  if not (Core.db and Core.On("teamIcons") and Core.On("teamIconPanel")) or Core.TeamIconOffered() then return end
  if Core.TeamIconLock() or (ns.Util.read(GetNumGroupMembers, LE_PARTY_CATEGORY_HOME) or 0) < 2 then return end
  Core.SetTeamIconOffered()
  Panel.Show()
end

local refreshWindow = Core.RefreshTeamIcons
Core.RefreshTeamIcons = function()
  if refreshWindow then refreshWindow() end
  Panel.Refresh()
end

ns.Util.Events({
  GROUP_ROSTER_UPDATE = Offer,
  PARTY_LEADER_CHANGED = Offer,
  GROUP_LEFT = function() Panel.Hide() end,
  PLAYER_ENTERING_WORLD = function() if InMatch() then Panel.Hide() end end,
}, "team icon panel", "battlegrounds")
