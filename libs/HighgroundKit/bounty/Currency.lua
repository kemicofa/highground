local _, ns = ...
local B, Kit, Theme = ns.Bounty, ns.Kit, ns.Theme
local Currency = {}
local GOLD_PRESETS = { 10, 50, 100, 500 }
B.Currency = Currency

-- Rewards use whole gold. Leave the text editable so pasted grouping and
-- an optional g survive until validation. Never truncate an oversized bid.
function Currency.Decorate(field)
  field.coin = B.Widgets.Icon(field, "gold", "gold", 20)
  field.coin:SetPoint("RIGHT", -10, 0)
  if field.SetTextInsets then field:SetTextInsets(10, 36, 0, 0) end
end

local function Amount(button)
  local w = button.window
  if not button.increment then return button.amount end
  local entered = B.Terms.Gold(w.gold:GetText())
  if not entered then return end
  local own = w.ownGold or 0
  local nextValue = button.amount + (w.editing and math.max(own, entered) or entered)
  if nextValue + (w.editing and 0 or own) <= B.MAX_GOLD then return nextValue end
end

local function Choose(button)
  local value = Amount(button)
  if not value then return end
  local field = button.window.gold
  field:SetText(tostring(value))
  field:SetFocus()
  field:HighlightText()
end

function Currency.Build(w, increment)
  Currency.Decorate(w.gold)
  Theme.SetRole(w.gold, "number")
  w.amounts = {}
  for i, n in ipairs(GOLD_PRESETS) do
    local label = (increment and "+" or "") .. ns.Util.Gold(n)
    local button = Kit.Button(w.gold:GetParent(), label, 90, 32, { onClick = Choose })
    button.window, button.amount, button.increment = w, n, increment
    w.amounts[i] = button
  end
end

-- Keep short amounts and presets together. At large font sizes a second
-- row gives the editable number and all four buttons their full width.
function Currency.Layout(w, width, x, y, scale)
  local gap, height = 8, math.ceil(36 * scale)
  local stacked = width < 468 * scale
  local fieldWidth = stacked and width or math.max(184 * scale, math.floor(width * 0.34))
  local parent = w.gold:GetParent()
  Kit.Place(w.gold, "TOPLEFT", parent, "TOPLEFT", x, -y, fieldWidth, height)
  if stacked then y = y + height + gap end
  local start = stacked and 0 or fieldWidth + 2 * gap
  local step = (width - start + gap) / #w.amounts
  local gold = B.Terms.Gold(w.gold:GetText())
  for i, b in ipairs(w.amounts) do
    local chosen = not b.increment and b.amount == gold
    if b.selected ~= chosen then
      b.selected = chosen
      Kit.Paint(b, chosen and "selected" or "surface")
    end
    b:SetEnabled(not b.increment or Amount(b) ~= nil)
    Kit.Place(b, "TOPLEFT", parent, "TOPLEFT", x + start + step * (i - 1), -y, step - gap, height)
  end
  return y + height
end
