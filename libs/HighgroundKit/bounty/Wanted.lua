local _, ns = ...
local B, Core, Kit, T, U = ns.Bounty, ns.Core, ns.Kit, ns.Theme, ns.Util
local Wanted, views = {}, setmetatable({}, { __mode = "k" })
B.Wanted = Wanted
local R, Art = B.Portraits, B.WantedArt
Wanted.Matches = R.Matches
local function Fallback(w, class)
  if Kit.ClassIcon(w.fallback, class) then return end
  -- A recycled card may still be cropped to its previous class.
  w.fallback:SetTexCoord(0, 1, 0, 1)
  w.fallback:SetTexture(Core.BOUNTY_UNKNOWN)
  w.fallback:Show()
end
local function Likeness(w)
  return w.portraitLabel or (w.portraitKind == "native" and ns.Locale:Get("shared.wanted.last_seen.a358a8")
    or w.portraitKind == "race" and ns.Locale:Get("shared.wanted.race_portrait.3f8179") or ns.Locale:Get("shared.wanted.model_likeness.f86471"))
end

function Wanted.Portrait(w, unit)
  local b = w.posterBounty
  if not b then return end
  w.portraitRevision = R.revision
  local kind = R.Apply(w, b.name, unit, w.posterPreview)
  if not kind then return end
  w.hasPortrait, w.portraitUnit, w.portraitKind = true, unit, kind
  w.portrait:SetShown(kind ~= "modelFrame"); w.fallback:Hide()
  if w.portraitModel then w.portraitModel:SetShown(kind == "modelFrame") end
  w.likeness:SetText(Likeness(w))
end

-- A missing image may wait for game art. A shown likeness can only improve
-- through a visible unit, a newly saved likeness or a captured image.
local function Retry(w, name, unit)
  return w.portraitKind ~= "native" and (unit ~= nil or not w.hasPortrait
    or w.portraitRevision ~= R.revision or R.HasNative(w, name, w.posterPreview))
end

function Wanted.ClearPortrait(w)
  R.Release(w)
  w.hasPortrait, w.portraitUnit, w.posterClass, w.portraitKind = nil, nil, nil, nil
  w.modelDisplayID, w.portraitRevision = nil, nil
  w.portrait:Hide(); w.portrait:SetTexture(nil)
end

function Wanted.Observe(b, unit)
  for w in pairs(views) do
    if w:IsVisible() and w.posterBounty and B.Key(w.posterBounty.name) == B.Key(b.name) then
      if b.class then
        w.posterClass = b.class
        w.class:SetText(U.ClassName(b.class))
        if not w.hasPortrait then Fallback(w, b.class) end
      end
      if w.portraitKind ~= "native" then Wanted.Portrait(w, unit) end
    end
  end
end

local function Text(w, role, color)
  local fs = Kit.Paragraph(w, role, color or "posterInk", { nonSpaceWrap = true })
  fs:SetJustifyH("CENTER"); fs:SetShadowOffset(0, 0)
  return fs
end
Wanted.Text = Text

function Wanted.PopupWidth()
  return math.min(320 + math.max(0, Core.FontScale() - 1) * 160, UIParent:GetWidth() - 48)
end

-- The same paper, typography and portrait treatment in alerts and details.
-- This frame has no expiry, click handler or publishing action of its own.
function Wanted.Build(parent, name)
  local w = CreateFrame("Frame", name, parent)
  views[w] = true
  w:EnableMouse(false)
  Art.Build(w)
  w.popup = parent == UIParent
  local body = w
  w.status = Text(body, "heading", "posterStamp")
  w.trackingLabel = Text(body, "headingSmall", "posterStamp")
  w.title = Text(body, "posterTitle"); ns.Localization.Bind(w.title, "shared.marks.wanted.a5eefe")
  w.likeness = Text(body, "caption", "posterMuted")
  w.name, w.class = Text(body, "posterName"), Text(body, "body", "posterMuted")
  w.from = Text(body, "body", "posterMuted")
  w.rule = T.Fill(body, "ARTWORK", "posterEdge"); w.rule:SetHeight(1)
  w.rewardLabel, w.reward = Text(body, "heading", "posterMuted"), Text(body, "posterReward", "posterStamp")
  w.killProgress = Text(body, "bodySmall", "posterStamp")
  w.note, w.owner = Text(body, "body"), Text(body, "body", "posterMuted")
  w.location, w.detail = Text(body, "body", "posterMuted"), Text(body, "body", "posterMuted")
  w.facts, w.factRows = {}, {}
  if w.popup then Kit.Tooltip(w, function()
    if not w.thumbnail then return { w.name:GetText(), w.class:GetText(), w.likeness:GetText() } end
  end) end
  w:Hide()
  return w
end

-- The contract as label/value rows ({ { label, value }, ... }). Rows are
-- reused; values may hold several lines.
local function SetFacts(w, facts)
  w.facts = facts or {}
  for i, fact in ipairs(w.facts) do
    local row = w.factRows[i]
    if not row then
      row = { label = Text(w, "caption", "posterMuted"), value = Text(w, "body", "posterInk") }
      if row.value.SetSpacing then row.value:SetSpacing(2) end
      w.factRows[i] = row
    end
    row.label:SetText(ns.Text.Upper(fact[1])); row.value:SetText(fact[2])
  end
  for i = #w.facts + 1, #w.factRows do w.factRows[i].label:Hide(); w.factRows[i].value:Hide() end
end

-- Labels share a column as wide as the widest; values wrap beside them.
-- Narrow posters (or long labels) stack each label above its value.
-- Returns the y below the last row.
local function PlaceFacts(w, x, y, span, gap)
  local column = 0
  for i = 1, #w.facts do column = math.max(column, math.ceil(w.factRows[i].label:GetStringWidth())) end
  local stacked = column > span * 0.4
  local valueX, valueSpan = stacked and x or x + column + 14, stacked and span or span - column - 14
  for i = 1, #w.facts do
    local label, value = w.factRows[i].label, w.factRows[i].value
    label:Show(); label:ClearAllPoints(); label:SetPoint("TOPLEFT", x, -(stacked and y or y + 2))
    label:SetWidth(stacked and span or column); label:SetJustifyH("LEFT")
    label:SetHeight(0); label:SetHeight(math.ceil(label:GetStringHeight()) + 2)
    if stacked then y = y + label:GetHeight() end
    value:Show(); value:ClearAllPoints(); value:SetPoint("TOPLEFT", valueX, -y)
    value:SetWidth(valueSpan); value:SetJustifyH("LEFT")
    value:SetHeight(0); value:SetHeight(math.ceil(value:GetStringHeight()) + 2)
    y = y + math.max(value:GetHeight(), stacked and 0 or label:GetHeight()) + gap
  end
  return y
end

local function HideFacts(w)
  for _, row in ipairs(w.factRows) do row.label:Hide(); row.value:Hide() end
end

-- Details and alerts share the same upper half. Long terms scroll with
-- the details page. A contribution repeats the contract, never the face.
function Wanted.Layout(w, width)
  if w.thumbnail then return B.BoardRow.Layout(w, width) end
  if w.potSummary then return end -- PotView lays out the before/after amounts.
  width = width or Wanted.PopupWidth()
  local pad, margin, span = Art.Sheet(w, width)
  local scale = math.max(1, Core.FontScale())
  local function Arrange(tight, withoutPortrait)
    local gap = tight and 3 or 7
    local y = margin
    local function Place(fs, after, left, inset)
      if not fs or fs:GetText() == "" then if fs then fs:Hide() end; return end
      inset = inset or 0
      fs:Show()
      Kit.Place(fs, "TOPLEFT", w, "TOPLEFT", pad + inset, -y, span - 2 * inset, 0)
      fs:SetJustifyH(left and "LEFT" or "CENTER")
      fs:SetHeight(math.ceil(fs:GetStringHeight()) + 2)
      y = y + fs:GetHeight() + (after or gap)
    end
    for _, field in ipairs({ w.title, w.trackingLabel, w.portraitWell, w.likeness, w.name, w.class, w.from,
      w.rewardLabel, w.killProgress, w.note, w.owner, w.location, w.detail, w.rule }) do field:Hide() end
    HideFacts(w)
    if w.popup then
      T.SetRole(w.name, tight and "cardTitle" or "posterName")
      T.SetRole(w.status, tight and "caption" or "heading")
      T.SetRole(w.rewardLabel, tight and "caption" or "heading")
    end
    if not w.contribution then
      local inset = w.close and math.max(0, 36 - pad) or 0
      Art.Heading(w, span - 2 * inset, tight)
      Place(w.title, tight and 1 or 3, false, inset)
    end
    Place(w.status)
    Art.Rules(w.statusRules, w.status, span)
    if not w.contribution then
      if not withoutPortrait then
        local printWidth = math.min(span, tight and (w.captureStatus and 112 or 160) or w.fullPoster and 360 or 280)
        y = Art.Likeness(w, (width - printWidth) / 2, y, printWidth) + gap
      end
      Place(w.name, 2)
      if w.popup then Place(w.from)
      elseif w.posterClass then Place(w.class) end
      Place(w.rewardLabel, 1)
    end
    Art.Rules(w.rewardRules, w.rewardLabel, span)
    Art.Reward(w, span, tight)
    Place(w.reward, gap)
    if w.popup then
      if not tight then Place(w.trackingLabel, 4) end
      Place(w.location)
      if w.captureStatus then
        Place(w.captureStatus, gap, false, w.check:IsShown() and 20 or 0)
        Kit.Place(w.check, "RIGHT", w.captureStatus, "LEFT", -4, 0)
      end
    else
      Place(w.trackingLabel, 6)
      if not w.contribution and (#w.facts > 0 or w.note:GetText() ~= "" or w.detail:GetText() ~= "") then
        Kit.Place(w.rule, "TOPLEFT", w, "TOPLEFT", pad, -y, span, 1)
        w.rule:Show()
        y = y + 12
      end
      for _, fs in ipairs({ w.killProgress, w.note }) do Place(fs, 8, true) end
      if #w.facts > 0 then y = PlaceFacts(w, pad, y, span, 8) end
      for _, fs in ipairs({ w.owner, w.location, w.detail }) do Place(fs, 8, true) end
    end
    for _, key in ipairs({ "details", "addGold", "secondaryAction", "retry" }) do
      local button = w[key]
      if button and button:IsShown() then
        button.label:SetWidth(span - 16); button.label:SetWordWrap(true)
        button.label:SetJustifyH("CENTER")
        local height = math.max(28 * scale, button.label:GetStringHeight() + 10)
        Kit.Place(button, "TOPLEFT", w, "TOPLEFT", pad, -y, span, height)
        y = y + height + gap
      end
    end
    return y + margin - (w.progress and 0 or gap)
  end
  local height = Arrange(false)
  local limit = UIParent:GetHeight() - 48
  if w.popup and height > limit then
    height = Arrange(true)
    -- Long translated capture warnings can need three actions as well as
    -- the realm name. Give those reports more width before dropping art.
    if height > limit and w.captureStatus then
      width = math.min(560, UIParent:GetWidth() - 48)
      pad, margin, span = Art.Sheet(w, width)
      height = Arrange(true)
    end
    if height > limit then height = Arrange(true, true) end
  end
  w:SetHeight(math.max(height, w.minPosterHeight or 0))
end

function Wanted.Fill(w, b, opts)
  opts = opts or {}
  -- Retain a captured likeness across refreshes of this player's card;
  -- recycled cards must never keep the previous player's face.
  local changed = not w.posterBounty or B.Key(w.posterBounty.name) ~= B.Key(b.name)
    or w.posterScope ~= B.Scope.Key() or w.posterPreview ~= (opts.preview == true)
  if changed then Wanted.ClearPortrait(w) end
  w.posterScope = B.Scope.Key()
  w.posterBounty, w.portraitLabel, w.compact = b, opts.portraitLabel, opts.compact or not w.popup
  w.posterPreview = opts.preview == true
  local unit, saved = R.FindUnit(b.name, opts.unit), not opts.preview and R.Record(b.name)
  local _, class
  if unit then _, class = U.call(UnitClass, unit) end
  class = U.value(class) or b.class or w.posterClass or saved and saved.class ~= "" and saved.class or nil
  w.posterClass = class
  if not w.hasPortrait then
    Fallback(w, class)
    ns.Localization.Bind(w.likeness, "shared.wanted.portrait_unavailable.d9eef3")
  else w.likeness:SetText(Likeness(w)) end
  w.title:SetText(opts.title or ns.Locale:Get("shared.marks.wanted.a5eefe"))
  w.status:SetText(opts.status or ns.Locale:Get("shared.wanted.bounty.b0192b"))
  w.trackingLabel:SetText(opts.tracking or (not opts.preview and B.Matches.Label(b) or ""))
  w.name:SetText(Core.DisplayName(b.name)); w.class:SetText(U.ClassName(class) or ns.Locale:Get("shared.wanted.wanted_player.d538ff"))
  local reward = b.imported and b.pledgedGold or b.gold
  w.goldReward = reward > 0 and not b.suggestion
  if b.suggestion then
    -- Reports are leads, not posted rewards. Measure their count on the
    -- first layout too, including when a board row changes tabs.
    w.rewardLabel:SetText("")
    w.reward:SetText(ns.Locale:Format("shared.boardrow.b_total_reports.550c8a", { b_total = b.total }))
  else
    local label = b.mega and "shared.wanted.live_pot_per_approved_kill.3efd8d"
      or reward <= 0 and "shared.wanted.wanted_player.09d6c9"
      or B.Terms.Count(b) > 1 and "shared.wanted.gold_per_approved_kill.dac7cd" or "shared.wanted.reward.7d1859"
    ns.Localization.Bind(w.rewardLabel, label)
    w.reward:SetText(reward > 0 and U.Gold(reward) or ns.Locale:Get("shared.wanted.no_gold_reward.610f9e"))
  end
  w.killProgress:SetText(opts.progress or (not opts.preview and B.Terms.Progress(b) or ""))
  w.note:SetText(b.note or ""); w.owner:SetText(opts.owner or ""); w.from:SetText(opts.from or "")
  SetFacts(w, opts.facts)
  w.location:SetText(opts.location or ""); w.detail:SetText(opts.detail or (B.Terms.Custom(b) and B.Terms.Summary(b) or ""))
  if Retry(w, b.name, unit) then Wanted.Portrait(w, unit) end
  Wanted.Layout(w, opts.width)
end

U.Events({ UNIT_PORTRAIT_UPDATE = function(_, unit)
  for w in pairs(views) do
    if w:IsVisible() and w.posterBounty and R.Matches(unit, w.posterBounty.name) then
      R.Capture(w.posterBounty.name, unit, w.posterPreview, true)
      Wanted.Portrait(w, unit)
    end
  end
end }, "bounty portraits", "bounties")

B.Listen("portrait", function(name)
  for w in pairs(views) do
    if w:IsVisible() and w.posterBounty and B.Key(w.posterBounty.name) == B.Key(name) and w.portraitKind ~= "native" then
      Wanted.Portrait(w, R.FindUnit(name))
    end
  end
end)

-- A portrait can become ready after a page opens without another sighting.
-- Retry only missing images; captured faces cannot follow a reused token.
U.Every(0.5, function()
  for w in pairs(views) do
    local b = w.portraitKind ~= "native" and w.posterBounty
    if b and w:IsVisible() then
      local unit = R.FindUnit(b.name, w.portraitUnit)
      if Retry(w, b.name, unit) then Wanted.Portrait(w, unit) end
    end
  end
end, "bounty portraits", "bounties")
