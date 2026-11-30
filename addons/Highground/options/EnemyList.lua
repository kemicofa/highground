local _, ns = ...
local Core, Theme, Kit, Options = ns.Core, ns.Theme, ns.Kit, ns.Options

---------------------------------------------------------------------------
-- Battlegrounds → Appearance → Enemy list (ui/Layout.lua): every enemy in
-- place, every enemy best first, or the top targets. Targets shown counts
-- Top targets only. ui: the Appearance page's parent, control column and
-- helpers (options/Appearance.lua).
---------------------------------------------------------------------------
function Options.EnemyListControls(page, ui)
  local lists = {
    ns.Localization.Define({ key = "fixed" }, { label = "enemy.list.fixed" }),
    ns.Localization.Define({ key = "sorted" }, { label = "enemy.list.sorted" }),
    ns.Localization.Define({ key = "top" }, { label = "enemy.list.top" }),
  }
  local label = ui.Label("enemy.list.label")
  page.enemyList = Kit.Select(ui.parent, { choices = lists, width = 220, menu = true,
    onChange = function(_, key) Core.SetEnemyList(key); Options.RefreshPage(page) end })
  page.enemyList:SetPoint("TOPLEFT", ui.x, page.y)
  ui.Next()
  local count = ui.Stepper("enemy.list.count", function() return Core.db.rows end,
    function(value) Core.SetEnemyList("top", value) end, 1, tostring, Core.TopDefault)
  page.topTargets = count
  local note = Theme.Text(ui.parent, "body", "textMuted")
  note:SetPoint("TOPLEFT", 24, page.y); note:SetPoint("TOPRIGHT", -24, page.y)
  note:SetJustifyH("LEFT"); note:SetWordWrap(true); note:SetHeight(48)
  ns.Localization.Bind(note, "enemy.list.note")
  page.y = page.y - 56
  -- After the count's own refresher: dim it unless the list is Top targets.
  ui.refreshers[#ui.refreshers + 1] = { label = label, select = page.enemyList, refresh = function()
    page.enemyList:SetValue(Core.EnemyList(), true)
    count.off = not Core.TopTargets()
    count.label:SetAlpha(count.off and Theme.Alpha("disabled") or 1)
    count.refresh(count.off)
  end }
end
