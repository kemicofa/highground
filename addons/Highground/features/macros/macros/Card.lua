local _, ns = ...
local Locale, Localization = ns.Macros.Host.Messages, ns.Macros.Host.Localization
local Macros = ns.Macros
local Host, Win = Macros.Host, Macros.Window
local Theme, Kit = Host.Theme, Host.Kit

local function MenuWidth() return 300 * math.max(1, Host.FontScale()) end

-- Saving over a macro of the same name with other text in that tab asks
-- first, in the same menu; macro history keeps the replaced text.
local function AskReplace(r, name, body, perCharacter)
  local old = Macros.Find(name, perCharacter)
  -- The menu can remain open while another editor updates this tab.
  local function save() return Win.Save(name, body, perCharacter, old and old.body or false) end
  if not old or old.body == body then return save() end
  Kit.Dropdown.Open(r.more, {
    { text = Locale:Get("macros.card.replace_saved_macro.a34a35"), run = save,
      hint = perCharacter and Locale:Get("highground.profileassignments.this_character.8dfadf") or Locale:Get("macros.buildeditor.all_characters.ffda5f") },
    { text = Locale:Get("macros.card.keep_saved_macro.bb7fbb"), run = function() end },
  }, function(item) item.run() end, { width = MenuWidth() })
end

-- A preset has one primary action. Target names are written out; editing,
-- account-wide copies and sharing live in its secondary menu.
-- Items that write a macro wait for the end of combat, like Use macro.
function Win.CardOptions(r)
  local e = r.entry
  if not e then return end
  local combat = InCombatLockdown()
  local hint = combat and Locale:Get("macros.card.save_after_combat.0b7824") or nil
  local items
  if e.existing then
    items = {
      { text = e.perCharacter and Locale:Get("macros.card.copy_to_all_characters.927ecc") or Locale:Get("macros.card.copy_to_this_character.409864"),
        disabled = combat, hint = hint, run = function()
          AskReplace(r, e.name, e.body, not e.perCharacter)
        end },
      { text = Locale:Get("macros.card.export_macro.4bd010"), run = function() Macros.Share.ShowExport({ e }) end },
    }
  else
    items = {
      { text = Locale:Get("macros.card.customize_macro.b18417"), run = function() Win.CopyEdit(e) end },
      { text = Locale:Get("macros.card.save_for_all_characters.7a6ce3"), disabled = combat, hint = hint, run = function()
        local o = Win.Resolve(e)
        local body, err = Macros.Build(o)
        if not body then Host.Say(err); Win.Refresh(); return end
        AskReplace(r, o.name, body, false)
      end },
    }
    local preset = Win.Resolve(e)
    local current = Macros.Find(preset.name, true)
    if current then
      items[#items + 1] = { text = Locale:Get("macros.card.replace_saved_macro_with_this_preset.006d5c"), disabled = combat, hint = hint,
        run = function()
          local body, err = Macros.Build(preset)
          if not body then Host.Say(err); Win.Refresh(); return end
          Win.Save(preset.name, body, true, current.body)
        end }
    end
  end
  Kit.Dropdown.Open(r.more, items, function(item) item.run() end, { width = MenuWidth() })
end

function Win.NewCard(parent)
  local r = Kit.Card(parent, Win.CARD_H, { strip = "gold", titleRole = "cardName" })
  Kit.Tooltip(r, Win.Explain, { anchor = "ANCHOR_RIGHT" })
  r.name = r.title
  r.sub:Hide()
  r.desc = Theme.Text(r, "body", "textMuted")
  r.desc:SetJustifyH("LEFT"); r.desc:SetJustifyV("TOP"); r.desc:SetWordWrap(false)
  r.code = Kit.ScrollArea(r)
  Theme.Fill(r.code, "BACKGROUND", "well"):SetAllPoints()
  r.body = Theme.Text(r.code.body, "code", "text")
  r.body:SetPoint("TOPLEFT", 6, -4); r.body:SetPoint("TOPRIGHT", -6, -4)
  r.body:SetJustifyH("LEFT"); r.body:SetJustifyV("TOP"); r.body:SetWordWrap(true)
  r.fits = Macros.Measurer(r, "code", r.body)
  r.code.view:SetScript("OnMouseWheel", function(_, delta)
    if r.code.range > 0 then r.code:Scroll(r.code.offset - delta * 40) else Win.Scroll(delta) end
  end)
  r.code:Hide()
  r.status = Kit.Badge(r, "", "textMuted")
  r.use = Localization.Bind(Kit.Button(r, Locale:Get("macros.card.use_macro.4960b0"), 132, 28, { tone = "accent", onClick = function()
    local e = r.entry
    if not e then return end
    local saved = e.existing and e or Macros.Find(Win.Resolve(e).name, true)
    if saved then Win.Edit(saved) else Win.Copy(e, true) end
  end }), "macros.card.use_macro.4960b0")
  Kit.Tooltip(r.use, function()
    return { r.use:GetText(), r.entry and r.entry.existing and Locale:Get("macros.card.edit_this_saved_macro.3d6557")
      or Locale:Get("macros.card.save_for_this_character_then_open_wow.a4f3ae") }
  end)
  r.more = Localization.Bind(Kit.Button(r, Locale:Get("macros.card.more.4bab2d"), 72, 28, { onClick = function() Win.CardOptions(r) end }), "macros.card.more.4bab2d")
  Kit.Tooltip(r.more, function() return { Locale:Get("macros.card.more_options.86c0a3"), Locale:Get("macros.card.customize_save_for_all_characters_or_export.b47e74") } end)
  r.target = Kit.Select(r, { width = 220, menu = true, choices = {}, onChange = function(_, key)
    if r.entry then Win.variant[r.entry] = key; Win.Refresh() end
  end })
  Kit.Tooltip(r.target, function()
    local t = Win.TARGET_TIPS[r.target:GetValue()]
    return t and { Locale:Format("macros.card.target_value2.b3e6d3", { value2 = t[1] }), t[2], Locale:Get("macros.card.changing_this_choice_previews_a_version_it.aa19d3") }
  end)
  r:Hide()
  return r
end

function Win.LayoutCard(r, scale)
  r:SetHeight(Win.CardHeight() * scale)
  local pad, h = 12, 28 * scale
  r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", pad, -8 * scale)
  r.name:SetPoint("RIGHT", -220 * scale, 0); r.name:SetWordWrap(false)
  r.status:ClearAllPoints(); r.status:SetPoint("TOPRIGHT", -pad, -8 * scale)
  r.status:Layout() -- refit the badge to its label at this text size
  r.desc:ClearAllPoints(); r.desc:SetPoint("TOPLEFT", pad, -30 * scale)
  r.desc:SetPoint("RIGHT", -pad, 0); r.desc:SetHeight(18 * scale)
  r.code:ClearAllPoints(); r.code:SetPoint("TOPLEFT", pad, -52 * scale)
  r.code:SetPoint("TOPRIGHT", -pad, -52 * scale); r.code:SetHeight(74 * scale)
  r.use:ClearAllPoints(); r.use:SetPoint("BOTTOMRIGHT", -pad, 8 * scale)
  r.use:SetSize(132 * scale, h)
  r.more:ClearAllPoints(); r.more:SetPoint("RIGHT", r.use, "LEFT", -8, 0)
  r.more:SetSize(72 * scale, h)
  r.target:ClearAllPoints(); r.target:SetPoint("BOTTOMLEFT", pad, 8 * scale)
  r.target:SetPoint("RIGHT", r.more, "LEFT", -12, 0)
  r.target:SetHeight(h)
end

-- One line of description stays visible in either view; the target menu's
-- tooltip says who it aims at. Full explanations remain on hover and in the
-- editor; highlighted source is optional.
function Win.Explain(r)
  if not r.entry then return nil end
  local o = r.entry.existing and r.entry or Win.Resolve(r.entry)
  local body = r.entry.existing and r.entry.body or Macros.Build(o)
  if not body then return nil end
  local result = Macros.Analyze(body, { pet = o.pet })
  local lines = { { o.name, "gold" } }
  for _, line in ipairs(Macros.Explain(result)) do lines[#lines + 1] = { line, "text", true } end
  for _, pr in ipairs(result.problems) do
    lines[#lines + 1] = { (pr.level == "error" and Locale:Get("macros.card.error.4c14f0") or Locale:Get("macros.card.note.aa1e84")) .. pr.text, "warning", true }
  end
  return lines
end

function Win.Fill(r, entry)
  r.entry = entry
  local o = entry.existing and entry or Win.Resolve(entry)
  r.code:SetShown(Win.ShowCode() and not entry.existing)
  if r.code:IsShown() then
    local body = Macros.Build(o) or ""
    r.code:Refresh() -- establish the viewport width before wrapping colored rows
    r.body:SetHeight(0) -- measure all lines, unconstrained by the previous preview
    r.body:SetText(Macros.Highlight(body, r.fits))
    local height = r.body:GetStringHeight()
    r.body:SetHeight(height)
    r.code.body:SetHeight(height + 8)
    r.code:Refresh()
    if r.previewText ~= body then r.code:Scroll(0) end
    r.previewText = body
  end
  Localization.BindField(r.name, entry, "name")
  Theme.Paint(r.name, "text")
  local cc = entry.class and Host.ClassColor(entry.class)
  if cc then Theme.PaintClass(r.name, cc) end
  r:SetStrip(cc and { cc.r, cc.g, cc.b } or "accent")
  local text, color
  if entry.existing then
    local result = Macros.Analyze(entry.body)
    local explain = Macros.Explain(result)
    r.desc:SetText(explain[#explain] or Locale:Get("macros.card.open_this_macro_to_review_its_actions.710ca3"))
    text, color = entry.perCharacter and Locale:Get("highground.profileassignments.this_character.8dfadf") or Locale:Get("macros.buildeditor.all_characters.ffda5f"), "textMuted"
    if result.errors > 0 then text, color = Locale:Get("macros.card.needs_editing.13cb8e"), "warning" end
  else
    local class = Win.tab == "all" and entry.class and Host.ClassName(entry.class)
    r.desc:SetText((class and (class .. " · ") or "") .. (Macros.Desc(entry) or Locale:Get("macros.card.hover_for_an_explanation.fe9aed")))
    text, color = Win.Status(entry)
  end
  local where = not entry.existing and Win.SavedIn(o.name)
  local saved = entry.existing or where == "character" or where == "both"
  r.use:SetText(saved and Locale:Get("macros.card.edit_macro.a58957") or Locale:Get("macros.card.use_macro.4960b0"))
  r.use:SetEnabled(not not saved or not InCombatLockdown())
  if InCombatLockdown() and not saved then text, color = Locale:Get("macros.card.save_after_combat.0b7824"), "warning" end
  r.status:Set(text, color)
  local choices, variants = {}, not entry.existing and Win.Variants(entry)
  for _, list in ipairs({ variants or {}, not entry.existing and Win.MoreVariants(entry) or {} }) do
    for _, variant in ipairs(list) do
      local tip = Win.TARGET_TIPS[variant[1]]
      choices[#choices + 1] = { key = variant[1], label = tip and tip[1] or variant[1] }
    end
  end
  r.target:SetChoices(choices)
  r.target:SetValue(not entry.existing and (Win.variant[entry] or entry.target) or nil, true)
  r.target:SetShown(#choices > 0)
  r:Show()
end
Theme.OnChange(function()
  if Win.win then Win.win.layoutKey = nil end -- theme sizes may differ
  Win.Refresh()
end)
Host.Events({ PLAYER_REGEN_DISABLED = Win.Refresh, PLAYER_REGEN_ENABLED = Win.Refresh }, "macro cards")
