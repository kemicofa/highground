local _, ns = ...
local M, Panel = ns.Macros, ns.Macros.BuildPanel
local Host = M.Host
local Kit, L, Localization = Host.Kit, Host.Messages, Host.Localization

-- The list field remains the source of truth for typing, pasting and
-- suggestions. Unlike Host.Split this preserves empty steps during edits.
local function Steps(o)
  local list = {}
  for part in ((o.spell or "") .. ","):gmatch("([^,]*),") do
    list[#list + 1] = Host.Trim(part)
  end
  return list
end

local function Set(list, i, focus)
  local p, o = Panel.frame, Panel.opts
  Kit.Dropdown.Hide()
  p.spell:ClearFocus()
  p.stepSpell:ClearFocus()
  o.step = i
  local text = table.concat(list, ", ")
  if text ~= o.spell then p.spell:SetText(text) else Panel.Update() end
  if focus then p.stepSpell:SetFocus() end
end

local function Add()
  local list = Steps(Panel.opts)
  for i, part in ipairs(list) do
    if part == "" then return Set(list, i, true) end
  end
  list[#list + 1] = ""
  Set(list, #list, true)
end

local function Move(delta)
  local o = Panel.opts
  local list, i = Steps(o), o.step
  if not list[i + delta] then return end
  list[i], list[i + delta] = list[i + delta], list[i]
  Set(list, i + delta)
end

local function Remove()
  local o = Panel.opts
  local list, i = Steps(o), o.step
  if #list == 1 then return end
  o.removedStep = { index = i, spell = table.remove(list, i) }
  Set(list, math.min(i, #list))
end

local function Undo()
  local o = Panel.opts
  local r = o.removedStep
  if not r then return end
  o.removedStep = nil
  local list = Steps(o)
  local index = math.min(r.index, #list + 1)
  table.insert(list, index, r.spell)
  Set(list, index)
end

function Panel.StepList(p)
  local g = Panel.Group(p, "macros.steps.title")
  p.stepsGroup = g
  g.hidden, g.contentHeight = true, 214
  p.steps = Kit.Select(g.body, { width = 260, menu = true, onChange = function(_, i)
    p.stepSpell:ClearFocus()
    Panel.opts.step = i
    Panel.RefreshSteps(p, Panel.opts, true)
  end })
  Panel.At(p, p.steps, g.body, 0, 0, "full", 32)
  local field = Kit.Input(g.body, 260, "")
  p.stepSpell = Panel.At(p, field, g.body, 0, 62, "full", 32)
  p.inputs[#p.inputs + 1] = field
  Localization.Bind(field.caption, "macros.steps.spell")
  field:HookScript("OnEditFocusGained", Panel.RevealField)
  Kit.OnTextChange(field, function(self)
    if Panel.loading or Panel.updating or g.hidden or p.syncingStep then return end
    local o = Panel.opts
    local list = Steps(o)
    list[o.step] = self:GetText()
    p.spell:SetText(table.concat(list, ", "))
  end)
  M.Suggest.Attach(field, M.Suggest.SpellProvider)
  local button = Panel.ActionButton
  p.addStep = button(p, g, "macros.steps.add", 0, 102, Add)
  p.removeStep = button(p, g, "macros.actions.remove", "half", 102, Remove)
  p.moveStepUp = button(p, g, "macros.actions.up", 0, 142, function() Move(-1) end)
  p.moveStepDown = button(p, g, "macros.actions.down", "half", 142, function() Move(1) end)
  p.restoreStep = button(p, g, "macros.actions.undo", 0, 182, Undo)
end

function Panel.RefreshSteps(p, o, shown)
  p.stepsGroup.hidden = not shown
  if not shown then return end
  local list, choices = Steps(o), p.steps.choices
  for i, name in ipairs(list) do Panel.ActionChoice(choices, i, #list, name) end
  for i = #choices, #list + 1, -1 do choices[i] = nil end
  o.step = math.min(#list, o.step or 1)
  p.steps:SetChoices(choices)
  p.steps:SetValue(o.step, true)
  p.syncingStep = true
  if Host.Trim(p.stepSpell:GetText()) ~= list[o.step] then p.stepSpell:SetText(list[o.step]) end
  p.syncingStep = nil
  p.removeStep:SetEnabled(#list > 1)
  p.moveStepUp:SetEnabled(o.step > 1); p.moveStepDown:SetEnabled(o.step < #list)
  p.restoreStep:SetShown(o.removedStep ~= nil)
  p.stepsGroup.contentHeight = o.removedStep and 214 or 174
end
