local _, ns = ...
local A, U, Theme, Core = ns.Arena, ns.Util, ns.Theme, ns.Core
local call, plain = U.call, U.value
A.ROW_H = 70
A.control, A.kicks = {}, {}

function A.BuildActivity(r)
  r.number = Theme.Text(r, "code", "accent")
  r.number:SetPoint("TOP", r.icon, "BOTTOM", 0, -3); r.number:SetText("A" .. r.index)
  r.cc = r:CreateTexture(nil, "OVERLAY"); r.cc:SetAllPoints(r.icon)
  r.ccCD = CreateFrame("Cooldown", nil, r, "CooldownFrameTemplate")
  r.ccCD:SetAllPoints(r.cc); r.ccCD:EnableMouse(false)
  r.ccText = Theme.Text(r, "label", "danger")
  r.ccText:SetJustifyH("LEFT"); r.ccText:SetWordWrap(false)
  r.cast = CreateFrame("StatusBar", nil, r)
  Core.StatusBar(r.cast)
  ns.Timers.BarColor(r.cast, "warning")
  r.castText = Theme.Text(r.cast, "label", "text"); r.castText:SetAllPoints(); r.castText:SetJustifyH("LEFT")
  r.castText:SetWordWrap(false)
  r.dr = Theme.Text(r, "label", "textMuted")
  r.dr:SetPoint("BOTTOMLEFT", 7, 3); r.dr:SetPoint("BOTTOMRIGHT", -7, 3); r.dr:SetJustifyH("LEFT")
  r.dr:SetWordWrap(false)
  r.cast:Hide(); r.cc:Hide(); r.ccCD:Hide()
end

function A.LayoutActivity(r)
  local scale = math.max(1, Core.FontScale())
  local footer = ns.CLIENT == "cata" and 16 * scale or 0
  r.name:SetPoint("TOPRIGHT", -(6 + 58 * scale), -4)
  r.bar:SetPoint("TOPLEFT", 58, -(6 + 20 * scale))
  r.bar:SetPoint("TOPRIGHT", -48, -(6 + 20 * scale))
  r.trinket:SetPoint("TOPRIGHT", -6, -(7 + 20 * scale))
  r.dr:SetShown(footer > 0)
  r.cast:ClearAllPoints()
  r.cast:SetHeight(14 * scale)
  r.cast:SetPoint("BOTTOMLEFT", 58, 4 + footer); r.cast:SetPoint("BOTTOMRIGHT", -48, 4 + footer)
  r.ccText:SetAllPoints(r.cast)
end

local function Cast(r)
  local name, _, _, start, finish = call(UnitCastingInfo, r.unit)
  local channel = type(name) == "nil"
  if channel then name, _, _, start, finish = call(UnitChannelInfo, r.unit) end
  if type(name) == "nil" then r.cast:Hide(); return end
  -- Only display the raw spell text/duration. Restricted values do not
  -- participate in comparisons, arithmetic, ranking or saved records.
  pcall(r.castText.SetText, r.castText, name)
  local duration = call(channel and UnitChannelDuration or UnitCastingDuration, r.unit)
  if type(duration) ~= "nil" and r.cast.SetTimerDuration then
    local direction = Enum and Enum.StatusBarTimerDirection
    if pcall(r.cast.SetTimerDuration, r.cast, duration, 0, direction and
      (channel and direction.RemainingTime or direction.ElapsedTime) or 0) then r.cast:Show(); return end
  end
  start, finish = plain(start), plain(finish)
  local now = GetTime()
  if type(start) == "number" and type(finish) == "number" and finish > start
    and finish < math.huge and finish > now * 1000 and start > -math.huge then
    r.cast:SetMinMaxValues(0, (finish - start) / 1000)
    r.cast:SetValue(channel and math.max(0, finish / 1000 - now) or math.max(0, now - start / 1000))
    r.cast:Show()
  else r.cast:Hide() end
end

-- Crowd control is read when the opponent's auras change (UNIT_AURA marks
-- the row), when the row's unit changes, and while a control is shown: at
-- its readable expiry, else every RECHECK seconds. Not on every refresh.
local RECHECK = 1
local function Active(aura, now)
  if type(aura) ~= "table" then return false end
  local ending = plain(aura.expirationTime)
  return type(ending) ~= "number" or ending == 0 or (ending > now and ending < math.huge)
end
local function CrowdControl(r)
  local api, now, aura = C_UnitAuras, GetTime()
  if ns.CLIENT == "retail" then
    aura = call(api and api.GetAuraDataByIndex, r.unit, 1, "HARMFUL|CROWD_CONTROL")
  elseif ns.ArenaCataData then
    for i = 1, 40 do
      local a = call(api and api.GetAuraDataByIndex, r.unit, i, "HARMFUL")
      if not a then
        local name, icon, _, _, duration, expirationTime, _, _, _, spellId = call(UnitDebuff, r.unit, i)
        if not name then break end
        a = { name = name, icon = icon, duration = duration, expirationTime = expirationTime, spellId = spellId }
      end
      if Active(a, now) and ns.ArenaCataData.categories[plain(a.spellId) or 0] then aura = a; break end
    end
  end
  if not Active(aura, now) then r.cc:Hide(); r.ccCD:Clear(); r.ccText:SetText(""); return false end
  pcall(r.cc.SetTexture, r.cc, aura.icon); pcall(r.ccText.SetText, r.ccText, aura.name)
  r.cc:Show(); r.ccCD:Show(); r.ccCD:Clear()
  local duration = call(api and api.GetAuraDuration, r.unit, aura.auraInstanceID)
  local length, ending = plain(aura.duration), plain(aura.expirationTime)
  if type(duration) ~= "nil" and r.ccCD.SetCooldownFromDurationObject then
    pcall(r.ccCD.SetCooldownFromDurationObject, r.ccCD, duration, true)
  elseif type(length) == "number" and type(ending) == "number" and length > 0 and length < math.huge and ending > now then
    r.ccCD:SetCooldown(ending - length, length)
  end
  r.ccRecheck = type(ending) == "number" and ending > now and math.min(ending, now + RECHECK * 10) or now + RECHECK
  return true
end

local function ControlStale(r)
  return r.ccDirty or r.ccUnit ~= r.unit or (r.ccShown and GetTime() >= (r.ccRecheck or 0))
end

-- Rows refresh five times a second: reuse the text parts.
local LEVELS = ns.Localization.Define({ "50%", "25%" }, { [3] = "arena.dr.immune" })
local LABELS = ns.Localization.Define({}, {
  stun = "arena.dr.stun", incap = "arena.dr.incap", fear = "arena.dr.fear", root = "arena.dr.root",
  silence = "arena.dr.silence", horror = "arena.dr.horror", cyclone = "arena.dr.cyclone",
  scatter = "arena.dr.scatter", disarm = "arena.dr.disarm", ["freeze/ring"] = "arena.dr.freeze",
  seconds = "arena.dr.seconds",
})
local NONE, parts = {}, {}
function A.ActivityText(unit)
  if ns.CLIENT ~= "cata" or A.preview then return "" end
  local guid, now = U.read(UnitGUID, unit), GetTime()
  if not guid or not (A.control[guid] or A.kicks[guid]) then return "" end
  wipe(parts)
  for category, state in pairs(A.control[guid] or NONE) do
    if not state.ends or state.ends > now then
      parts[#parts + 1] = LABELS[category] .. " " .. LEVELS[state.level]
        .. (state.ends and (" ~" .. math.ceil(state.ends - now) .. LABELS.seconds) or "")
    else A.control[guid][category] = nil end
  end
  table.sort(parts)
  local kick = A.kicks[guid]
  if kick and kick.ends > now then
    parts[#parts + 1] = (U.SpellName(kick.id) or ns.Locale:Get("macros.classesa.interrupt.d5db45"))
      .. " ~" .. math.ceil(kick.ends - now) .. LABELS.seconds
  elseif kick then A.kicks[guid] = nil end
  return table.concat(parts, " · ")
end

function A.UpdateActivity(r, exists)
  if not r.cast then return end
  if A.preview then
    r.cast:SetMinMaxValues(0, 1); r.cast:SetValue(0.6); ns.Localization.Bind(r.castText, "arena.activity.example_cast.18088f"); r.cast:Show()
    r.dr:SetText(""); r.cc:Hide(); r.ccCD:Hide(); r.ccText:Hide()
    r.ccShown, r.ccUnit = false, nil
    return
  end
  if not exists then
    r.cast:Hide(); r.cc:Hide(); r.ccCD:Hide(); r.ccText:Hide(); r.dr:SetText("")
    r.ccShown, r.ccUnit = false, nil
    return
  end
  Cast(r)
  if ControlStale(r) then
    r.ccDirty, r.ccUnit = nil, r.unit
    r.ccShown = CrowdControl(r)
  end
  local controlled = r.ccShown
  r.ccText:SetShown(controlled and not r.cast:IsShown())
  r.dr:SetText(A.ActivityText(r.unit))
end

function A.ActivityLog()
  local _, sub, _, src, _, _, _, dst, _, _, _, id = ns.PvPEvents.Log()
  local data, now = ns.ArenaCataData, GetTime()
  if sub == "UNIT_DIED" and dst then A.control[dst], A.kicks[dst] = nil, nil; return end
  if sub == "SPELL_CAST_SUCCESS" and src and data.interrupts[id] then
    A.kicks[src] = { id = id, ends = now + data.interrupts[id] }
  end
  local categories = data.categories[id]
  if not dst or not categories then return end
  if sub ~= "SPELL_AURA_APPLIED" and sub ~= "SPELL_AURA_REFRESH" and sub ~= "SPELL_AURA_REMOVED" then return end
  A.control[dst] = A.control[dst] or {}
  local aura = tostring(src or "") .. ":" .. id
  for _, category in ipairs(categories) do
    local state = A.control[dst][category]
    if sub == "SPELL_AURA_REMOVED" then
      if state and state.active[aura] then
        state.active[aura] = nil
        if not next(state.active) then state.ends = now + data.reset end
      end
    else
      if not state or (state.ends and state.ends <= now) then
        state = { level = 0, active = {} }; A.control[dst][category] = state
      end
      state.active[aura] = true
      state.level, state.ends = math.min(3, state.level + 1), nil
    end
  end
end

-- Mark the opponent's row when its auras change: the arena token, or any
-- token that is that opponent (target, focus, nameplates).
function A.MarkControl(unit)
  unit = plain(unit)
  if type(unit) ~= "string" or not A.rows then return end
  for i = 1, A.shownCount or 0 do
    local r = A.rows[i]
    local own = r.unit
    if own == unit or (own and not unit:find("^arena") and U.read(UnitIsUnit, unit, own) == true) then
      r.ccDirty = true
    end
  end
end
ns.PvPEvents.Listen({ UNIT_AURA = function(_, unit) A.MarkControl(unit) end }, "arena control",
  function() return A.Enabled() and A.InArena() end, "arena")

-- Cata diminishing returns and interrupts: the combat log only in arenas.
if ns.CLIENT == "cata" and CombatLogGetCurrentEventInfo then
  ns.PvPEvents.Listen({ COMBAT_LOG_EVENT_UNFILTERED = A.ActivityLog }, "arena activity",
    function() return A.Enabled() and A.InArena() end, "arena", { UNIT_DIED = true, SPELL_CAST_SUCCESS = true,
      SPELL_AURA_APPLIED = true, SPELL_AURA_REFRESH = true, SPELL_AURA_REMOVED = true })
end
