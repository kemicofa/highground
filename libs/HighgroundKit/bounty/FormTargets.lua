local _, ns = ...
local B, Kit, Core = ns.Bounty, ns.Kit, ns.Core
local F, P, W = B.Form, B.Public, B.Widgets

-- Only the terms the author reviewed matter. A sighting or a new portrait
-- can update the record without invalidating the open form.
local fields = { "id", "revision", "name", "state", "by", "at", "gold", "note", "killsRequired", "killMethods",
  "expiresAt", "potID", "publicID", "organization" }
function F.Baseline(source)
  local saved = { scope = P.Scope(), owner = B.Me() }
  if source then
    for _, key in ipairs(fields) do saved[key] = source[key] end
  end
  return saved
end

function F.ChangedEntry(saved, current, name)
  if not saved or saved.scope ~= P.Scope() or saved.owner ~= B.Me() then return true end
  if not current then return saved.name ~= nil and (not name or B.Key(saved.name) == B.Key(name)) end
  for _, key in ipairs(fields) do
    if saved[key] ~= current[key] then return true end
  end
  return false
end

function F.Changed(w, name)
  return F.ChangedEntry(w.baseline, P.Own(name) or B.GuildSource(name) or B.Personal()[B.Key(name)], name)
end

-- Keep at most three candidates, including when a full journal contains
-- multiple spellings of the same player. Never sort or edit saved records.
local function Offer(rows, name, class, last, me, private)
  if #rows == 3 and last < rows[3].last then return end
  name = P.Name(name)
  if not name then return end
  local key = B.TargetKey(name)
  if key == me or private and private[B.Key(name)] then return end
  for i, old in ipairs(rows) do
    if old.key == key then
      if old.last >= last then return end
      table.remove(rows, i)
      break
    end
  end
  local at = #rows + 1
  for i, old in ipairs(rows) do
    if last > old.last or last == old.last and key < old.key then at = i; break end
  end
  if at <= 3 then
    table.insert(rows, at, { name = name, key = key, class = class, last = last })
    rows[4] = nil
  end
end

local function Recent(w)
  local rows, H = {}, ns.NearbyHistory
  if w.preview then
    if ns.Nearby and ns.Nearby.Samples then
      for _, e in ipairs(ns.Nearby.Samples(GetTime(), true)) do
        if e.personalLast then Offer(rows, e.name, e.class, e.personalLast) end
      end
    end
  elseif H and ns.Util.ModuleEnabled("nearby") and H.Enabled() then
    local me, private, now, all = B.TargetKey(B.Me()), B.Personal(), time(), H.All()
    local muted = {}
    for name, h in pairs(all) do
      if type(h) == "table" and h.muted then
        local key = B.TargetKey(name)
        if key then muted[key] = true end
      end
    end
    for name, h in pairs(all) do
      if type(h) == "table" and not h.muted and type(h.times) == "number" and h.times > 0
        and type(h.last) == "number" and h.last > 0 and h.last <= now
        and (#rows < 3 or h.last >= rows[3].last) and not muted[B.TargetKey(name)] then
        Offer(rows, name, h.class, h.last, me, private)
      end
    end
  end
  return rows
end

local function Select(button)
  local w = button.window
  if not button:IsVisible() or not button.player or w.step ~= 1 then return end
  F.SetName(w, button.player)
  w.name:ClearFocus()
  w.error:SetText("")
  F.UpdateTargets(w)
end

function F.CanQuick(w)
  if w.step ~= 1 or w.formMode ~= "personal" or w.suggestionTarget or w.baseline and w.baseline.name then return false end
  local state = w.preview and B.Preview.state
  if state and (state.editingSample or state.coachRole) then return false end
  for _, selected in pairs(w.selectedMethods) do if selected then return false end end
  return B.Terms.Gold(w.gold:GetText()) == 0 and w.note:GetText() == "" and B.TermsEditor.Count(w) == 1
end

local function Quick(button)
  local w = button.window
  if not button:IsVisible() or not F.CanQuick(w) then return end
  local err = F.ValidateStep(w, 2)
  if err then w.error:SetText(err); return end
  F.Save(w)
end

function F.BuildTargets(w, parent)
  w.recentLabel = ns.Theme.Text(parent, "caption", "textMuted")
  ns.Localization.Bind(w.recentLabel, "bounty.form.recent")
  w.recentIcon = W.Icon(parent, "recent", "gold", 16)
  w.recentIcon:SetPoint("RIGHT", w.recentLabel, "LEFT", -6, 0)
  w.recent = {}
  for i = 1, 3 do
    local button = Kit.Button(parent, "", 156, 36, { onClick = Select })
    button.window = w
    button.icon = button:CreateTexture(nil, "OVERLAY")
    button.fallback = W.Icon(button, "target")
    button.label:SetJustifyH("LEFT")
    button.label:SetJustifyV("MIDDLE")
    button.label:SetWordWrap(false)
    Kit.Tooltip(button, function() return { Core.DisplayName(button.player, true), ns.Locale:Get("bounty.form.recent_hint") } end)
    w.recent[i] = button
  end
  w.quick = ns.Localization.Bind(Kit.Button(w, "", 240, 36, { onClick = Quick }), "bounty.form.quick")
  w.quick.window = w
  W.ButtonIcon(w.quick, "track", "gold")
  Kit.Tooltip(w.quick, function() return { w.quick.label:GetText(), ns.Locale:Get("bounty.form.quick_hint") } end)
end

function F.LoadTargets(w)
  local rows = Recent(w)
  w.recentCount = #rows
  for i, button in ipairs(w.recent) do
    local row = rows[i]
    button.player, button.key = row and row.name, row and row.key
    button:SetText(row and Core.DisplayName(row.name) or "")
    button.fallback:SetShown(not Kit.ClassIcon(button.icon, row and row.class))
  end
end

-- Keystrokes update only the selection. Wallet and board scans wait until
-- the reward step or an explicit save.
function F.UpdateTargets(w)
  if not w.quick or w.step ~= 1 then return end
  local name = P.Name(F.Name(w))
  local key = name and B.TargetKey(name)
  w.quick:SetEnabled(key ~= nil and (w.preview or key ~= B.TargetKey(B.Me())))
  for _, b in ipairs(w.recent) do
    local selected = key ~= nil and key == b.key
    if selected ~= b.selected then
      b.selected = selected
      Kit.Paint(b, selected and "selected" or "surface")
    end
  end
end

function F.LayoutTargets(w, width, scale, y)
  local count = w.step == 1 and w.recentCount or 0
  w.recentLabel:SetShown(count > 0)
  w.recentIcon:SetShown(count > 0)
  if count > 0 then
    Kit.Place(w.recentLabel, "TOPLEFT", w.fields.body, "TOPLEFT", 22, -y)
    y = y + math.max(16, w.recentLabel:GetStringHeight()) + 8
  end
  local gap, height = 8, math.ceil(36 * scale)
  local columns = math.max(1, math.min(count, math.floor((width + gap) / (150 * scale + gap))))
  local span = (width + gap) / columns
  for i, button in ipairs(w.recent) do
    button:SetShown(i <= count)
    if i <= count then
      local x = (i - 1) % columns * span
      local top = y + math.floor((i - 1) / columns) * (height + gap)
      Kit.Place(button, "TOPLEFT", w.fields.body, "TOPLEFT", x, -top, span - gap, height)
      local size = math.floor(height * 0.6)
      Kit.Place(button.icon, "LEFT", button, "LEFT", 10, 0, size, size)
      button.fallback:SetAllPoints(button.icon)
      Kit.Place(button.label, "LEFT", button, "LEFT", size + 18, 0, span - gap - size - 28, height)
    end
  end
  F.UpdateTargets(w)
  if count > 0 then y = y + math.ceil(count / columns) * (height + gap) + 6 end
  return y
end

-- Keep both paths reachable without scrolling through the audience copy.
-- Long translations get a separate row above the regular footer.
function F.LayoutQuick(w, scale)
  w.quick:SetShown(F.CanQuick(w))
  if not w.quick:IsShown() then return 0 end
  local width, h = w:GetWidth() - 48, 32 * scale
  local span = math.min(width, Kit.LabelWidth(w.quick, 164 * scale))
  local stack = w.action:GetWidth() + w.cancel:GetWidth() + span + 32 > width
  local x = stack and -24 or -38 - w.action:GetWidth()
  Kit.Place(w.quick, "BOTTOMRIGHT", w, "BOTTOMRIGHT", x, stack and 32 + h or 22, span, h)
  W.FitIcon(w.quick)
  return stack and h + 10 or 0
end
