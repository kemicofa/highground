local _, ns = ...
local Locale, Localization = ns.Macros.Host.Messages, ns.Macros.Host.Localization
local Macros = ns.Macros
local Host = Macros.Host
local Theme, Kit, Codec = Host.Theme, Host.Kit, Host.Codec
local Share = {}
Macros.Share = Share

---------------------------------------------------------------------------
-- Sharing macros as one base64 string (like profiles):
--   base64("WBM1;" .. entries joined by ";"), entry = b64(name):c|g:b64(body)
-- Import previews every macro, compiled, before writing any of them.
---------------------------------------------------------------------------
local PREVIEW_H = 136 -- scrollable check results under the pasted string

function Share.Encode(list)
  local parts = { Host.SHARE_TAG }
  for _, m in ipairs(list) do
    parts[#parts + 1] = Codec.Encode64(m.name) .. ":" .. (m.perCharacter and "c" or "g") .. ":" .. Codec.Encode64(m.body or "")
  end
  return Codec.Encode64(table.concat(parts, ";"))
end

-- list or nil, error.
function Share.Decode(text)
  if type(text) ~= "string" or #text > 131072 then return nil, Locale:Get("macros.share.macro_string_is_too_large.72161e") end
  local raw, tag = Codec.Decode64(text), Host.SHARE_TAG
  if not raw or not (raw == tag or raw:sub(1, #tag + 1) == tag .. ";") then return nil, Locale:Get("macros.share.not_a_highground_macro_string.ec6315") end
  -- Parse the header once. A repeated header or an empty record means
  -- the pasted export is incomplete, even if some entries still decode.
  local list = {}
  for token in raw:gmatch(";([^;]*)") do
    local name, scope, body = token:match("^([^:]*):([cg]):([^:]*)$")
    name = name and Codec.Decode64(name)
    body = body == "" and "" or (body and Codec.Decode64(body))
    if not (name and body) or name == "" or name:find("%c") or body:find("%z") then
      return nil, Locale:Get("macros.share.damaged_macro_entry.193bf3")
    end
    list[#list + 1] = { name = name, body = body, perCharacter = scope == "c" }
  end
  if #list == 0 then return nil, Locale:Get("macros.share.no_macros_in_this_string.8fd8f9") end
  return list
end

-- Fit the paste and rename windows to the translated buttons and wrapped
-- hint. The code box, status and preview each keep their own space.
function Share.FitBox(w, actions)
  local bar = Kit.Toolbar(w, { items = actions, minWidth = 100, gap = 8, align = "RIGHT" })
  bar:SetPoint("BOTTOMRIGHT", -16, 16)
  w.hint:SetWordWrap(true)
  w.status:ClearAllPoints()
  w.status:SetWidth(w:GetWidth() - 32)
  w.status:SetWordWrap(true)
  local function Layout()
    if not w:IsShown() then return end
    local close = Kit.FitButton(w.done, 84)
    local height = math.max(w.done:GetHeight(), bar:Layout(w:GetWidth() - close - 48))
    local below = height + 26
    Kit.Place(w.status, "BOTTOMLEFT", w, "BOTTOMLEFT", 16, below)
    w.well:ClearAllPoints()
    w.well:SetPoint("TOPLEFT", w.hint, "BOTTOMLEFT", 0, -10)
    w.well:SetPoint("BOTTOMRIGHT", -16, below + Kit.Scale(42))
    if w.previewScroll then w.previewScroll:Refresh() end
  end
  w:HookScript("OnShow", Layout)
  w:HookScript("OnHide", function() w.box:ClearFocus() end)
  Kit.OnLocale(w, Layout)
  Host.OnFontScaleChange(Layout)
  Theme.OnChange(Layout)
  w.Fit = Layout
end

local win
local function Build()
  if win then return win end
  local function import(scope)
    return function() if Share.Review then Share.Review(scope) else Share.Import(scope) end end
  end
  -- Right to left from the bottom right corner: As exported, To Character, To General.
  win = Kit.CopyBox(Host.PREFIX .. "MacroShare", { width = 700, height = 510, strata = "FULLSCREEN_DIALOG",
    savedKey = "macroShare", point = { "CENTER", "CENTER", 0, 40 },
    below = PREVIEW_H,
    buttons = {
      { key = "toGeneral", label = Locale:Get("macros.share.to_general.1d15f2"), onClick = import(false) },
      { key = "toCharacter", label = Locale:Get("macros.share.to_character.ae05a0"), onClick = import(true) },
      { key = "asExported", label = Locale:Get("macros.share.as_exported.21c820"), onClick = import(nil) },
    } })
  Share.window = win
  Kit.OnTextChange(win.box, function() Share.Preview() end)
  Localization.Bind(win.actions.toGeneral, "macros.share.to_general.1d15f2")
  Localization.Bind(win.actions.toCharacter, "macros.share.to_character.ae05a0")
  Localization.Bind(win.actions.asExported, "macros.share.as_exported.21c820")
  Kit.OnLocale(win, function(w)
    if w.mode == "import" then
      w:SetTitle(Locale:Get("macros.share.import_macros.20d452"))
      w.hint:SetText(Locale:Get("macros.share.paste_a_highground_macro_string_ctrl_v.1eaed9"))
      Share.ShowChecks()
    elseif w.mode == "export" then
      w:SetTitle(Locale:Format("macros.share.export_value2.ffb182", { value2 = Host.Plural(w.exportCount, "MACRO") }))
      w.hint:SetText(Locale:Get("macros.share.ctrl_c_to_copy_then_paste_it.8be087"))
    end
  end)
  win.previewScroll = Kit.ScrollText(win.below, { role = "body", reserveGutter = true })
  win.previewScroll:SetAllPoints()
  win.preview = win.previewScroll.text
  Share.FitBox(win, { win.actions.toGeneral, win.actions.toCharacter, win.actions.asExported })
  return win
end

local function SetMode(w, mode)
  w.mode = mode
  for _, b in pairs(w.actions) do b:SetShown(mode == "import") end
  w.list, w.checks = nil, nil
  w.scroll:SetVerticalScroll(0)
  w.previewScroll:SetVerticalScroll(0)
end

function Share.ShowExport(list)
  local w = Build()
  SetMode(w, "export")
  w.exportCount = #list
  local names = {}
  for _, m in ipairs(list) do names[#names + 1] = m.name:gsub("|", "||") end
  w:Open(Locale:Format("macros.share.export_value2.ffb182", { value2 = Host.Plural(#list, "MACRO") }),
    Locale:Get("macros.share.ctrl_c_to_copy_then_paste_it.8be087"), Share.Encode(list), true)
  w.previewScroll:SetText(table.concat(names, ", "))
  w:Fit()
end

function Share.ShowImport()
  local w = Build()
  SetMode(w, "import")
  w:Open(Locale:Get("macros.share.import_macros.20d452"), Locale:Get("macros.share.paste_a_highground_macro_string_ctrl_v.1eaed9"), "")
  Share.Preview()
  w:Fit()
end

-- Import mode: decode and compile each macro as the text changes.
function Share.Preview()
  local w = win
  if not (w and w:IsShown() and w.mode == "import") then return end
  local text = w:GetText()
  w:SetStatus("")
  w.checks = nil
  w.previewScroll:SetVerticalScroll(0)
  local list, err
  if text ~= "" then list, err = Share.Decode(text) end
  w.list = list
  for _, b in pairs(w.actions) do b:SetEnabled(list ~= nil) end
  if not list then w.previewScroll:SetText(""); w:SetStatus(err, "danger"); return end
  w.checks = {}
  local batch = {}
  for i, m in ipairs(list) do
    local r = Macros.Analyze(m.body)
    -- Only a macro in the tab the line names is replaced (the review checks
    -- the chosen tab again).
    w.checks[i] = { name = m.name, perCharacter = m.perCharacter, body = m.body, locale = Locale:GetLocale(),
      errors = r.errors, warnings = r.warnings, problems = r.problems,
      exists = Macros.Unique(Host.Trim(m.name), m.perCharacter, batch) ~= nil }
  end
  Share.ShowChecks()
end

function Share.CheckText(c, name)
  if not Macros.ValidName(Host.Trim(name)) then return Theme.Hex("danger") .. Locale:Get("macros.name.limit") .. "|r" end
  local state = c.errors > 0 and Theme.Hex("danger") .. Host.Plural(c.errors, "error")
    or c.warnings > 0 and Theme.Hex("warning") .. Host.Plural(c.warnings, "warning")
    or Theme.Hex("success") .. Locale:Get("macros.share.ready")
  return state .. "|r"
end

-- Results of the last Preview, with inline state colours.
function Share.ShowChecks()
  local w = win
  if not (w and w.mode == "import" and w.list and w.checks) then return end
  local lines = {}
  for _, c in ipairs(w.checks) do
    local tab = Macros.TabName(c.perCharacter, true)
    lines[#lines + 1] = Locale:Format("macros.share.c_name_value2_state_value4.c1ed35", {
      c_name = c.name:gsub("|", "||"), value2 = tab, state = Share.CheckText(c, c.name),
      value4 = c.exists and Locale:Format("macros.share.replaces_your_c_exists_macro.147414", { c_exists = tab }) or "",
    })
  end
  w.previewScroll:SetText(table.concat(lines, "\n"))
end
Theme.OnChange(Share.ShowChecks)

local function Sentence(s) return Host.Text.UpperFirst(s) end

-- scope: nil = as exported, true = Character, false = General. Returns ok
-- and, on failure, the reason. Combat writes nothing; on any failure the
-- window stays open with the reasons.
function Share.Import(scope, plan, onResult)
  local w = win
  if not (w and w.mode == "import" and (plan or w.list)) then return false end
  if InCombatLockdown() then
    w:SetStatus(Sentence(Macros.CombatMessage()), "danger")
    return false, Sentence(Macros.CombatMessage())
  end
  if Share.Plan and not plan then
    local err
    plan, err = Share.Plan(w.list, scope)
    if not plan then w:SetStatus(err, "danger"); return false, err end
  end
  local done, failed, batch = 0, {}, {}
  for _, m in ipairs(plan or w.list) do
    local perCharacter = scope == nil and m.perCharacter or scope == true
    local ok, msg = Macros.Save(m.name, m.body, perCharacter, m.expected, batch)
    if onResult then onResult(m, ok, msg) end
    if ok then done = done + 1 else failed[#failed + 1] = (m.name .. ": " .. msg):gsub("|", "||") end
  end
  -- Keep the status readable on a partial batch. The review retains each
  -- failure with its own macro and takes the player to the first one.
  local failures = #failed > 1 and Host.Plural(#failed, "macro") or failed[1]
  local report = Locale:Format("macros.share.imported_value2_value3.240ae3", {
    value2 = Host.Plural(done, "macro"),
    value3 = failures and Locale:Format("macros.share.failed_value2.222bc6", { value2 = failures }) or "",
  })
  Host.Say(report)
  if Macros.Window.Refresh then Macros.Window.Refresh() end
  if #failed > 0 then
    w:SetStatus(Sentence(report), "danger")
    return false, Sentence(report)
  end
  Kit.Windows.Close(w)
  return true
end
