local _, ns = ...
local O, Core, Kit, Theme = ns.Options, ns.Core, ns.Kit, ns.Theme
local pages = {}
local guides = { battlegrounds = { "battlegrounds", "map", "callouts" }, arena = { "arena" },
  nearby = { "nearby" }, bounties = { "bounty_post", "bounty_hunt" }, reputation = { "reputation" }, macros = { "macros" } }
local contexts = { battlegrounds = "bg", arena = "arena", nearby = "world" }

local function Build(page, owner)
  local function Allowed() return ns.PreviewTests.CanStart(owner) end
  O.Section(page, ns.Locale:Get("highground.previews.learn_this_addon.3cf5dc"), nil, "highground.previews.learn_this_addon.3cf5dc", nil)
  page.guides = {}
  for _, key in ipairs(guides[owner]) do
    local step = ns.Onboarding.Find(key)
    if step and ns.Onboarding.Available(step) then
      local function Label() return ns.Locale:Format("guide.link", { guide = ns.Onboarding.Text(step, "label") }) end
      local button = O.Link(page, Label(), function() ns.Onboarding.Start(key) end)
      button:HookScript("OnShow", function() button:SetText(Label()) end)
      page.guides[#page.guides + 1] = button
    end
  end
  if contexts[owner] then
    page.arrange = O.Link(page, ns.Locale:Get("highground.home.preview_and_move_panels.4d665c"), function() ns.PanelControls.Arrange(contexts[owner]) end)
  end
  O.Section(page, ns.Locale:Get("highground.previews.previews_and_tools.14cee1"), nil, "highground.previews.previews_and_tools.14cee1", nil)
  page.previews = {}
  local function Add(def)
    local row = CreateFrame("Frame", nil, page.child)
    local button = Kit.Button(row, "", 330, 32)
    button:SetPoint("TOPLEFT"); button:SetPoint("TOPRIGHT")
    button.cmd, button.definition = def.cmd, def
    local description = Theme.Text(row, "body", "textMuted")
    description:SetPoint("TOPLEFT", 0, -40); description:SetPoint("TOPRIGHT", -12, -40)
    description:SetJustifyH("LEFT"); description:SetWordWrap(true); ns.Localization.BindField(description, def, "desc")
    button.row, button.description = row, description
    button:SetScript("OnClick", function()
      if not ns.Modules.Require(owner) then return end
      if def.kind ~= "open" and not (def.cmd == "bg test" and ns.PreviewTests.Active(def.cmd)) then
        local allowed, problem = Allowed()
        if not allowed then ns.Util.Say(problem); return end
      end
      if def.run then def.run()
      else SlashCmdList.HIGHGROUND(def.cmd) end
      O.RefreshPreviews()
    end)
    Kit.Tooltip(button, function() return { def.cmd and ("/hg " .. def.cmd) or def.label,
      { def.kind == "open" and ns.Locale:Get("highground.previews.opens_the_real_tool.e6a2a1") or def.kind == "action" and ns.Locale:Get("highground.previews.requires_an_active_sample.4526b0")
        or ns.Locale:Get("highground.previews.click_start_to_preview_then_stop_to.638719"), "textMuted", true } } end,
      { anchor = "ANCHOR_RIGHT" })
    page.previews[#page.previews + 1] = button
  end
  for _, def in ipairs(ns.CommandCatalog.previews) do
    if def.module == owner and ns.OptionAvailable(def) and def.cmd ~= "bounty test" then Add(def) end
  end
  if owner == "battlegrounds" then
    Add({ label = ns.Locale:Get("highground.previews.objectives_and_flags.fc1a2a"), desc = ns.Locale:Get("highground.previews.resurrection_waves_objectives_flag_carriers_and_quick.6d2e33"),
      active = function() return ns.Timers.previewing end,
      run = function()
        if ns.Timers.previewing then ns.BattlegroundsPreview.Stop() else ns.BattlegroundsPreview.Start() end
      end })
    -- A window, so not part of /hg test: it would replace the Highground window.
    Add(ns.Localization.Define({ cmd = "healers test", label = ns.Locale:Get("battlegrounds.commands.team_healers.68a1c6"), desc = ns.Locale:Get("battlegrounds.commands.sample_teammates_to_mark_and_unmark_as.da5545"),
      active = function() return ns.TeamHealers.IsSample() end }, { label = "battlegrounds.commands.team_healers.68a1c6", desc = "battlegrounds.commands.sample_teammates_to_mark_and_unmark_as.da5545" }))
    Add(ns.Localization.Define({ cmd = "icons test", label = ns.Locale:Get("highground.teamicons.team_icons.c632c4"), desc = ns.Locale:Get("highground.previews.sample_teammates_with_icons_two_sharing_one.7c61d2"),
      active = function() return ns.TeamIcons.IsSample() end }, { label = "highground.teamicons.team_icons.c632c4", desc = "highground.previews.sample_teammates_with_icons_two_sharing_one.7c61d2" }))
  elseif owner == "nearby" and ns.WorldActivity then
    -- A window too, like Team healers.
    Add(ns.Localization.Define({ cmd = "activity test", label = ns.Locale:Get("activity.title"), desc = ns.Locale:Get("activity.preview.desc"),
      active = function() return ns.WorldActivity.PreviewShown() end }, { label = "activity.title", desc = "activity.preview.desc" }))
  elseif owner == "bounties" then
    for _, scene in ipairs(ns.Bounty.Preview.scenes) do
      Add(ns.Localization.Define({ label = scene.label, desc = scene.description, cmd = "bounty test " .. scene.key,
        active = function() return ns.Bounty.Preview.testing and ns.Bounty.Preview.scene and ns.Bounty.Preview.scene.key == scene.key end,
        run = function()
          local D = ns.Bounty.Preview
          D.Command(D.testing and D.scene and D.scene.key == scene.key and "stop" or scene.key)
        end }, { label = ns.Localization.Key(scene, "label"), desc = ns.Localization.Key(scene, "description") }))
    end
    page.stop = O.Link(page, ns.Locale:Get("highground.previews.stop_bounty_previews.887781"), function() ns.Bounty.Preview.Command("stop"); O.RefreshPreviews() end)
  elseif owner == "reputation" then
    Add({ label = ns.Locale:Get("highground.hub.player_reputation.f7fbeb"), desc = ns.Locale:Get("highground.previews.open_your_real_reports_organizations_and_moderation.d6b2bc"), kind = "open", cmd = "reputation" })
  end
  local top = page.y
  function page.RefreshPreviews()
    local allowed = Allowed()
    local y = top
    for _, button in ipairs(page.previews) do
      local def = button.definition
      local isActive = def.active and def.active() or ns.PreviewTests.Active(def.cmd)
      local label = def.kind == "open" and ns.Locale:Get("highground.previews.open.79d37e") or def.kind == "action" and ns.Locale:Get("highground.previews.try.8c1c58") or isActive and ns.Locale:Get("highground.previews.stop.3bd59b") or ns.Locale:Get("highground.previews.start.fab43a")
      button:SetText(label .. def.label)
      button:SetEnabled(ns.Modules.Active(owner) and (def.kind == "open" or allowed or def.cmd == "bg test" and isActive)
        and (def.kind ~= "action" or Core.testMode or Core.sniperTest.on))
      button.row:SetPoint("TOPLEFT", 24, y); button.row:SetPoint("TOPRIGHT", -24, y)
      local height = 52 + math.max(32, button.description:GetStringHeight())
      button.row:SetHeight(height); y = y - height - 12
    end
    if page.arrange then page.arrange:SetEnabled(allowed) end
    if page.stop then page.stop:SetEnabled(ns.Bounty.Preview.testing == true) end
    page.child:SetHeight(-y + 16)
  end
  page.frame:HookScript("OnShow", page.RefreshPreviews)
  page.child:HookScript("OnSizeChanged", function()
    if not page.layingOut then page.layingOut = true; page.RefreshPreviews(); page.layingOut = nil end
  end)
  Core.OnFontScaleChange(function() if page.frame:IsVisible() then page.RefreshPreviews() end end)
  Kit.OnLocale(page, function(self) if self.frame:IsVisible() then self.RefreshPreviews() end end) -- after MakePage's title refresh
  page.RefreshPreviews()
end

for _, module in ipairs(ns.Modules.list) do
  local page = O.MakePage(O.addonPages[module.key].previews)
  page.build = function() Build(page, module.key) end
  pages[#pages + 1] = page
end
function O.RefreshPreviews()
  ns.Onboarding.ScheduleOffer()
  if O.AppearancePreview then O.AppearancePreview.Refresh() end
  for _, page in ipairs(pages) do
    if page.frame:IsVisible() and page.RefreshPreviews then page.RefreshPreviews() end
  end
end
ns.Util.Events({ PLAYER_REGEN_DISABLED = O.RefreshPreviews, PLAYER_REGEN_ENABLED = O.RefreshPreviews,
  PLAYER_ENTERING_WORLD = O.RefreshPreviews }, "preview controls")
