local _, ns = ...
local B, Kit, T = ns.Bounty, ns.Kit, ns.Theme
local M, Art = B.Pot, B.WantedArt

local function Place(text, value, x, y, width)
  text:ClearAllPoints(); text:SetPoint("TOPLEFT", x, -y); text:SetWidth(width)
  if value ~= nil then text:SetText(value) end
  text:SetHeight(0); text:SetHeight(math.ceil(text:GetStringHeight()) + 2)
  return text:GetHeight()
end

local function Layout(w)
  if not w.contract then return end
  local scale = math.max(1, ns.Core.FontScale())
  w:SetSize(math.min(720 + (scale - 1) * 180, UIParent:GetWidth() - 40), math.min(700 + (scale - 1) * 160, UIParent:GetHeight() - 40))
  local errorHeight = w.error:GetText() ~= "" and Place(w.error, nil, 24, 0, w:GetWidth() - 48) or 0
  w.error:ClearAllPoints(); w.error:SetPoint("BOTTOMLEFT", 24, 66); w.error:SetShown(errorHeight > 0)
  w.content:ClearAllPoints(); w.content:SetPoint("TOPLEFT", 20, -78)
  w.content:SetPoint("BOTTOMRIGHT", -12, 82 + errorHeight)
  local width = w:GetWidth() - 48
  w.content.body:SetWidth(width)
  local card, entered = w.targetCard, B.Terms.Gold(w.gold:GetText())
  local amount = w.editing and math.max(0, (entered or 0) - w.ownGold) or entered or 0
  local paperWidth = math.min(width, 512 * scale)
  Kit.Place(card, "TOPLEFT", w.content.body, "TOPLEFT", (width - paperWidth) / 2, 0)
  local pad, margin, span = Art.Sheet(card, paperWidth)
  for _, key in ipairs({ "status", "trackingLabel", "class", "rewardLabel", "killProgress", "note", "owner", "location", "detail", "rule" }) do card[key]:Hide() end
  local printWidth = math.floor(span * 0.36)
  local x, textWidth = pad + printWidth + 18, span - printWidth - 18
  local bottom = Art.Likeness(card, pad, margin + 6, printWidth) + 8
  bottom = bottom + Place(card.likeness, nil, pad, bottom, printWidth)
  Art.Heading(card, textWidth, true)
  local y = margin + Place(card.title, nil, x, margin, textWidth) + 4
  y = y + Place(card.name, nil, x, y, textWidth) + 10
  local column = (textWidth - 24) / 2
  local left = Place(w.currentLabel, ns.Locale:Get("shared.potview.current_pot.4cf7ef"), x, y, column)
  local right = Place(w.newLabel, ns.Locale:Get("shared.potview.with_your_gold.518e7d"), x + column + 24, y, column)
  y = y + math.max(left, right) + 4
  local old = Place(w.current, ns.Util.Gold(w.currentGold), x, y, column)
  card.reward:SetText(ns.Util.Gold(w.currentGold + amount))
  Art.Reward(card, column)
  local updated = Place(card.reward, nil, x + column + 24, y, column)
  y = y + math.max(old, updated) + 12
  y = y + Place(w.perKill, ns.Locale:Get("shared.potview.gold_per_approved_kill.80751f"), x, y, textWidth)
  card:SetHeight(math.max(y, bottom) + margin); card:Show()
  y = card:GetHeight() + 42
  y = B.Currency.Layout(w, width - 8, 4, y, scale) + 14
  local total = (w.ownGold + amount) * w.remaining
  local unit = ns.Locale:Get(w.remaining == 1 and "shared.termseditor.kill.fab24c" or "shared.termseditor.kills.e2a521")
  y = y + Place(w.commitment, ns.Locale:Format("shared.potview.your_reward_value2_per_kill_up_to.6a0f23", { value2 = ns.Util.Gold(w.ownGold + amount), value4 = ns.Util.Gold(total), w_remaining = w.remaining, value8 = ns.Util.Trim(unit) }), 4, y, width - 8) + 22
  y = y + Place(w.conditions, nil, 4, y, width - 8) + 14
  y = y + Place(w.terms, nil, 4, y, width - 8) + 10
  w.content.body:SetHeight(y); w.content:Refresh()
  w.add:SetSize(w.add.label:GetStringWidth() + 30, 32 * scale)
  w.cancel:SetSize(w.cancel.label:GetStringWidth() + 30, 32 * scale)
end

function M.Open(source, preview)
  if not source then return end
  local field = preview and "previewWin" or "win"
  if not M[field] then
    local w = Kit.Dialog((ns.FRAME_PREFIX or "Highground") .. "BountyAddGold" .. (preview and "Preview" or ""), {
      title = preview and ns.Locale:Get("shared.potview.preview_raise_the_reward.38c22b") or ns.Locale:Get("shared.potview.raise_the_reward.fdf4ec"), width = 720, height = 700, header = 64, alpha = 1, child = true,
      strata = "FULLSCREEN_DIALOG", accent = "gold" })
    M[field], w.preview = w, preview
    w.content = Kit.ScrollArea(w)
    w.targetCard = B.Wanted.Build(w.content.body)
    local card = w.targetCard
    card.potSummary = true
    w.summary = card.name
    w.currentLabel, w.newLabel = B.Wanted.Text(card, "caption", "posterMuted"), B.Wanted.Text(card, "caption", "posterStamp")
    w.current, w.perKill = B.Wanted.Text(card, "displayLarge", "posterMuted"), B.Wanted.Text(card, "bodySmall", "posterMuted")
    for _, text in ipairs({ w.currentLabel, w.newLabel, w.current, w.perKill }) do text:SetJustifyH("CENTER") end
    w.gold = ns.Localization.BindWidget(Kit.Input(w.content.body, 560, ns.Locale:Get("shared.potview.your_gold_to_add_per_approved_kill.aa25a6")), { caption = "shared.potview.your_gold_to_add_per_approved_kill.aa25a6" })
    B.Currency.Build(w, true)
    w.commitment, w.conditions, w.terms = T.Text(w.content.body, "body", "gold"), T.Text(w.content.body, "body", "text"), T.Text(w.content.body, "bodySmall", "textMuted")
    for _, text in ipairs({ w.commitment, w.conditions, w.terms }) do text:SetWordWrap(true); text:SetJustifyH("LEFT"); text:SetJustifyV("TOP") end
    w.error = T.Text(w, "body", "warning"); w.error:SetWordWrap(true); w.error:SetJustifyH("LEFT")
    w.cancel = ns.Localization.Bind(Kit.Button(w, ns.Locale:Get("highground.root.cancel.77dfd2"), 100, 32, { onClick = function() w:Hide() end }), "highground.root.cancel.77dfd2"); w.cancel:SetPoint("BOTTOMLEFT", 24, 24)
    w.add = ns.Localization.Bind(Kit.Button(w, ns.Locale:Get("shared.potview.accept_terms_add_gold.559dfb"), 300, 32, { tone = "gold", onClick = function()
      if preview then return B.Preview.AddGold(w) end
      local current = M.Source(w.sourceID)
      if not current or not M.SameContract(M.Contract(current), w.contract) then
        ns.Localization.Bind(w.error, "shared.potview.the_original_bounty_changed_reopen_the_reward.26c96c"); w:Layout(); return
      end
      if w.editing and current.gold ~= w.ownGold then
        ns.Localization.Bind(w.error, "shared.potview.your_reward_changed_while_this_editor_was.f8e2cc"); w:Layout(); return
      end
      local amount = B.Terms.Gold(w.gold:GetText())
      if w.editing then
        if not amount or amount < w.ownGold then ns.Localization.Bind(w.error, "shared.potview.an_active_reward_can_only_be_increased.52e348"); w:Layout(); return end
        if amount == w.ownGold then w:Hide(); return end
        amount = amount - w.ownGold
      end
      local b, err = M.Add(current, amount, true)
      if not b then w.error:SetText(err); w:Layout(); return end
      w:Hide(); B.Say(ns.Locale:Get("shared.potview.reward_updated_open_the_bounty_and_choose.d6ce81"))
    end }), "shared.potview.accept_terms_add_gold.559dfb"); w.add:SetPoint("BOTTOMRIGHT", -24, 24)
    w.Layout = Layout
    Kit.OnTextChange(w.gold, function() w.error:SetText(""); w:Layout() end)
    ns.Core.OnFontScaleChange(function() w:Layout() end)
  end
  local w = M[field]
  w.sample = preview and B.Preview.bounty or nil
  local pot = w.sample or M.Find(source.name)
  w.sourceID, w.contract = M.ID(source), M.Contract(source)
  local own = preview and B.Preview.state.addedContribution or not preview and M.Own(source.name)
  local progress = own or not preview and M.Source(w.contract.id) or source
  local approved = preview and (B.Preview.state.approved or 0)
    or math.max(progress.killsAwarded or B.Ledger.Progress(progress), M.DecisionProgress(w.contract.id))
  w.currentGold, w.ownGold, w.remaining = pot and pot.pledgedGold or source.gold, own and own.gold or 0, math.max(0, B.Terms.Count(w.contract) - approved)
  local display = B.Public.Copy(source); display.note = ""
  B.Wanted.Fill(w.targetCard, display, { preview = preview, width = 600, portraitLabel = source.previewPortraitLabel })
  local audience = ({ private = ns.Locale:Get("shared.potview.private_reward.90565d"), guild = ns.Locale:Get("shared.copy.guild_reward.0dd720"), community = B.Organizations.Label(source), global = ns.Locale:Get("shared.potview.shared_reward.79f41d") })[w.contract.audience]
  w.conditions:SetText(ns.Locale:Format("shared.potview.audience_reviewed_by_value3_expires_value5_value6.59559f", { audience = audience, value3 = ns.Core.DisplayName(w.contract.by), value5 = ns.Util.When(w.contract.expiresAt), value6 = (B.Terms.Methods(w.contract) ~= "" and (ns.Locale:Format("shared.details.preferred_finish_value2.0183f7", { value2 = B.Terms.Methods(w.contract) })) or ""), value7 = (w.contract.note ~= "" and ("\n" .. w.contract.note) or "") }))
  ns.Localization.Bind(w.terms, "shared.potview.adding_gold_accepts_the_original_poster_s.21d313")
  w.editing = not preview and own and (source.by == B.Me() or source.id and B.Public.Mine(source)) or false
  w:SetTitle(w.editing and ns.Locale:Get("shared.potview.edit_reward.0b6cfb") or preview and ns.Locale:Get("shared.potview.preview_add_gold.8b5ba2") or ns.Locale:Get("shared.potview.add_gold.543934"))
  w.gold.caption:SetText(w.editing and ns.Locale:Get("shared.potview.your_reward_gold_per_approved_kill.46a4ef") or ns.Locale:Get("shared.potview.gold_to_add_per_approved_kill.34abea"))
  w.add:SetText(w.editing and ns.Locale:Get("shared.potview.save_reward.a5ee83") or ns.Locale:Get("shared.potview.accept_terms_add_gold.559dfb"))
  if w.editing then
    w.terms:SetText(own.contract and ns.Locale:Get("shared.potview.your_contribution_follows_the_original_poster_s.782321")
      or ns.Locale:Get("shared.potview.you_review_hunters_claims_and_pay_approved.80efaf"))
  end
  w.gold:SetText(w.editing and tostring(w.ownGold) or ""); w.error:SetText(""); w:Layout(); w.content:Scroll(0)
  B.Widgets.ShowWindow(w); w.gold:SetFocus()
  return w
end

function M.Default(name)
  local own = M.Own(name)
  if own then return own end
  local pot = M.Find(name)
  local source
  for _, p in ipairs(pot and pot.contributions or {}) do
    if p.state ~= "pending" and (not source or (p.createdAt or p.potAt or p.at) < (source.createdAt or source.potAt or source.at)) then source = p end
  end
  return source
end

B.Listen("scope", function() if M.win then M.win:Hide() end end)
