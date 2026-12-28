local _, ns = ...
local M, Panel = ns.Macros, ns.Macros.BuildPanel
local Host = M.Host
local Kit, L, Localization = Host.Kit, Host.Messages, Host.Localization

-- A single set of form controls edits the selected action. Only plain
-- recipe data belongs in the list and the router's Back/Forward history.
Panel.actions, Panel.index = { Panel.opts }, 1

function Panel.SelectAction(index)
  local p, o = Panel.frame, Panel.actions[index]
  if not o then return end
  local loading = Panel.loading
  Panel.loading = true
  Kit.Dropdown.Hide()
  for _, field in ipairs(p.inputs) do field:ClearFocus() end
  Panel.index, Panel.opts = index, o
  for _, key in ipairs(Panel.FIELDS) do p[key]:SetText(o[key] or "") end
  p.spell.caption:SetText(Panel.CAPTIONS[o.verb or "cast"])
  Panel.loading = loading
  if not loading then
    Panel.Update()
    for _, g in ipairs(p.groups) do if g.optional and g.active > 0 then g.open = true end end
    Panel.Layout()
    p.form:Scroll(0)
  end
end

local function Add()
  local list = Panel.actions
  if #list == 1 and not list[1].scriptLine and not (list[1].spell or ""):match("%S") then
    Panel.frame.spell:SetFocus()
    return
  end
  list[#list + 1] = { spell = "" }
  Panel.SelectAction(#list)
  Panel.frame.spell:SetFocus()
end

local function Copy()
  local copy, index = {}, Panel.index + 1
  -- Derived lists are rebuilt by FromForm. Stance is a pair of scalars.
  for key, value in pairs(Panel.opts) do
    if type(value) ~= "table" then copy[key] = value end
  end
  local stance = Panel.opts.stance
  if stance then copy.stance = { stance[1], stance[2] } end
  table.insert(Panel.actions, index, copy)
  Panel.SelectAction(index)
end

local function Move(delta)
  local list, i = Panel.actions, Panel.index
  local j = i + delta
  if not list[j] then return end
  list[i], list[j] = list[j], list[i]
  Panel.SelectAction(j)
end

local function Remove()
  local list, i = Panel.actions, Panel.index
  if #list == 1 then return end
  Panel.removed = { index = i, action = table.remove(list, i) }
  Panel.SelectAction(math.min(i, #list))
end

local function Undo()
  local r = Panel.removed
  if not r then return end
  Panel.removed = nil
  table.insert(Panel.actions, r.index, r.action)
  Panel.SelectAction(r.index)
end

function Panel.ActionButton(p, group, label, side, top, click)
  local b = Localization.Bind(Kit.Button(group.body, "", 130, 32, { onClick = click }), label)
  return Panel.At(p, b, group.body, side, top, "half", 32)
end

function Panel.ActionList(p)
  local g = Panel.Group(p, "macros.actions.title")
  p.actionsGroup = g
  p.actions = Kit.Select(g.body, { width = 260, menu = true,
    onChange = function(_, index) Panel.SelectAction(index) end })
  Panel.At(p, p.actions, g.body, 0, 0, "full", 32)
  local button = Panel.ActionButton
  p.addSpell = button(p, g, "macros.actions.add", 0, 40, Add)
  p.copySpell = button(p, g, "macros.actions.copy", "half", 40, Copy)
  p.moveSpellUp = button(p, g, "macros.actions.up", 0, 80, function() Move(-1) end)
  p.moveSpellDown = button(p, g, "macros.actions.down", "half", 80, function() Move(1) end)
  p.removeSpell = button(p, g, "macros.actions.remove", 0, 120, Remove)
  p.restoreSpell = button(p, g, "macros.actions.undo", "half", 120, Undo)
  Kit.Tooltip(p.addSpell, function() return { L:Get("macros.actions.add"), L:Get("macros.actions.press") } end)
  Kit.Tooltip(p.restoreSpell, function() return { L:Get("macros.actions.undo"), L:Get("macros.actions.restore") } end)
  g.contentHeight = 72
end

-- The shared menu pages through choices. A long draft doesn't allocate one
-- frame per action. Numeric keys distinguish repeated spells and targets.
function Panel.ActionChoice(choices, i, count, value, unit)
  local item = choices[i] or {}
  local name = Host.Trim(value or "")
  if name == "" then name = L:Get("macros.actions.empty") end
  if item.name ~= name or item.count ~= count or item.unit ~= unit then
    item.key, item.name, item.count, item.unit = i, name, count, unit
    local label = (unit and ("@" .. unit .. " ") or "") .. name
    item.label = i .. "/" .. count .. "  " .. Host.Text.ClipBytes(label, 70):gsub("|", "||")
  end
  choices[i] = item
end

function Panel.RefreshActions(p)
  local list, i, menu = Panel.actions, Panel.index, p.actions
  local n, choices = #list, menu.choices
  for j, o in ipairs(list) do
    local name = o.spell
    if o.scriptLine and not (name or ""):match("%S") then name = M.Scripts.Action(o.scriptAction).label end
    Panel.ActionChoice(choices, j, n, name, M.UnitOf(o))
  end
  for j = #choices, n + 1, -1 do choices[j] = nil end
  menu:SetChoices(choices)
  menu:SetValue(i, true)
  local controls = n > 1 or Panel.removed ~= nil
  p.actionsGroup.contentHeight = controls and 152 or 72
  p.moveSpellUp:SetShown(controls); p.moveSpellDown:SetShown(controls)
  p.removeSpell:SetShown(controls); p.restoreSpell:SetShown(controls)
  p.moveSpellUp:SetEnabled(i > 1); p.moveSpellDown:SetEnabled(i < n)
  p.removeSpell:SetEnabled(n > 1); p.restoreSpell:SetEnabled(Panel.removed ~= nil)
  p.copySpell:SetEnabled((Panel.opts.spell or ""):match("%S") ~= nil or Panel.opts.scriptLine ~= nil)
end

-- Each action has its own target, conditions, equipment, resets and extras.
-- The macro has just one tooltip, taken from its first spell or item.
-- Only the selection is writable. Keep the other lines until spells,
-- utility availability or the display language changes. The weak keys
-- exclude abandoned forms from both retained state and route snapshots.
local compiled = setmetatable({}, { __mode = "k" })
local lastLanguage, lastScripts
local function ResetCache() wipe(compiled) end
Host.Events({ SPELLS_CHANGED = ResetCache }, "macro action list")

function Panel.Compose(scripts)
  local language = L:GetLocale()
  if lastLanguage ~= language or lastScripts ~= scripts then
    ResetCache()
    lastLanguage, lastScripts = language, scripts
  end
  local parts = { "" }
  for _, o in ipairs(Panel.actions) do
    local entry = compiled[o]
    if not entry or o == Panel.opts then
      if o ~= Panel.opts then o.scriptLine = scripts and M.Scripts.ForForm(o) or nil end
      local body = M.Build(o, nil, true)
      entry = entry or {}
      entry.tooltip, entry.text = (body or ""):match("^(#showtooltip[^\n]*)\n(.*)$")
      entry.text = entry.text or body
      compiled[o] = entry
    end
    if entry.tooltip and parts[1] == "" then parts[1] = entry.tooltip end
    parts[#parts + 1] = entry.text
  end
  return table.concat(parts, "\n", (Panel.omitTooltip or parts[1] == "") and 2 or 1)
end

local function Rank(value)
  return value and value:match("^%d+$") and tonumber(value) >= 1
end

local function Problem(o, multi, scripts)
  if o.target == "name" and Host.Trim(o.unitName or "") == "" then
    return L:Get("macros.buildlogic.enter_the_group_member_s_name_or.8be91f")
  end
  if scripts then
    local action = M.Scripts.Action(o.scriptAction or "none")
    if action and action.name and not M.Scripts.Clean(o.scriptName) then
      return L:Get("macros.buildlogic.enter_a_name_for_the_utility_action.ef19d1")
    end
  end
  if multi and not (o.spell or ""):match("%S") and not (scripts and o.scriptLine) then
    return L:Get("macros.actions.missing")
  end
  if M.Ranks.Supported() and (o.verb or "cast") == "cast" and (o.rank or "") ~= "" and not Rank(o.rank) then
    return L:Get("macros.actions.rank")
  end
  if o.alt and o.altDo == "rank" and (o.verb == "use" or not Rank(o.altRank)) then
    return L:Get("macros.actions.rank")
  end
  if o.alt and o.altDo == "spell" and not (o.altSpell or ""):match("%S") then
    return L:Get("macros.actions.alt")
  end
  if o.verb == "castsequence" and (o.resetSeconds or "") ~= "" then
    local seconds = tonumber(o.resetSeconds)
    if not seconds or seconds ~= seconds or seconds < 1 or seconds == math.huge then
      return L:Get("macros.steps.seconds")
    end
  end
end

function Panel.CheckActions(result)
  local multi, scripts = #Panel.actions > 1, Host.On("scriptMacros")
  for i, o in ipairs(Panel.actions) do
    local message = Problem(o, multi, scripts)
    if message then
      if multi then message = L:Format("macros.actions.error", { index = i, message = message }) end
      result.errors = result.errors + 1
      result.problems[#result.problems + 1] = { level = "error", line = 0, text = message }
    end
  end
end
