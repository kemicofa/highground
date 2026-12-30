local _, ns = ...
local B, Kit, L = ns.Bounty, ns.Kit, ns.Locale
local F, P = B.Form, B.Public

-- Keys remain valid command durations. Only the labels reach the screen.
local choices = {
  { key = "2h", label = { key = "shared.form.2_hours.2046e4" } },
  { key = "24h", label = { key = "shared.form.24_hours.cb4780" } },
  { key = "3d", label = { key = "shared.form.3_days.09ad9d" } },
  { key = "7d", label = { key = "shared.form.7_days.0a8dd6" } },
  { key = "custom", label = { key = "shared.form.custom.081ae3" } },
}
local units = {
  { key = "days", label = "bounty.expiry.days", seconds = 86400 },
  { key = "hours", label = "bounty.expiry.hours", seconds = 3600 },
  { key = "minutes", label = "bounty.expiry.minutes", seconds = 60 },
}

-- Empty boxes mean zero. An empty total must never reach P.Duration as
-- nil or "", which would silently select the account default.
function F.ReadExpiry(w)
  local key = w.expirySelect:GetValue()
  if key ~= "custom" then return P.Duration(key) end
  local total, last = 0, w.days
  for _, unit in ipairs(units) do
    local field = w[unit.key]
    local text = field:GetText()
    if text ~= "" then
      if not text:match("^%d+$") then return nil, L:Get("bounty.expiry.whole"), field end
      local n = tonumber(text)
      last = field
      total = total + n * unit.seconds
      if total > P.MAX_DURATION then break end
    end
  end
  local seconds = P.Duration(total)
  if not seconds then return nil, L:Get("shared.formsteps.choose_an_expiry_from_5_minutes_to.ed2c89"), last end
  return seconds
end

-- Keep the raw fields even under a preset. Changing a selection, going
-- back or visiting settings must not consume a half-written custom value.
function F.CaptureExpiry(w)
  return { choice = w.expirySelect:GetValue(), days = w.days:GetText(),
    hours = w.hours:GetText(), minutes = w.minutes:GetText() }
end

function F.SetExpiry(w, saved, expiresAt)
  local key = saved and saved.choice
  local seconds = 0
  if not key then
    seconds = expiresAt and math.max(5, math.ceil((expiresAt - P.Now()) / 60)) * 60 or P.Duration()
    key = "custom"
    for _, choice in ipairs(choices) do
      if P.Duration(choice.key) == seconds then key, seconds = choice.key, 0; break end
    end
  end
  w.expirySelect:SetValue(key, true)
  for _, unit in ipairs(units) do
    local n = math.floor(seconds / unit.seconds)
    seconds = seconds % unit.seconds
    w[unit.key]:SetText(saved and saved[unit.key] or n > 0 and tostring(n) or "")
  end
end

function F.ReviewExpiry(w, metric, old, origin)
  metric:SetShown(w.formMode == "public")
  if not metric:IsShown() then return end
  local seconds = F.ReadExpiry(w)
  if not seconds then metric:Set(""); return end
  -- A shorter edit or an extension beyond the original lifetime is
  -- constrained by the existing offer. Show the actual deadline in that case.
  local now = P.Now()
  local expires = P.PostingExpiry(now, seconds, old, origin)
  if expires ~= now + seconds then
    metric:SetLabel(L:Get("bounty.fact.expires"))
    metric:Set(ns.Util.When(expires, now))
    return
  end
  metric:SetLabel(L:Get("shared.formsteps.expires_in.0a49c3"))
  local parts = {}
  for _, unit in ipairs(units) do
    local n = math.floor(seconds / unit.seconds)
    if n > 0 then parts[#parts + 1] = L:Plural(unit.label, n) end
    seconds = seconds % unit.seconds
  end
  metric:Set(L:List(parts))
end

function F.BuildExpiry(w, body)
  local group = CreateFrame("Frame", nil, body)
  w.expiry = group
  group.caption = ns.Theme.Text(group, "caption", "textMuted")
  group.caption:SetPoint("BOTTOMLEFT", group, "TOPLEFT", 1, 5)
  ns.Localization.Bind(group.caption, "shared.form.expires_after.6a5808")
  B.Widgets.CaptionIcon(group, "clock")
  w.expirySelect = Kit.Segmented(group, { choices = choices, onChange = function(_, key)
    w.error:SetText("")
    F.Layout(w)
    if key == "custom" then w.days:SetFocus(); w.days:HighlightText() end
  end })
  w.expirySelect:SetPoint("TOPLEFT")
  w.expiryButtons = w.expirySelect.byKey
  for _, choice in ipairs(choices) do
    Kit.Tooltip(w.expiryButtons[choice.key], function()
      return { Kit.Text(choice.label), L:Get("shared.form.other_posters_choose_their_own_expiry_editing.18a05e") }
    end)
  end
  w.expiryHint = Kit.Paragraph(body, "bodySmall", "textMuted")
  ns.Localization.Bind(w.expiryHint, "bounty.expiry.hint")
  for _, unit in ipairs(units) do
    local input = Kit.Input(body, 100, "", { placeholder = "0" })
    w[unit.key] = input
    ns.Localization.Bind(input.caption, unit.label)
    -- Do not truncate a paste like 200 to 20. Validate the entire number.
    if input.SetNumeric then input:SetNumeric(true) end
    Kit.Tooltip(input, function() return { L:Get(unit.label), L:Get("bounty.expiry.hint"),
      L:Get("shared.form.other_posters_choose_their_own_expiry_editing.18a05e") } end)
  end
  Kit.OnLocale(w.expirySelect, function() if w:IsVisible() then F.Layout(w) end end)
end

function F.LayoutExpiry(w, width, y, scale)
  local select = w.expirySelect
  local gap, widest, custom = 4, 0, 0
  for _, button in ipairs(select.buttons) do
    local label = button.label
    local needed = (label.GetUnboundedStringWidth and label:GetUnboundedStringWidth() or label:GetStringWidth()) + 16
    if button.key == "custom" then custom = needed else widest = math.max(widest, needed) end
  end
  -- “Custom” is much longer than the presets in some languages. Let it
  -- take the spare width before wrapping the whole control onto two rows.
  local count, height = #select.buttons - 1, 28 * scale
  custom = math.max(custom, (width - count * gap) / (count + 1))
  local preset = (width - custom) / count - gap
  if preset >= widest then
    for i, button in ipairs(select.buttons) do
      Kit.Place(button, "TOPLEFT", select, "TOPLEFT", (i - 1) * (preset + gap), 0, i > count and custom or preset, height)
    end
  else
    height = Kit.LayoutGrid(select.buttons, { width = width, minWidth = math.max(custom, widest), gap = gap, height = height })
  end
  select:SetSize(width, height)
  y = y + 24 * scale
  Kit.Place(w.expiry, "TOPLEFT", w.fields.body, "TOPLEFT", 0, -y, width, height)
  y = y + height + 12
  if select:GetValue() ~= "custom" then return y end
  local each = (width - 24) / 3
  y = y + 18 * scale
  for i, unit in ipairs(units) do
    local input = w[unit.key]
    Kit.Place(input, "TOPLEFT", w.fields.body, "TOPLEFT", (i - 1) * (each + 12), -y, each, 26 * scale)
    w.fieldY[input] = y
  end
  y = y + w.days:GetHeight() + 6
  Kit.Place(w.expiryHint, "TOPLEFT", w.fields.body, "TOPLEFT", 0, -y, width, 0)
  w.expiryHint:SetHeight(math.ceil(w.expiryHint:GetStringHeight()) + 2)
  w.expiryBottom = y + w.expiryHint:GetHeight() + 8
  return w.expiryBottom + 6
end
