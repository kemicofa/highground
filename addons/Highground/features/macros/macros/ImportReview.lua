local _, ns = ...
local Locale, Localization = ns.Macros.Host.Messages, ns.Macros.Host.Localization
local M = ns.Macros
local H, S = M.Host, M.Share

local function Literal(text) return (text:gsub("|", "||")) end
local function Selected(d) return d.action ~= "skip" and d.action ~= "saved" end

function S.Plan(list, scope, decisions)
  local batch = {}
  local out, names, counts = {}, {}, { general = 0, character = 0 }
  for i, entry in ipairs(list) do
    local d = decisions and decisions[i] or { action = "replace" }
    if Selected(d) then
      local name = H.Trim(d.action == "rename" and (d.name or "") or entry.name)
      local character = scope == nil and entry.perCharacter or scope == true
      local tab = character and "character" or "general"
      if not M.ValidName(name) then return nil, Locale:Get("macros.name.limit"), i end
      local identity = tab .. ":" .. name
      if names[identity] then return nil, Locale:Format("macros.importreview.duplicate_import_name_name.8c512c", { name = Literal(name) }), i end
      names[identity] = true
      local check = M.Analyze(entry.body)
      if (check.errors > 0 and entry.body ~= "") or #entry.body > M.BODY_MAX then return nil, Locale:Format("macros.importreview.name_fix_its_errors_or_skip_this.9dc680", { name = Literal(name) }), i end
      local old, readable = M.Unique(name, character, batch)
      if not readable then return nil, Locale:Format("macros.save.unverified", { name = Literal(name) }), i end
      local expected = old and old.body or false
      if d.action == "rename" and old then return nil, Locale:Format("macros.importreview.name_already_exists_choose_another_name_or.626b5a", { name = Literal(name) }), i end
      if d.action ~= "rename" and entry.expected ~= nil and entry.expected ~= expected then
        return nil, Locale:Format("macros.save.changed", { name = Literal(name) }), i
      end
      if not old then counts[tab] = counts[tab] + 1 end
      out[#out + 1] = { source = i, name = name, body = entry.body, perCharacter = character, expected = expected }
    end
  end
  local general, character, maxGeneral, maxCharacter = M.Limits()
  if general + counts.general > maxGeneral or character + counts.character > maxCharacter then return nil, Locale:Get("macros.importreview.not_enough_macro_slots_skip_entries_or.01c847") end
  if #out == 0 then return nil, Locale:Get("macros.importreview.every_entry_is_skipped.7894bb") end
  return out
end

-- Keep labels separate from action keys. A completed write is never a
-- candidate for a second save, even when its slot has since moved.
local function Label(m, d)
  if d.action == "saved" then return Locale:Get("macros.importreview.saved") end
  if d.action == "skip" then return Locale:Get("macros.importreview.skip.3da474") end
  if d.action == "rename" then return Locale:Get("macros.importreview.rename.d3f4cb") end
  if m.expected ~= false then return Locale:Get("macros.importreview.replace") end
  return Locale:Get("macros.importreview.add")
end

local function Row(i, m, d)
  local name, tab = Literal(d.name or m.name), M.TabName(m.target)
  local state = Label(m, d)
  local rename = d.name and d.name ~= m.name
  local title = rename and Literal(m.name) .. " → " .. name or name
  local detail = { title, tab .. " · " .. state }
  if d.failure then detail[#detail + 1] = Literal(d.failure) end
  if not m.readable and not rename then
    detail[#detail + 1] = Locale:Format("macros.save.unverified", { name = Literal(m.name) })
  end
  if m.expected and not rename then
    detail[#detail + 1] = "\n" .. Locale:Format("macros.backups.value1_macro_value3_before_value5_after_e.2ac14a", {
      value1 = tab, value3 = "", value5 = Literal(m.expected), e_after_body = Literal(m.body),
    })
  else
    detail[#detail + 1] = "\n" .. Literal(m.body)
  end
  detail[#detail + 1] = "\n" .. S.CheckText(m.check, d.name or m.name)
  for _, p in ipairs(m.check.problems or {}) do
    local prefix = p.line > 0 and Locale:Format("macros.buildlogic.line_pr_line.145e5b", { pr_line = p.line }) or ""
    detail[#detail + 1] = prefix .. Literal(p.text)
  end
  return { key = i, title = name, summary = tab .. " · " .. state, detail = table.concat(detail, "\n") }
end

local function Decide(i, decision)
  S.decisions[i] = decision
  S.rows[i] = Row(i, S.reviewList[i], decision)
end

local function Editable(e)
  return e and S.decisions[e.key].action ~= "saved"
end

local function UseName()
  local win = S.rename
  local index = win.index
  local m = S.reviewList[index]
  if not m or win.source ~= m or S.decisions[index].action == "saved" then return end
  local name = H.Trim(win:GetText())
  if not M.ValidName(name) then
    return win:SetStatus(Locale:Get("macros.name.limit"), "danger")
  end
  for i, d in ipairs(S.decisions) do
    local other = S.reviewList[i]
    if i ~= index and d.action ~= "skip" and m.target == other.target and name == (d.name or H.Trim(other.name)) then
      return win:SetStatus(Locale:Format("macros.importreview.duplicate_import_name_name.8c512c", { name = Literal(name) }), "danger")
    end
  end
  local old, readable = M.Unique(name, m.target)
  if not readable then return win:SetStatus(Locale:Format("macros.save.unverified", { name = Literal(name) }), "danger") end
  if old then
    return win:SetStatus(Locale:Format("macros.importreview.name_already_exists_choose_another_name_or.626b5a", {
      name = Literal(name),
    }), "danger")
  end
  Decide(index, { action = "rename", name = name })
  win:Hide()
end

local function Rename(e)
  if not S.rename then
    S.rename = H.Kit.CopyBox(H.PREFIX .. "MacroRename", { width = 560, height = 300, strata = "FULLSCREEN_DIALOG",
      buttons = { { key = "save", label = Locale:Get("macros.importreview.use_name.e8e838"), onClick = UseName } } })
    Localization.Bind(S.rename.actions.save, "macros.importreview.use_name.e8e838")
    H.Kit.OnLocale(S.rename, function(w)
      w:SetTitle(Locale:Get("macros.importreview.import_as.ebe195"))
      w.hint:SetText(Locale:Get("macros.importreview.choose_an_unused_macro_name.b58560"))
    end)
    S.FitBox(S.rename, { S.rename.actions.save })
  end
  S.rename.index, S.rename.source = e.key, S.reviewList[e.key]
  S.rename:SetFrameLevel(S.review:GetFrameLevel() + 10)
  S.rename:Open(Locale:Get("macros.importreview.import_as.ebe195"), Locale:Get("macros.importreview.choose_an_unused_macro_name.b58560"),
    S.decisions[e.key].name or S.rename.source.name, true)
end

local function ImportLabel()
  local pending = 0
  for _, d in ipairs(S.decisions) do
    if Selected(d) then pending = pending + 1 end
  end
  return Locale:Get("macros.importreview.import_selected.7fb57e") .. " (" .. pending .. ")"
end

-- Show the first problem even if a filter or page hides the entry.
local function ShowProblem(index)
  if not index then return end
  local page = S.review.visible
  S.review:ResetNavigation({ selected = index, offset = math.floor((index - 1) / page) * page })
end

local function Apply()
  local plan, err, failed = S.Plan(S.reviewList, S.scope, S.decisions)
  if not plan then ShowProblem(failed); return false, err end
  local ok, why = S.Import(S.scope, plan, function(m, saved, message)
    if saved then
      Decide(m.source, { action = "saved", name = m.name })
    else
      local decision = S.decisions[m.source]
      decision.failure = message
      Decide(m.source, decision)
      failed = failed or m.source
    end
  end)
  if ok then
    S.review:Hide()
    return true, Locale:Get("macros.importreview.selected_macros_imported_backups_are_in_history.a45d74")
  end
  ShowProblem(failed)
  return false, why or Locale:Get("macros.importreview.import_failed_check_chat_for_details.d3c67c")
end

local dirty
local function RefreshRows()
  if not S.review:IsShown() then dirty = true; return end
  if not S.reviewList then return end
  dirty = nil
  for i, m in ipairs(S.reviewList) do
    if m.locale ~= Locale:GetLocale() then
      m.check, m.locale = M.Analyze(m.body), Locale:GetLocale()
    end
    S.rows[i] = Row(i, m, S.decisions[i])
  end
  S.review:Refresh()
end

function S.Review(scope)
  local source = S.window
  if not source or not source.list or source.mode ~= "import" then return end
  S.scope, S.decisions, S.reviewList, S.rows = scope, {}, {}, {}
  local batch = {}
  if S.rename then S.rename:Hide() end
  for i, m in ipairs(source.list) do
    local target = scope == nil and m.perCharacter or scope == true
    local old, readable = M.Unique(H.Trim(m.name), target, batch)
    -- Compile once at paste time and recheck all chosen entries in Plan.
    -- Selection, search and pagination only read the cached presentation.
    local check = source.checks and source.checks[i]
    if not check or check.body ~= m.body or check.locale ~= Locale:GetLocale() then check = M.Analyze(m.body) end
    S.reviewList[i] = { name = m.name, body = m.body, perCharacter = m.perCharacter, target = target,
      expected = old and old.body or false, readable = readable, check = check, locale = Locale:GetLocale() }
    Decide(i, { action = (old or not readable) and "skip" or "replace" })
  end
  if not S.review then
    S.review = H.Kit.Browser(H.PREFIX .. "MacroReview", {
      title = Locale:Get("macros.importreview.review_macro_import.debd35"), strata = "FULLSCREEN_DIALOG", child = true,
      width = 970, header = 92, listRatio = 0.46, fitActions = true,
      hint = Locale:Get("macros.importreview.existing_names_start_skipped_choose_replace_skip.a5a342"),
      data = function() return S.rows end,
      actions = {
        { label = Locale:Get("macros.importreview.skip.3da474"), enabled = Editable,
          run = function(e) Decide(e.key, { action = "skip" }) end },
        { label = Locale:Get("macros.importreview.replace_add.6f9985"), enabled = Editable,
          run = function(e) Decide(e.key, { action = "replace" }) end },
        { label = Locale:Get("macros.importreview.rename.d3f4cb"), enabled = Editable, run = Rename },
        { label = ImportLabel(), text = ImportLabel, always = true, run = Apply },
      },
    })
    Localization.Bind(S.review.actions[1], "macros.importreview.skip.3da474")
    Localization.Bind(S.review.actions[2], "macros.importreview.replace_add.6f9985")
    Localization.Bind(S.review.actions[3], "macros.importreview.rename.d3f4cb")
    H.Theme.OnChange(RefreshRows)
    S.review:HookScript("OnShow", function() if dirty then RefreshRows() end end)
    H.Kit.OnLocale(S.review, function(w)
      w:SetTitle(Locale:Get("macros.importreview.review_macro_import.debd35"))
      w:SetSub(Locale:Get("macros.importreview.existing_names_start_skipped_choose_replace_skip.a5a342"))
      RefreshRows()
    end)
  end
  S.review:SetFrameLevel(source:GetFrameLevel() + 10)
  S.review:ResetNavigation()
  S.review:Open()
end
