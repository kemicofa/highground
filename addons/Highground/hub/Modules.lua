local _, ns = ...
local M, Hub, Kit, Theme = ns.Modules, ns.Hub, ns.Kit, ns.Theme
local pages = {}

local actions = {
  battlegrounds = { ns.Localization.Define({ "behavior" }, { [2] = "highground.modules.targeting.c4ac40" }), { "history", tool = true } },
  arena = { { "history", tool = true } },
  nearby = { { "journal", tool = true }, { "activity", tool = true } },
  bounties = { { "bountyboard", tool = true } },
  reputation = { { "reputation", tool = true } },
  macros = { { "macros", tool = true } },
}
for _, module in ipairs(M.list) do
  local pages, links = ns.Options.addonPages[module.key], actions[module.key]
  table.insert(links, 1, ns.Localization.Define({ pages.settings, ns.Locale:Get("highground.hub.settings.c7f73b") }, { [2] = "highground.hub.settings.c7f73b" }))
  if pages.appearance then table.insert(links, 2, ns.Localization.Define({ pages.appearance, ns.Locale:Get("highground.hub.appearance.41def7") }, { [2] = "highground.hub.appearance.41def7" })) end
  links[#links + 1] = ns.Localization.Define({ pages.previews, ns.Locale:Get("highground.hub.previews_and_guide.e53405") }, { [2] = "highground.hub.previews_and_guide.e53405" })
end

function Hub.AddonNotice(parent)
  local notice
  local extras = M.StandaloneAddons()
  if #extras > 0 then
    local function Labels()
      local names = {}
      for _, def in ipairs(extras) do names[#names + 1] = "Highground " .. def.name .. " (" .. def.standalone .. ")" end
      return { value2 = table.concat(names, ", ") }
    end
    -- Callers anchor the card and call notice:Layout(width, 0) for its height.
    notice = Kit.SectionCard(parent, { strip = "warning" })
    ns.Localization.Bind(notice.title, "highground.modules.recommended_remove_extra_standalone_addons.787e18")
    notice.text = notice.hint
    Theme.Paint(notice.text, "text")
    ns.Localization.Bind(notice.text, "highground.modules.highground_already_includes_these_remove_only_these.b1a936",
      Labels)
  end
  return notice
end

function Hub.BuildModules(key)
  local id = key
  if pages[id] then return pages[id] end
  local p = CreateFrame("Frame", nil, Hub.content)
  p:SetAllPoints(); p:Hide(); pages[id] = p
  p.header = Kit.Header(p, { title = ns.Text.Upper(M.byKey[key].name), titleRole = "title", padding = 20, stage = Kit.STAGES[key] })
  p.header:SetPoint("TOPLEFT"); p.header:SetPoint("TOPRIGHT")
  p.guide = ns.Localization.Bind(Kit.Button(p, ns.Locale:Get("highground.home.how_addons_work.de4bbc"), 170, 28, { onClick = function() ns.Onboarding.Start("addons") end }), "highground.home.how_addons_work.de4bbc")
  local actionsInHeader, emptyHeader = { p.guide }, {}
  p.header:SetActions(actionsInHeader)
  p.hint = Theme.Text(p, "body", "textMuted")
  p.hint:SetHeight(54); p.hint:SetJustifyH("LEFT"); p.hint:SetWordWrap(true)
  ns.Localization.Bind(p.hint, "highground.modules.highground_includes_all_six_features_no_standalone.3bf9dc")
  local scroll = Kit.ScrollArea(p)
  p.scroll = scroll
  scroll:SetPoint("TOPLEFT", 0, -126); scroll:SetPoint("BOTTOMRIGHT", -12, 66)
  p.notice = Hub.AddonNotice(scroll.body)
  p.rows, p.actions = {}, {}
  local y = 0
  for _, def in ipairs(M.list) do
    if def.key == key then
      local row = ns.Localization.BindWidget(Kit.Toggle(scroll.body, def.name, { desc = def.description, onChange = function(_, enabled)
        local _, _, problem = M.SetEnabled(def.key, enabled)
        p.problem = problem
        p.Refresh()
      end }), { label = ns.Localization.Key(def, "name"), desc = ns.Localization.Key(def, "description") })
      row:SetPoint("TOPLEFT", 20, -y); row:SetPoint("RIGHT", -20, 0)
      row.label:SetWordWrap(true); row.desc:SetWordWrap(true)
      row.status = Theme.Text(scroll.body, "body", "textMuted")
      row.status:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -4); row.status:SetPoint("RIGHT", -20, 0)
      row.status:SetWordWrap(true); row.status:SetJustifyH("LEFT")
      row.module = def
      p.rows[#p.rows + 1] = row
      y = y + 120
    end
  end
  for _, action in ipairs(actions[key]) do
    local button = Kit.Button(scroll.body, action.tool and ns.Options.ToolLabel(action[1]) or action[2], 290, 34, { onClick = function()
      if action.tool then ns.Options.OpenTool(action[1]) else Hub.Show(action[1]) end
    end })
    button.tool = action.tool and action[1]
    if button.tool then ns.Options.BindToolLabel(button, button.tool)
    else ns.Localization.Bind(button, ns.Localization.Key(action, 2)) end
    button:SetPoint("TOPLEFT", 20, -y)
    p.actions[#p.actions + 1] = button
    y = y + 46
  end
  p.status = Kit.Paragraph(p, "body", "textMuted")
  p.reload = ns.Localization.Bind(Kit.Button(p, ns.Locale:Get("highground.modules.reload_to_apply.1f4e74"), 172, 34, { tone = "accent", onClick = function()
    local _, _, problem = Hub.Reload()
    p.problem = problem
    p.Refresh()
  end }), "highground.modules.reload_to_apply.1f4e74")
  p.reload:SetPoint("BOTTOMRIGHT", -20, 20)
  local function Refresh()
    local choices, pending = M.Selections()
    local combat, inner = InCombatLockdown(), math.max(1, p:GetWidth() - 40)
    local guideWidth = Kit.FitButton(p.guide, 170)
    p.header:SetTitle(ns.Text.Upper(M.byKey[key].name))
    local title, stage = p.header.title, p.header.stage
    local need = (title.GetUnboundedStringWidth or title.GetStringWidth)(title) + Theme.Space("lg")
    if stage and stage:IsShown() then need = need + stage:Layout() + Theme.Space("md") end
    local top = math.max(64, p.header:GetHeight() + 8)
    if guideWidth + need > inner then
      p.header:SetActions(emptyHeader)
      Kit.Place(p.guide, "TOPLEFT", p, "TOPLEFT", 20, -top)
      top = top + p.guide:GetHeight() + 8
    else
      p.header:SetActions(actionsInHeader)
    end
    p.header:Layout()
    p.hint:SetWidth(inner)
    Kit.Place(p.hint, "TOPLEFT", p, "TOPLEFT", 20, -top)
    p.hint:SetHeight(math.max(54, p.hint:GetStringHeight()))
    -- Leave room for longer translations and a wrapped error.
    p.reload:SetShown(pending); p.reload:SetEnabled(not combat)
    p.status:SetText(p.problem and ns.Locale:Get(p.problem) or (combat and ns.Locale:Get("highground.modules.change_addons_after_combat.77ccf7")
      or pending and ns.Locale:Get("highground.modules.reload_when_you_re_ready_to_apply.ae9dfa") or ns.Locale:Get("highground.modules.no_addon_changes_pending.184cb9")))
    local right = pending and Kit.FitButton(p.reload, 172) + 12 or 0
    local bottom = 20
    if inner - right < 200 and pending then bottom, right = bottom + p.reload:GetHeight() + 8, 0 end
    p.status:SetWidth(inner - right)
    local footerHeight = math.max(34, math.ceil(p.status:GetStringHeight()))
    p.status:SetHeight(footerHeight)
    Kit.Place(p.status, "BOTTOMLEFT", p, "BOTTOMLEFT", 20, bottom)
    scroll:SetPoint("BOTTOMRIGHT", -12, bottom + footerHeight + 12)
    scroll:SetPoint("TOPLEFT", 0, -top - p.hint:GetHeight() - 12)
    scroll:Refresh()
    local offset = 0
    if p.notice then
      Kit.Place(p.notice, "TOPLEFT", scroll.body, "TOPLEFT", 20, 0)
      offset = p.notice:Layout(math.max(1, scroll.body:GetWidth() - 40), 0) + 16
    end
    p.switchOffset = offset
    for _, row in ipairs(p.rows) do
      local choice = choices[row.module.key]
      row:SetChecked(choice.selected == true, true)
      row:SetEnabled(choice.writable and not combat)
      row.status:SetText(M.Status(choice, "highground.modules.install_the_full_highground_bundle_and_restart.1a3d75"))
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", 20, -offset)
      row:SetPoint("TOPRIGHT", -20, -offset)
      local height = math.max(40, row.label:GetStringHeight() + row.desc:GetStringHeight() + 10)
      row:SetHeight(height)
      local statusHeight = math.max(16, row.status:GetStringHeight())
      row.status:SetHeight(statusHeight)
      offset = offset + height + statusHeight + 12
    end
    local actionWidth = 290
    for _, button in ipairs(p.actions) do actionWidth = Kit.LabelWidth(button, actionWidth) end
    actionWidth = math.min(actionWidth, math.max(1, scroll.body:GetWidth() - 40))
    for _, button in ipairs(p.actions) do
      Kit.Place(button, "TOPLEFT", scroll.body, "TOPLEFT", 20, -offset, actionWidth, 34)
      button:SetEnabled(M.Active(key) and (not button.tool or ns.Options.ToolAvailable(button.tool)))
      offset = offset + 46
    end
    scroll.body:SetHeight(offset); scroll:Refresh()
  end
  -- A failure is recorded (/hg err) and must not stop later refreshes.
  function p.Refresh()
    if p.refreshing then return end
    p.refreshing = true
    ns.Util.Guard("addon switches", Refresh)
    p.refreshing = nil
  end
  p:SetScript("OnShow", function() p.problem = nil; p.Refresh() end)
  p:HookScript("OnSizeChanged", p.Refresh)
  -- Translated switches and advice wrap differently: measure again.
  ns.Localization.Watch(p, function() if p:IsVisible() then p.Refresh() end end)
  ns.Core.OnFontScaleChange(function() if p:IsVisible() then p.Refresh() end end)
  return p
end

-- Refresh only visible controls on relevant events, never on a timer.
ns.Util.Events({ PLAYER_REGEN_ENABLED = function()
  for _, p in pairs(pages) do if p:IsVisible() then p.Refresh() end end
end, PLAYER_REGEN_DISABLED = function()
  for _, p in pairs(pages) do if p:IsVisible() then p.Refresh() end end
end }, "addon controls")

Hub.ModuleRoutes = {
  bountyboard = "bounties", bounty = "bounties", reputation = "reputation", macros = "macros",
  nearby = "nearby", journal = "nearby", activity = "nearby", timers = "battlegrounds",
  behavior = "battlegrounds", priority = "battlegrounds", objectives = "battlegrounds",
  live = "battlegrounds", cooldowns = "battlegrounds", tracking = "battlegrounds",
  burst = "battlegrounds", specs = "battlegrounds", multipliers = "battlegrounds",
}
