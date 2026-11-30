local _, ns = ...
local Core = ns.Core

---------------------------------------------------------------------------
-- Board layout. Out of combat only: bind rows to the current order, set
-- their target/focus macros (Core.SetTargetFocus, ui/Hud.lua), show or
-- hide them and resize the panel.
---------------------------------------------------------------------------
function Core.SetRows(value)
  value = tonumber(value)
  if not value or value ~= value or math.abs(value) == math.huge then return false end
  Core.db.rows = math.max(1, math.min(Core.MAX_ROWS, math.floor(value)))
  Core.UpdateDisplayOrder() -- a top-targets limit sorts at once
  Core.Layout()
  return true
end

-- Enemy list: every enemy with rows in place ("fixed"), every enemy best
-- first ("sorted"), or the best targets only ("top"). Fewer rows than the
-- size's team means the top targets, always by priority: a cut list in
-- arrival order would show an arbitrary few. Kept as rows + prioritySort.
local TEAM = { bg10 = 10, bg15 = 15, bg40 = 40 }
function Core.FullTeam() return TEAM[Core.pos and Core.pos.liveScope] or Core.MAX_ROWS end
function Core.TopTargets() return Core.db.rows < Core.FullTeam() end
function Core.SortsRows() return Core.TopTargets() or Core.O("prioritySort") == true end
function Core.EnemyList()
  if Core.TopTargets() then return "top" end
  return Core.O("prioritySort") and "sorted" or "fixed"
end
function Core.TopDefault() return Core.FullTeam() >= 40 and 10 or 5 end

-- count: the top targets shown (default: the current count, else the
-- size's default). Returns false for an unknown list or count.
function Core.SetEnemyList(list, count)
  if list == "top" then
    count = tonumber(count) or (Core.TopTargets() and Core.db.rows or Core.TopDefault())
    return Core.SetRows(math.min(count, Core.FullTeam() - 1))
  end
  if list ~= "fixed" and list ~= "sorted" then return false end
  Core.SetOption("prioritySort", list == "sorted")
  return Core.SetRows(Core.MAX_ROWS)
end

function Core.Layout()
  if InCombatLockdown() then
    Core.layoutPending = true
    return
  end
  Core.layoutPending = false
  local shown = math.min(#Core.displayOrder, Core.db.rows, Core.MAX_ROWS)
  for i = 1, Core.MAX_ROWS do
    local r = Core.rows[i]
    local e = i <= shown and Core.displayOrder[i] or nil
    if r.entry ~= e or (e and r.boundName ~= e.key) then
      r.entry = e
      r.boundName = e and e.key
      Core.SetTargetFocus(r, not Core.guidedTest and e and Core.DisplayName(e.key), "")
    end
    r:SetShown(e ~= nil)
  end
  Core.frame:SetHeight(Core.LIST_TOP + math.max(shown, 0) * (Core.ROW_H + Core.GAP) - (shown > 0 and Core.GAP or 0) + Core.FOOT_H)
end
