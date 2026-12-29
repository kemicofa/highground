local _, ns = ...
local Kit, Theme = ns.Kit, ns.Theme
local S, Z = Theme.Space, Theme.Size

-- GetStringWidth reports the already clipped text on a constrained label.
-- Measure the complete action on language and font changes, in both directions.
local function Natural(text)
  return math.ceil((text.GetUnboundedStringWidth or text.GetStringWidth)(text)) + 1
end

-- One line of text with a trailing action. The owner calls Layout after
-- width or font changes. Keep the action and label visible. When even the
-- full label cannot fit, use shortLabel with the full version in the tooltip.
function Kit.ActionRow(parent, opts)
  local row = CreateFrame("Frame", nil, parent)
  row:EnableMouse(true)
  row.label = Theme.Text(row, opts.role or "body", opts.color or "text")
  row.detail = Theme.Text(row, "body", "textMuted")
  for _, text in ipairs({ row.label, row.detail }) do
    text:SetJustifyH("LEFT"); text:SetJustifyV("MIDDLE"); text:SetWordWrap(false)
  end
  row.label:SetText(opts.label or "")
  row.detail:SetText(opts.detail or "")
  row.button = Kit.Button(row, opts.action or ns.Locale:Get("shared.actionrow.open.cf9b77"), nil, nil, { onClick = opts.onClick })
  row.button.label:SetWordWrap(false)
  row.button.label:ClearAllPoints()
  row.button.label:SetPoint("LEFT", S("lg"), 0); row.button.label:SetPoint("RIGHT", -S("lg"), 0)
  local lines = opts.tooltip or { { opts.label or "", opts.color or "text", true }, opts.detail or "", opts.action or ns.Locale:Get("shared.actionrow.open.cf9b77") }
  Kit.Tooltip(row, lines, { anchor = "ANCHOR_RIGHT" })
  Kit.Tooltip(row.button, lines, { anchor = "ANCHOR_RIGHT" })
  row:HookScript("OnHide", function(self)
    local owner = GameTooltip:GetOwner()
    if owner == self or owner == self.button then GameTooltip_Hide() end
  end)
  local divider = Theme.Fill(row, "BACKGROUND", "border")
  divider:SetPoint("BOTTOMLEFT"); divider:SetPoint("BOTTOMRIGHT"); divider:SetHeight(Z("line"))
  function row:Layout(width)
    width = math.max(1, width or self:GetWidth())
    local gap, padding = S("lg"), S("sm") * 2
    local height = math.ceil(math.max(Z("row"), self.label:GetStringHeight() + padding,
      self.detail:GetStringHeight() + padding, self.button.label:GetStringHeight() + padding))
    local actionWidth = math.min(width, math.max(Z("tabWidth"), Natural(self.button.label) + gap * 2))
    local available = math.max(1, width - actionWidth - gap)
    if opts.shortLabel then
      if self.compact then self.label:SetText(opts.label) end
      self.compact = Natural(self.label) > available
      if self.compact then self.label:SetText(opts.shortLabel) end
    end
    local scale = math.max(1, ns.Core.FontScale())
    local labelWidth = math.max(math.floor(available * 0.52), Natural(self.label))
    local detail = self.detail:GetText() ~= "" and available >= 260 * scale and available - labelWidth - gap >= 80 * scale
    if not detail then labelWidth = available end
    if self.detail:IsShown() ~= detail then self.detail:SetShown(detail) end
    if math.abs(self:GetWidth() - width) > 0.001 or math.abs(self:GetHeight() - height) > 0.001 then self:SetSize(width, height) end
    Kit.Place(self.label, "LEFT", self, "LEFT", 0, 0, labelWidth, height)
    Kit.Place(self.detail, "LEFT", self, "LEFT", labelWidth + gap, 0, math.max(1, available - labelWidth - gap), height)
    Kit.Place(self.button, "RIGHT", self, "RIGHT", 0, 0, actionWidth, height)
    return height
  end
  return row
end
