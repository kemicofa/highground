local _, ns = ...
local B, Kit, T = ns.Bounty, ns.Kit, ns.Theme
local F, P = B.Form, B.Public
local LABELS = ns.Localization.Define({ ns.Locale:Get("macros.macros.target.61ad50"), ns.Locale:Get("shared.formsteps.reward.c7d765"), ns.Locale:Get("shared.formsteps.review.e29a79") }, { [1] = "macros.macros.target.61ad50", [2] = "shared.formsteps.reward.c7d765", [3] = "shared.formsteps.review.e29a79" })

function F.Step(w, step)
  for _, input in ipairs({ w.name, w.gold, w.duration, w.note, w.kills }) do input:ClearFocus() end
  w.step = math.max(1, math.min(3, step))
  w.error:SetText("")
  F.Refresh(w)
  w.fields:Scroll(0)
end

function F.ValidateStep(w, step)
  local name = P.Name(F.Name(w))
  if not name or not w.preview and B.IsMe(name) then
    return ns.Locale:Get("shared.formsteps.enter_another_player_s_name.669f81"), w.name
  end
  if w.formMode == "guild" and not w.preview and not B.Organizations.Member(w.organizationID) then
    return ns.Locale:Get("shared.formsteps.join_a_guild_or_community_choose_it.5c2fb2"), w.name
  end
  if step == 1 then
    if not w.preview and F.Changed(w, name) then return ns.Locale:Get("bounty.form.changed"), w.name end
    return
  end
  local gold = B.Terms.Gold(w.gold:GetText())
  if not gold or w.formMode == "public" and gold < 1 then
    return ns.Locale:Format("shared.formsteps.enter_a_whole_gold_amount_value2.ff320f", { value2 = (w.formMode == "public" and ns.Locale:Get("shared.formsteps.of_at_least_1g.ab8a96") or ns.Locale:Get("shared.formsteps.or_leave_it_blank_for_tracking.bf19e3")) }), w.gold
  end
  if w.formMode == "public" and not P.Duration(w.duration:GetText()) then
    return ns.Locale:Get("shared.formsteps.choose_an_expiry_from_5_minutes_to.ed2c89"), w.duration
  end
  local terms, err = B.Terms.Validate(B.TermsEditor.Count(w) or 0, B.TermsEditor.Read(w).killMethods)
  if not terms then w.customize = true; return err, w.kills end
  -- Keep the whole note or let the author shorten it before saving.
  local note = B.Clean(w.note:GetText())
  if #note > B.NOTE_MAX then
    return ns.Locale:Format("bounty.form.note_too_long", { max = B.NOTE_MAX, used = #note }), w.note
  end
  if w.preview then
    local wallet = B.Preview.Wallet()
    if wallet.required and gold * terms.killsRequired * 10000 > wallet.available then
      return ns.Locale:Get("shared.formsteps.not_enough_sample_gold_change_the_reward.790c8d"), w.gold
    end
  else
    local warning = P.FundingWarning(F.Budget(w, name, gold, terms.killsRequired))
    if warning and B.Gold.Required() then return warning, w.gold end
  end
end

function F.Advance(w)
  local err, field = F.ValidateStep(w, w.step)
  if err then
    F.Step(w, field == w.name and 1 or 2)
    w.error:SetText(err)
    if field:IsShown() then field:SetFocus() end
    return
  end
  if w.step == 1 then
    F.Step(w, 2)
    w.gold:SetFocus()
    w.gold:HighlightText()
  elseif w.step == 2 then F.Step(w, 3)
  else F.Save(w) end
end

-- Tab cycles the visible fields in reading order. Enter can reach the
-- review, but only the explicit final button commits a reward.
function F.Keyboard(w)
  local order = { w.gold, w.duration, w.kills, w.note }
  local function Tab(field)
    local direction = IsShiftKeyDown and IsShiftKeyDown() and -1 or 1
    for i, current in ipairs(order) do
      if current == field then
        for offset = 1, #order do
          local nextField = order[(i - 1 + direction * offset) % #order + 1]
          if nextField:IsVisible() then
            field:ClearFocus()
            nextField:SetFocus()
            return
          end
        end
      end
    end
  end
  for _, field in ipairs(order) do field:SetScript("OnTabPressed", Tab) end
  local function Advance(field)
    if not field:IsVisible() or w.step == 3 then return end
    field:ClearFocus()
    F.Advance(w)
  end
  w.name:SetScript("OnEnterPressed", Advance)
  w.gold:SetScript("OnEnterPressed", Advance)
  w.note:SetScript("OnEnterPressed", Advance)
end

-- Match the journal profile's hierarchy: accented identity, one stats strip,
-- then labelled details. These are read-only facts, not another set of controls.
local function ReviewText(parent, role, color, text)
  local fs = Kit.Paragraph(parent, role, color)
  fs:SetNonSpaceWrap(true); fs:SetText(text or "")
  return fs
end

local function BuildReview(w)
  local p = CreateFrame("Frame", nil, w.fields.body)
  p.hero = Kit.Hero(p, "gold")
  p.strip = p.hero.strip
  p.audienceLabel = ReviewText(p.hero, "caption", "textMuted", ns.Locale:Get("shared.formsteps.visible_to.61df8c"))
  p.audience = ReviewText(p.hero, "displayLarge", "gold")
  p.audienceHint = ReviewText(p.hero, "body", "textMuted")
  -- The commitment as labelled facts on one well.
  p.stats = CreateFrame("Frame", nil, p)
  T.Fill(p.stats, "BACKGROUND", "well"):SetAllPoints()
  p.metrics = {}
  for i, spec in ipairs({ { "shared.formsteps.kill_goal.2f11b5", "info" }, { "shared.formsteps.expires_in.0a49c3", "text" },
    { "shared.formsteps.max_reward.600f56", "gold" } }) do
    p.metrics[i] = Kit.KeyValue(p.stats, { role = "readout", tone = spec[2] })
    ns.Localization.Bind(p.metrics[i].label, spec[1])
  end
  p.conditionsLabel = ReviewText(p, "caption", "gold", ns.Locale:Get("shared.formsteps.hunt_conditions.63f1e4"))
  p.conditions = ReviewText(p, "bodyLarge", "text")
  p.nextRule = T.Fill(p, "ARTWORK", "border")
  p.nextLabel = ReviewText(p, "caption", "gold", ns.Locale:Get("shared.formsteps.what_happens_next.560c13"))
  w.terms:SetParent(p)
  return p
end

local function ReviewDetails(w, width, terms, gold, count)
  local p, pad = w.review, 14
  p:SetWidth(width)
  local shared, guild = w.formMode == "public", w.formMode == "guild"
  p.audience:SetText(shared and ns.Locale:Get("shared.board.shared_board.4b49e6") or guild and B.Organizations.Label(w.organizationID) or ns.Locale:Get("shared.boardmodel.only_me.7631b1"))
  p.audienceHint:SetText(shared and ns.Locale:Get("shared.formsteps.hunters_on_your_realm_and_faction.d14e82")
    or guild and ns.Locale:Get("shared.formsteps.members_of_your_organization.78701f") or ns.Locale:Get("shared.formsteps.private_tracking_and_alerts.564083"))
  p.metrics[1].value:SetText(tostring(count))
  p.metrics[2].value:SetText(w.duration:GetText()); p.metrics[2]:SetShown(shared)
  local budget = F.Budget(w, F.Name(w), gold, count)
  p.metrics[3].value:SetText(ns.Util.Gold(budget))
  local methods = B.Terms.Methods(terms)
  p.conditions:SetText(methods ~= "" and (ns.Locale:Format("shared.formsteps.preferred_finish_methods.ff9209", { methods = methods })) or ns.Locale:Get("shared.claimview.any_finish.36e00e"))
  local function Place(text, x, y, span)
    Kit.Place(text, "TOPLEFT", text:GetParent(), "TOPLEFT", x, -y, math.max(1, span), 0)
    text:SetHeight(math.ceil(text:GetStringHeight()) + 2)
    return text:GetHeight()
  end
  local inner, y = width - 2 * pad, pad
  y = y + Place(p.audienceLabel, pad, y, inner) + 6
  y = y + Place(p.audience, pad, y, inner) + 5
  y = y + Place(p.audienceHint, pad, y, inner) + pad
  Kit.Place(p.hero, "TOPLEFT", p, "TOPLEFT", 0, 0, width, y)
  local statsHeight = 12
  for _, metric in ipairs(p.metrics) do
    if metric:IsShown() then
      Kit.Place(metric, "TOPLEFT", p.stats, "TOPLEFT", pad, -statsHeight)
      statsHeight = statsHeight + metric:Layout(inner) + 8
    end
  end
  statsHeight = statsHeight + 4
  Kit.Place(p.stats, "TOPLEFT", p, "TOPLEFT", 0, -y, width, statsHeight)
  y = y + statsHeight + 20
  y = y + Place(p.conditionsLabel, pad, y, inner) + 7
  y = y + Place(p.conditions, pad, y, inner) + 18
  Kit.Place(p.nextRule, "TOPLEFT", p, "TOPLEFT", pad, -y, inner, 1)
  y = y + 16
  y = y + Place(p.nextLabel, pad, y, inner) + 8
  y = y + Place(w.terms, pad, y, inner) + pad
  p:SetHeight(y)
  return y
end

function F.BuildSteps(w)
  w.step = 1
  w.stepper = Kit.ProgressStepper(w, { steps = LABELS, tone = "gold", onSelect = function(_, index) F.Step(w, index) end })
  w.steps = w.stepper.buttons
  w.stepTitle = Kit.Paragraph(w.fields.body, "bodyLarge", "gold")
  w.stepTitle:SetNonSpaceWrap(true)
  w.reviewPoster = B.Wanted.Build(w.fields.body)
  w.review = BuildReview(w)
  w.previous = ns.Localization.Bind(Kit.Button(w, ns.Locale:Get("highground.coachview.back.b52b36"), 110, 32, { onClick = function() F.Step(w, w.step - 1) end }), "highground.coachview.back.b52b36")
  Kit.Tooltip(w.previous, function() return { ns.Locale:Get("shared.formsteps.previous_step.da5705"), ns.Locale:Get("shared.formsteps.keep_your_draft_and_go_back_one.9e95d4") } end)
end

function F.Review(w, width, y)
  local terms = B.TermsEditor.Read(w)
  local gold, count = B.Terms.Gold(w.gold:GetText()) or 0, terms.killsRequired or 1
  local draft = { name = P.Name(F.Name(w)) or F.Name(w), gold = gold, note = B.Clean(w.note:GetText()),
    killsRequired = count, killMethods = terms.killMethods }
  local poster, zoom = w.reviewPoster, 1
  local paperWidth = math.min(B.Wanted.PopupWidth(), width / zoom)
  poster:SetScale(zoom)
  B.Wanted.Fill(poster, draft, { width = paperWidth, compact = true, preview = true, status = ns.Locale:Get("shared.formsteps.draft_preview.4a11ab"),
    tracking = "", progress = "", detail = "" })
  local posterWidth, posterHeight = paperWidth * zoom, poster:GetHeight() * zoom
  local beside = width - posterWidth - 24 >= 200 * math.max(1, ns.Core.FontScale())
  local textX, textY = beside and posterWidth + 24 or 0, beside and y or y + posterHeight + 24
  local textWidth = beside and width - textX or width
  poster:ClearAllPoints(); poster:SetPoint("TOPLEFT", w.fields.body, "TOPLEFT", (beside and 0 or (width - posterWidth) / 2) / zoom, -y / zoom)
  Kit.Place(w.review, "TOPLEFT", w.fields.body, "TOPLEFT", textX, -textY)
  return math.max(y + posterHeight, textY + ReviewDetails(w, textWidth, terms, gold, count))
end

function F.Layout(w)
  if w.layingOut then return end
  w.layingOut = true
  local scale = math.max(1, ns.Core.FontScale())
  local extra, step = scale - 1, w.step or 1
  if not w.bountyPage then w:SetSize(math.min(640 + 180 * extra, UIParent:GetWidth() - 40), math.min(640 + 180 * extra, UIParent:GetHeight() - 40)) end
  local width = w:GetWidth() - 68
  w.fields.body:SetWidth(width)
  Kit.Place(w.stepper, "TOPLEFT", w, "TOPLEFT", 24, -78, w:GetWidth() - 48, w.stepper:GetHeight())
  w.stepper:SetCurrent(step)
  w.stepper:Layout()
  local function Show(controls, on)
    for _, control in ipairs(controls) do
      control:SetShown(on)
      if control.caption then control.caption:SetShown(on) end
      if control.captionIcon then control.captionIcon:SetShown(on) end
    end
  end
  Show({ w.name, w.target, w.audienceLabel, w.audienceHint }, step == 1)
  w.modeSelect:SetShown(step == 1)
  w.organization:SetShown(step == 1 and w.formMode == "guild" and not w.preview)
  Show({ w.gold, w.goldSummary, w.goldWarning, w.goldDetails, w.note, w.customizeButton, w.huntSummary, w.killBudget }, step == 2)
  Show(w.amounts, step == 2)
  Show({ w.expiry }, step == 2 and w.formMode == "public")
  Show({ w.duration }, step == 2 and w.formMode == "public" and w.durationChoice == "custom")
  Show({ w.kills, w.methodLabel, w.methodHint }, step == 2 and w.customize == true)
  for _, button in pairs(w.methodButtons) do button:SetShown(step == 2 and w.customize == true) end
  w.reviewPoster:SetShown(step == 3); w.review:SetShown(step == 3); w.terms:SetShown(step == 3)
  w.previous:SetShown(step > 1)
  w.previous:ClearAllPoints(); w.previous:SetPoint("BOTTOMLEFT", 24, 22)
  w.previous:SetSize(110 * scale, 32 * scale)
  w.cancel:SetShown(step == 1); w.cancel:SetText(w.preview and ns.Locale:Get("shared.form.return.24f096") or ns.Locale:Get("highground.root.cancel.77dfd2"))
  w.cancel:SetSize(Kit.LabelWidth(w.cancel, 94 * scale), 32 * scale)
  w.action:SetSize(math.max(180 * scale, w.action.label:GetStringWidth() + 28), 32 * scale)
  local stacked = F.LayoutQuick(w, scale)
  w.error:ClearAllPoints()
  w.error:SetPoint("BOTTOMLEFT", w, "BOTTOMLEFT", 24, 32 + 32 * scale + stacked)
  w.error:SetPoint("RIGHT", w, "RIGHT", -24, 0)
  w.error:SetHeight(44 * scale)
  w.fields:ClearAllPoints(); w.fields:SetPoint("TOPLEFT", w.stepper, "BOTTOMLEFT", 0, -20)
  w.fields:SetPoint("BOTTOMRIGHT", -24, 44 + 76 * scale + stacked)
  local y = 0
  local function Text(text, value, gap)
    text:ClearAllPoints(); text:SetPoint("TOPLEFT", 0, -y); text:SetWidth(width)
    if value then text:SetText(value) end
    text:SetHeight(0); text:SetHeight(math.ceil(text:GetStringHeight()) + 2)
    y = y + text:GetHeight() + (gap or 16)
  end
  w.fieldY = {}
  -- One width per pass: the game reflows an edit box's text, and reports a
  -- text change, whenever its width changes, even if a later write restores it.
  local function Input(input, inputWidth)
    y = y + 24 * scale
    Kit.Place(input, "TOPLEFT", w.fields.body, "TOPLEFT", 0, -y, inputWidth or width, input:GetHeight())
    w.fieldY[input] = y
    y = y + input:GetHeight() + 16
  end
  w.stepTitle:SetShown(step < 3)
  if step == 1 then
    Text(w.stepTitle, ns.Locale:Get("shared.formsteps.choose_your_target.80b504"), 8)
  elseif step == 2 then
    local name = P.Name(F.Name(w))
    local audience = w.formMode == "guild" and not w.preview and B.Organizations.Label(w.organizationID)
      or w.modes[w.formMode].label:GetText()
    Text(w.stepTitle, name and ns.Core.DisplayName(name, true) .. "  ·  " .. audience
      or ns.Locale:Get("shared.formsteps.set_the_reward.cb2e12"), 6)
  end
  if step ~= 1 then F.LayoutTargets(w, width, scale, 0) end
  if step == 1 then
    local targetWidth = math.min(width * 0.48, Kit.LabelWidth(w.target, 142 * scale))
    Input(w.name, width - targetWidth - 12)
    Kit.Place(w.target, "TOPRIGHT", w.fields.body, "TOPRIGHT", 0, -w.fieldY[w.name], targetWidth, w.name:GetHeight())
    B.Widgets.FitIcon(w.target)
    y = F.LayoutTargets(w, width, scale, y)
    y = y + 12; Text(w.audienceLabel, ns.Locale:Get("shared.formsteps.who_can_see_this_bounty.618611"), 12)
    Kit.Place(w.modeSelect, "TOPLEFT", w.fields.body, "TOPLEFT", 0, -y)
    y = y + w.modeSelect:Layout(width) + 14
    for _, button in pairs(w.modes) do B.Widgets.FitIcon(button) end
    Text(w.audienceHint)
    if w.organization:IsShown() then w.organization:ClearAllPoints(); w.organization:SetPoint("TOPLEFT", 0, -y); w.organization:SetWidth(width); y = y + 44 * scale end
  elseif step == 2 then
    y = y + 24 * scale
    w.fieldY[w.gold] = y
    y = B.Currency.Layout(w, width, 0, y, scale) + 8
    Text(w.killBudget, nil, 10)
    local settings = math.min(width, Kit.LabelWidth(w.goldDetails, 154 * scale))
    local stacked = width - settings < 200 * scale
    Kit.Place(w.goldSummary, "TOPLEFT", w.fields.body, "TOPLEFT", 0, -y, stacked and width or width - settings - 16, 0)
    w.goldSummary:SetHeight(math.ceil(w.goldSummary:GetStringHeight()) + 2)
    local h = w.goldSummary:GetHeight()
    if stacked then y, h = y + h + 8, 0 end
    Kit.Place(w.goldDetails, "TOPLEFT", w.fields.body, "TOPLEFT", stacked and 0 or width - settings, -y, settings, 28 * scale)
    B.Widgets.FitIcon(w.goldDetails)
    y = y + math.max(h, w.goldDetails:GetHeight()) + 10
    if w.goldWarning:GetText() ~= "" then Text(w.goldWarning, nil, 10) else w.goldWarning:Hide() end
    if w.formMode == "public" then
      y = y + 24 * scale
      Kit.Place(w.expiry, "TOPLEFT", w.fields.body, "TOPLEFT", 0, -y)
      Kit.Place(w.expirySelect, "TOPLEFT", w.expiry, "TOPLEFT", 0, 0)
      local height = w.expirySelect:Layout(width)
      w.expiry:SetSize(width, height)
      y = y + height + 12
      if w.durationChoice == "custom" then Input(w.duration) end
    end
    y = B.TermsEditor.Layout(w, width, y, extra)
    Input(w.note)
  else
    y = F.Review(w, width, y)
  end
  w.fields.body:SetHeight(y + 8); w.fields:Refresh()
  w.layingOut = nil
end
