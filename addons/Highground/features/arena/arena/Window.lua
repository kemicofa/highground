local _, ns = ...
local Timers = ns.Timers
ns.Arena = {}
local Arena = ns.Arena
local Core, Theme, Kit, Hud, Util = ns.Core, ns.Theme, ns.Kit, ns.Hud, ns.Util

---------------------------------------------------------------------------
-- Secure opponent rows bound to the arena unit tokens before combat.
---------------------------------------------------------------------------

Arena.MAX = 5
Arena.ROW_H = Timers.THEME.flags.row
Arena.seen = {} -- Opponent identity and last readable details by slot.
Arena.preview = false

function Arena.InArena()
  local _, kind = IsInInstance()
  return kind == "arena"
end

function Arena.Enabled()
  return Timers.DB() and Core.On("arena")
end

local Call, Plain = Util.call, Util.value

local function Size(query)
  local n = Util.read(query)
  return type(n) == "number" and n > 0 and n <= Arena.MAX and math.floor(n) or 0
end

function Arena.Count()
  if Arena.preview then return 3 end
  local n = Size(GetNumArenaOpponentSpecs)
  -- Without announced specs your own team's size is the bracket's, so every
  -- opponent has a row before combat locks them, even one revealed in combat.
  if n == 0 and Arena.InArena() then n = Size(GetNumGroupMembers) end
  n = math.max(n, Size(GetNumArenaOpponents))
  for i = 1, Arena.MAX do
    if Arena.seen[i] or Plain(Call(UnitExists, ns.UnitTokens.arena[i])) then n = math.max(n, i) end
  end
  return math.max(n, 2)
end

local function Sample(class, id, name, spec, hp)
  return ns.Localization.Define({ class = class, sampleSpec = id, hp = hp },
    { name = name, spec = spec })
end
local PREVIEW = {
  Sample("ROGUE", 261, "arena.sample.rogue", "arena.sample.spec.rogue", 0.72),
  Sample("MAGE", 64, "arena.sample.mage", "arena.sample.spec.mage", 0.31),
  Sample("PRIEST", 256, "arena.sample.priest", "arena.sample.spec.priest", 1),
}

local PREFIX = (ns.FRAME_PREFIX or "Highground") .. "Arena"

function Arena.Build()
  if Arena.win or InCombatLockdown() then return end
  Arena.win = Timers.MakeWindow(PREFIX .. "Frame", "ARENA", "arenaPoint",
    { "RIGHT", "RIGHT", -260, -140 }, true, true)
  if not Arena.win then return end
  Arena.rows = {}
  for i = 1, Arena.MAX do
    local r = Hud.UnitRow(Arena.win, PREFIX .. "Row" .. i, { height = Arena.ROW_H, unit = "arena" .. i,
      enemy = true, restore = true, briefTip = true, tip = function(self)
        local seen = (Arena.preview and PREVIEW or Arena.seen)[self.index]
        local lines = { { ns.Locale:Format("arena.window.opponent_self_index.b7b5b0", { self_index = self.index }), "info" } }
        local spec = Arena.SpecLabel(seen)
        if spec then lines[#lines + 1] = { spec, "textMuted" } end
        local activity = Arena.ActivityText and Arena.ActivityText(self.unit) or ""
        if activity ~= "" then lines[#lines + 1] = { activity, "text" } end
        if ns.CLIENT == "cata" then
          lines[#lines + 1] = { ns.Locale:Get("arena.window.dr_resets_and_interrupt_cooldowns_are_estimates.971249"), "textMuted", true }
        end
        local key = self.trinketKnown and "arena.window.trinket_client_reported_cooldown.c849f1"
          or "arena.window.trinket_timing_unavailable.f3a886"
        lines[#lines + 1] = { ns.Locale:Get(Arena.preview and "arena.sample.trinkets" or key), "textMuted", true }
        return seen and seen.name and Core.DisplayName(seen.name) or ns.Locale:Get("arena.window.opponent.45482c"), lines
      end })
    r.index = i
    r.bar = CreateFrame("StatusBar", nil, r)
    Core.StatusBar(r.bar); r.bar:SetMinMaxValues(0, 1); r.bar:EnableMouse(false)
    r.bar:SetPoint("TOPLEFT", 58, -26); r.bar:SetPoint("TOPRIGHT", -48, -26); r.bar:SetHeight(22)
    Theme.Fill(r.bar, "BACKGROUND", "bg"):SetAllPoints()
    r.healthBorder = Kit.Outline(r.bar, "border")
    r.edge = Theme.Fill(r, "OVERLAY", "text")
    r.edge:SetPoint("TOPLEFT")
    r.edge:SetPoint("BOTTOMLEFT")
    r.edge:SetWidth(Theme.Size("line"))
    r.focusEdge = Theme.Fill(r, "OVERLAY", "focus")
    r.focusEdge:SetPoint("TOPRIGHT", 0, -3); r.focusEdge:SetPoint("BOTTOMRIGHT", 0, 3)
    r.focusEdge:SetWidth(Theme.Size("underline"))
    r.icon:SetSize(44, 44)
    r.icon:SetPoint("TOPLEFT", 6, -6)
    r.name:SetPoint("TOPLEFT", 58, -4)
    r.name:SetPoint("TOPRIGHT", -64, -4)
    r.name:SetWordWrap(false)
    r.marks = Theme.Text(r, "code", "accent")
    r.marks:SetPoint("TOPRIGHT", -6, -7)
    r.right = Theme.Text(r.bar, "label", "text")
    r.right:SetPoint("RIGHT", -5, 0)
    r.healthTextBg = Theme.Fill(r.bar, "OVERLAY", "bg", 0.9)
    r.healthTextBg:SetPoint("TOPLEFT", r.right, "TOPLEFT", -3, 1)
    r.healthTextBg:SetPoint("BOTTOMRIGHT", r.right, "BOTTOMRIGHT", 3, -1)
    r.trinket = r:CreateTexture(nil, "OVERLAY")
    r.trinket:SetSize(32, 32)
    r.trinket:SetPoint("TOPRIGHT", -6, -27)
    r.trinket:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.trinket:SetTexture(Arena.TRINKET_ICON)
    r.trinketCD = CreateFrame("Cooldown", nil, r, "CooldownFrameTemplate")
    r.trinketCD:SetAllPoints(r.trinket)
    r.trinketCD:EnableMouse(false)
    -- A ready cooldown hides itself. Never force it back on during the
    -- row refresh: that restarts the native finish effect every 0.2 s.
    pcall(r.trinketCD.SetDrawBling, r.trinketCD, false)
    pcall(r.trinketCD.SetHideCountdownNumbers, r.trinketCD, false)
    r.trinketCD:Hide()
    r.trinketState = Theme.Text(r, "stat", "text")
    r.trinketState:SetPoint("CENTER", r.trinket, "CENTER")
    if Arena.BuildActivity then Arena.BuildActivity(r) end
    r:Hide()
    Arena.rows[i] = r
  end
  Arena.win.relayout = Arena.PlaceRows
  Arena.PlaceRows()
end

-- Rows under the header (its height follows the compact layout).
function Arena.PlaceRows()
  if not Arena.rows or InCombatLockdown() then return end
  local width, top, pad, gap = Timers.Geometry(Arena.win)
  Arena.win:SetWidth(math.max(320 + (math.max(1, Core.FontScale()) - 1) * 120, width))
  for i, r in ipairs(Arena.rows) do
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", pad, -top - (i - 1) * (Arena.RowHeight() + gap))
    r:SetPoint("TOPRIGHT", -pad, -top - (i - 1) * (Arena.RowHeight() + gap))
  end
  Arena.shownCount = nil -- window height follows
end

function Arena.RowHeight()
  local scale = math.max(1, Core.FontScale())
  local footer = ns.CLIENT == "cata" and 16 * scale or 0
  return 70 + (scale - 1) * 36 + footer
end

-- Rows and window size are protected: they change only out of combat.
function Arena.Layout(count)
  if InCombatLockdown() then return end
  local scale = Core.FontScale()
  if Arena.shownCount == count and Arena.layoutScale == scale then return end
  for i, r in ipairs(Arena.rows) do
    r:SetHeight(Arena.RowHeight())
    if Arena.LayoutActivity then Arena.LayoutActivity(r) end
    r:SetShown(i <= count)
  end
  Arena.PlaceRows()
  local _, top, pad, gap = Timers.Geometry(Arena.win)
  Arena.win:SetHeight(top + count * (Arena.RowHeight() + gap) - gap + pad)
  Arena.shownCount, Arena.layoutScale = count, scale
end

local function ClearSlot(r)
  Arena.seen[r.index], Arena.asked[r.index] = nil, nil
  r.trinketCD:Clear()
  r.trinket:SetTexture(Arena.TRINKET_ICON)
  r.trinketKnown, r.trinketUnit, r.trinketDirty, r.sampleEnd = nil, nil, nil, nil
  r.ccDirty = true
end

-- A token can change owners without a loading screen. Missing or restricted
-- details alone never identify a new opponent (in particular during stealth).
local function Remember(r, exists)
  local i, unit = r.index, r.unit
  local seen, specID = Arena.seen[i], Arena.SpecID(i)
  if not (exists or seen or specID) then return end
  seen = seen or {}
  if exists then
    local name, guid = Core.FullUnitName(unit), Util.read(UnitGUID, unit)
    if type(guid) ~= "string" or guid == "" then guid = nil end
    local _, class = Call(UnitClass, unit)
    class = Plain(class)
    local changed
    if guid and seen.guid then
      changed = guid ~= seen.guid
    else
      changed = (name and seen.name and name ~= seen.name and Core.Canon(name) ~= Core.Canon(seen.name))
        or (class and seen.class and class ~= seen.class)
    end
    if changed then
      ClearSlot(r)
      seen = {}
    end
    seen.guid, seen.class = guid or seen.guid, class or seen.class
    if name then seen.name = name end
  end
  if specID then Arena.RememberSpec(seen, specID) end
  if seen.name or seen.class or seen.guid or seen.spec then Arena.seen[i] = seen end
  return Arena.seen[i]
end

-- Target/focus label by [isTarget][isFocus], rebuilt when the language changes.
local MARKS = { [true] = {}, [false] = {} }
local function BuildMarks(marks)
  local tgt, foc = ns.Locale:Get("highground.render.tgt.e2afb7"), ns.Locale:Get("highground.render.foc.a6c566")
  marks[true][true], marks[true][false], marks[false][true], marks[false][false] = tgt .. " " .. foc, tgt, foc, ""
end
BuildMarks(MARKS)
if ns.Localization then ns.Localization.Watch(MARKS, BuildMarks) end

function Arena.UpdateRow(r)
  local unit = r.unit
  local exists, info, hp, dead
  if Arena.preview then
    info = PREVIEW[r.index]
    hp = info and info.hp
    exists = info ~= nil
  else
    exists = Util.read(UnitExists, unit)
    info = Remember(r, exists)
    if exists then dead = Util.read(UnitIsDeadOrGhost, unit) end
  end
  local class = info and info.class
  local cc = ns.Util.ClassColor(class)
  Hud.PaintEnemy(r.classBg, cc)
  local specIcon = Arena.SpecIcon(info)
  if specIcon then
    r.icon:SetTexture(specIcon)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.icon:Show()
  else
    Kit.ClassIcon(r.icon, class)
  end
  -- The display form only changes with the name: format it once.
  if info and info.name and info.displayFor ~= info.name then
    info.displayFor, info.display = info.name, Core.DisplayName(info.name)
  end
  r.name:SetText(info and info.name and info.display
    or ns.Locale:Format("arena.window.enemy_r_index.842d5d", { r_index = r.index }))
  Hud.PaintClass(r.name, cc)
  local live = not Arena.preview and exists and unit
  local drawn
  hp, drawn = Hud.Health(r.bar, live, dead, hp)
  Timers.BarColor(r.bar, cc and Core.BarColor(cc, nil, hp) or "textMuted", 1)
  Hud.HealthText(r.right, live, hp, drawn, dead, info and not exists and ns.Locale:Get("arena.window.unseen") or nil)
  local isTarget = not Arena.preview and exists and Plain(Call(UnitIsUnit, unit, "target"))
  local isFocus = not Arena.preview and exists and Plain(Call(UnitIsUnit, unit, "focus"))
  r.marks:SetText(MARKS[isTarget and true or false][isFocus and true or false])
  r.edge:SetShown(isTarget and true or false)
  r.focusEdge:SetShown(isFocus and true or false)
  Theme.Paint(r.marks, isTarget and "text" or "focus")
  r.trinket:SetShown((exists or info ~= nil) and true or false)
  Arena.RefreshTrinket(r, exists)
  r:SetAlpha((dead or not (exists or Arena.preview)) and 0.5 or 1)
  if Arena.UpdateActivity then Arena.UpdateActivity(r, exists) end
  if ns.Bounty then ns.Bounty.MarkRow(r, not Arena.preview and info and info.name or nil) end
end

-- The panel's refresh ticker runs only while it can show.
local function Live()
  return Arena.Enabled() and Arena.InArena() and not Arena.preview
end
local function Wanted()
  return Arena.preview or Live() or false
end

function Arena.Update()
  local want = Wanted()
  if Arena.sampleActive ~= Arena.preview or (Arena.wanted and not want) then Arena.Reset() end
  if want ~= Arena.wanted then
    Arena.wanted = want
    ns.PvPEvents.Refresh()
  end
  if not want then
    Timers.SecureHide(Arena.win)
    return
  end
  if not Arena.win then
    Arena.Build()
    if not Arena.win then return end
  end
  local count = Arena.Count()
  Arena.Layout(count)
  for i = 1, Arena.shownCount or 0 do Arena.UpdateRow(Arena.rows[i]) end
  Arena.win.title:SetText(ns.Locale:Get("highground.home.arena.28ee94"))
  Hud.SetInfo(Arena.win, Arena.preview and ns.Locale:Get("arena.window.preview.f1fbb2") or string.format("%dv%d", count, count))
  Timers.SecureShow(Arena.win)
end

Theme.OnChange(function()
  if Arena.rows and Wanted() then
    for i = 1, Arena.shownCount or 0 do Arena.UpdateRow(Arena.rows[i]) end
  end
end)
Core.OnFontScaleChange(function() Arena.Update() end)

function Arena.Reset()
  Arena.sampleActive = Arena.preview
  wipe(Arena.control)
  wipe(Arena.kicks)
  if Arena.rows then for _, r in ipairs(Arena.rows) do ClearSlot(r) end end
end

-- /hg arena test (/hga test): place the panel outside an arena.
function ns.ArenaPreview()
  if ns.Modules and not ns.Modules.Require("arena") then return false end
  if InCombatLockdown() then return nil end
  Arena.preview = not Arena.preview and not Arena.InArena()
  ns.PvPEvents.Refresh()
  Arena.Update()
  return Arena.preview
end

local function OnWorld(event)
  if event == "PLAYER_ENTERING_WORLD" then
    local kind = select(2, IsInInstance())
    if kind == "pvp" or kind == "arena" then Arena.preview = false end
    Arena.Reset()
  end
  Arena.Update()
end
Util.Events({ PLAYER_ENTERING_WORLD = OnWorld, ZONE_CHANGED_NEW_AREA = OnWorld, PLAYER_REGEN_ENABLED = OnWorld },
  "arena events", "arena")

local function OnEvent(event, unit, detail)
  if not Live() then return end
  if event == "ARENA_PREP_OPPONENT_SPECIALIZATIONS" then
    -- Solo Shuffle announces another round without a loading screen.
    Arena.Reset()
  elseif event == "ARENA_COOLDOWNS_UPDATE" then
    for i = 1, Arena.shownCount or 0 do Arena.rows[i].trinketDirty = true end
  elseif event == "ARENA_OPPONENT_UPDATE" or event == "ARENA_CROWD_CONTROL_SPELL_UPDATE" then
    local r = Arena.RowForUnit(unit)
    if event == "ARENA_CROWD_CONTROL_SPELL_UPDATE" then
      if not r or not r:IsShown() then return end
      r.trinketDirty = true
      Arena.UpdateRow(r)
      Arena.SetTrinketSpell(unit, detail)
      return
    elseif r then
      if Plain(detail) == "cleared" then ClearSlot(r) end
      r.ccDirty, r.trinketDirty = true, true
    end
  end
  Arena.Update()
end
local handlers = {}
for _, ev in ipairs({ "ARENA_OPPONENT_UPDATE", "ARENA_PREP_OPPONENT_SPECIALIZATIONS", "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED",
  "ARENA_COOLDOWNS_UPDATE", "ARENA_CROWD_CONTROL_SPELL_UPDATE" }) do
  handlers[ev] = OnEvent
end
ns.PvPEvents.Listen(handlers, "arena events", Live, "arena")
local function Update() Arena.Update() end
ns.PvPEvents.Every(0.2, Update, "arena", Wanted, "arena", Update)
