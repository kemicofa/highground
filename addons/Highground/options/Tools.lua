local _, ns = ...
local O, C, Kit, Theme = ns.Options, ns.CommandCatalog, ns.Kit, ns.Theme

local function Available(row)
  return ns.OptionAvailable(row) and (row.owner == "shared" or ns.Modules.Active(row.owner))
end
local function Run(row, message)
  if not Available(row) then
    if row.owner ~= "shared" then ns.Modules.Require(row.owner) end
    return false, ns.Locale:Get("highground.tools.this_command_is_unavailable.f5762b")
  end
  -- The form validates once before closing. A row without a form has
  -- no arguments, so its registered command is already complete.
  SlashCmdList.HIGHGROUND(message or row.command)
  return true
end

-- A bounded, reused form supplies labeled arguments, never a raw slash box.
local form
local function Values()
  local values = {}
  for i, field in ipairs(form.row.fields or {}) do
    local control = form.fields[i]
    if field.choices then values[i] = control.select:GetValue()
    else values[i] = control.input:GetText() end
  end
  return values
end

local function Paragraph(text, y, width)
  Kit.Place(text, "TOPLEFT", form, "TOPLEFT", 24, -y)
  text:SetWidth(width); text:SetHeight(0)
  local height = math.ceil(text:GetStringHeight()) + 2
  text:SetHeight(height)
  return y + height
end

local function Layout()
  form:LayoutHeader()
  local width = form:GetWidth() - 48
  local y = Paragraph(form.note, form.head:GetHeight() + 18, width) + 18
  for i, field in ipairs(form.row.fields or {}) do
    local control = form.fields[i]
    y = Paragraph(control.label, y, width) + 8
    local widget = field.choices and control.select or control.input
    Kit.Place(widget, "TOPLEFT", form, "TOPLEFT", 24, -y, width, widget:GetHeight())
    y = y + widget:GetHeight() + 16
  end
  y = Paragraph(form.status, y, width)
  Kit.FitButton(form.apply, 180)
  Kit.FitButton(form.cancel, 120)
  form:SetHeight(math.max(300, y + 72))
end

local function Edited()
  if not form.problem then return end
  form.problem = nil
  form.status:SetText("")
end

local function Field(i)
  if form.fields[i] then return form.fields[i] end
  local control = { label = Kit.Paragraph(form), input = Kit.Input(form, 530, "", { onChange = Edited }) }
  control.select = Kit.Select(form, { width = 530, menu = true, onChange = Edited,
    prompt = function()
      return ns.Locale:Format("highground.commands.choose_field_label.106807", { field_label = control.label:GetText() })
    end })
  form.fields[i] = control
  return control
end

-- Opening starts a fresh draft. Relabeling the active draft keeps authored
-- text and selection keys, including an explicit prompt for a removed key.
local function Refresh(opening, problem)
  local row = form.row
  if not Available(row) then form:Hide(); return end
  local enabled = true
  form:SetTitle(C.Label(row))
  form.note:SetText(C.Description(row) .. (row.confirm and "\n\n" .. row.confirm or ""))
  ns.Localization.Bind(form.apply, row.confirm and "highground.tools.confirm.04a212" or "highground.profiles.apply.cfea41")
  if opening then
    Edited()
    for _, field in ipairs(form.fields) do
      field.label:Hide(); field.input:ClearFocus(); field.input:Hide(); field.select:Hide()
    end
  end
  for i, field in ipairs(row.fields or {}) do
    local control = Field(i)
    ns.Localization.BindField(control.label, field, "label")
    control.label:Show()
    local current = opening and field.current and field.current()
    local choices = C.Choices(field)
    if choices then
      control.input:Hide()
      control.select:SetChoices(choices, opening)
      if opening then
        control.select:SetValue(current or field.default or choices[1] and choices[1].key, true)
      end
      control.select:SetEnabled(#choices > 0)
      control.select:Show()
      if #choices == 0 then enabled = false end
    else
      control.select:Hide()
      if opening then control.input:SetText(tostring(current or field.default or "")) end
      control.input:Show()
    end
  end
  if form.problem and not problem then
    local _, translated = C.Format(row, Values())
    problem = translated
  end
  form.problem = problem
  form.status:SetText(form.problem or "")
  form.apply:SetEnabled(enabled)
  if form:IsVisible() then Layout() end
end

local function Apply()
  if not form:IsVisible() or not form.apply:IsEnabled() then return end
  local selected = form.row
  if not Available(selected) then
    form:Hide()
    if selected.owner ~= "shared" then ns.Modules.Require(selected.owner) end
    return
  end
  local message, problem = C.Format(selected, Values())
  -- Dynamic choices can change while a dialog is open. Refresh the list on
  -- failure without silently picking a replacement or validating twice.
  if not message then Refresh(false, problem); return end
  -- Close before dispatch so a command can open its own review dialog.
  form:Hide()
  local ok, err = Run(selected, message)
  if not ok then ns.Util.Say(err) end
end

local function Form(row)
  if not form then
    form = Kit.Dialog("HighgroundCommandForm", { title = ns.Locale:Get("highground.tools.command_controls.c26067"),
      titleRole = "title", wrapTitle = true, width = 610, height = 420, child = true })
    O.commandForm = form
    form.fields = {}
    form.note = Kit.Paragraph(form)
    form.status = Kit.Paragraph(form, "body", "warning")
    form.apply = Kit.Button(form, "", 180, 34, { onClick = Apply })
    form.apply:SetPoint("BOTTOMRIGHT", -24, 20)
    form.cancel = ns.Localization.Bind(Kit.Button(form, "", 120, 34, { onClick = function() form:Hide() end }), "highground.root.cancel.77dfd2")
    form.cancel:SetPoint("RIGHT", form.apply, "LEFT", -12, 0)
    -- Native text can measure as zero before the dialog is visible.
    form:HookScript("OnShow", Layout)
    form:HookScript("OnHide", function()
      for _, field in ipairs(form.fields) do if field.input:IsShown() then field.input:ClearFocus() end end
    end)
    Kit.OnLocale(form, function() if form:IsVisible() then Refresh(false) end end)
    ns.Core.OnFontScaleChange(function() if form:IsVisible() then Layout() end end)
  end
  form.row = row
  Refresh(true)
  Kit.Windows.Show(form)
end

function O.OpenCommand(row)
  if not Available(row) then
    if row.owner ~= "shared" then ns.Modules.Require(row.owner) end
    return
  end
  if row.ui.tool then return O.OpenTool(row.ui.tool, row.ui.toolArg) end
  if row.ui.page then return ns.Hub.Open(row.ui.page) end
  if row.fields or row.confirm then return Form(row) end
  return Run(row)
end

local function Build(page, owner)
  local entries = {}
  page.commandRows = {}
  for _, group in ipairs(C.groups) do
    if not owner or group.owner == owner then
      if not owner then
        local heading = Theme.Text(page.child, "heading", "accent")
        ns.Localization.BindField(heading, group, "label"); heading:SetJustifyH("LEFT"); heading:SetWordWrap(true)
        entries[#entries + 1] = { heading = heading }
      end
      for _, row in ipairs(group.commands) do
        if ns.OptionAvailable(row) then
          local syntax = row[1]:gsub("|", "||") -- shown as text, not escape codes
          local function tooltip()
            local lines = { { syntax, "gold", true }, C.Description(row) }
            if #(row.aliases or {}) > 0 then lines[#lines + 1] = ns.Locale:Format("highground.tools.also_hg_value2.5bdb3e", { value2 = table.concat(row.aliases, ", /hg ") }) end
            lines[#lines + 1] = C.Label(row)
            return lines
          end
          local actionKey = row.confirm and "highground.tools.review.ce9d6d" or (row.ui.page or row.ui.tool or row.fields)
            and "shared.actionrow.open.cf9b77" or "highground.tools.run.b1b392"
          local action = ns.Locale:Get(actionKey)
          local short = row.usage and ("/hg " .. row.command .. " …")
          local frame = Kit.ActionRow(page.child, { label = syntax, shortLabel = short, detail = C.Description(row), action = action,
            role = "code", color = "gold", tooltip = tooltip, onClick = function() O.OpenCommand(row) end })
          if row.descriptionKey then ns.Localization.Bind(frame.detail, row.descriptionKey) end
          ns.Localization.Bind(frame.button, actionKey)
          local item = { frame = frame, code = frame.label, description = frame.detail, button = frame.button, definition = row }
          entries[#entries + 1] = item
          page.commandRows[#page.commandRows + 1] = item
        end
      end
    end
  end
  function page.LayoutCommands()
    if page.layingOutCommands then return end
    page.layingOutCommands = true
    local y, width = 8, math.max(1, page.child:GetWidth() - 48)
    for _, item in ipairs(entries) do
      if item.heading then
        item.heading:SetPoint("TOPLEFT", 24, -y); item.heading:SetPoint("TOPRIGHT", -24, -y)
        local height = math.max(24, item.heading:GetStringHeight())
        item.heading:SetHeight(height); y = y + height + 16
      else
        Kit.Place(item.frame, "TOPLEFT", page.child, "TOPLEFT", 24, -y)
        local height = item.frame:Layout(width)
        item.button:SetEnabled(Available(item.definition))
        y = y + height + Theme.Space("sm")
      end
    end
    page.child:SetHeight(y + 16)
    page.layingOutCommands = nil
  end
  page.child:HookScript("OnSizeChanged", page.LayoutCommands)
  page.frame:HookScript("OnShow", page.LayoutCommands)
  ns.Core.OnFontScaleChange(function() if page.frame:IsVisible() then page.LayoutCommands() end end)
  Kit.OnLocale(page, function(self) if self.frame:IsVisible() then self.LayoutCommands() end end) -- after MakePage's title refresh
  page.LayoutCommands()
end

local function Page(key, owner)
  local page = O.MakePage(key)
  page.commands = {}
  for _, row in ipairs(C.commands) do
    if row[2] and (not owner or row.owner == owner) and ns.OptionAvailable(row) then page.commands[#page.commands + 1] = row[1] end
  end
  page.build = function() Build(page, owner) end
  return page
end
O.tools = Page("tools")
for _, module in ipairs(ns.Modules.list) do Page(O.addonPages[module.key].commands, module.key) end
