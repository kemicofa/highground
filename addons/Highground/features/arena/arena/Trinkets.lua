local _, ns = ...
local A, U = ns.Arena, ns.Util
local call, plain = U.call, U.value

A.TRINKET_ICON = "Interface\\Icons\\INV_Jewelry_TrinketPVP_01"
A.asked = {}

local function Paint(r)
  r.trinket:SetDesaturated(not r.trinketKnown)
  r.trinketState:SetText(not r.trinketKnown and "?" or "")
  r.trinketState:SetShown(r.trinket:IsShown())
end

local function Spell(r, id)
  -- Raw (possibly restricted) icons go straight to the widget.
  local icon = call(ns.Api.Fn("C_Spell", "GetSpellTexture"), id)
  if type(icon) ~= "nil" then pcall(r.trinket.SetTexture, r.trinket, icon) end
end

function A.RowForUnit(unit)
  unit = plain(unit)
  local i = type(unit) == "string" and tonumber(unit:match("^arena(%d)$"))
  return i and A.rows and A.rows[i]
end

local function HasSpell(id)
  local readable = plain(id)
  return type(id) ~= "nil" and (readable == nil or
    (type(readable) == "number" and readable > 0 and readable < math.huge))
end

function A.SetTrinketSpell(unit, spellID)
  local r = A.RowForUnit(unit)
  if r and r.trinketUnit == r.unit and not A.preview and A.Enabled() and A.InArena() and HasSpell(spellID) then
    Spell(r, spellID)
  end
end

local function Update(r)
  local cd, pvp, unit = r.trinketCD, C_PvP, r.unit
  r.trinketUnit, r.trinketDirty = unit, nil
  if A.preview then
    r.trinketKnown = r.index ~= 1
    if r.index == 3 then
      local now = GetTime()
      cd:SetCooldown(now, 120)
      r.sampleEnd = now + 120
    end
    return
  end
  if A.asked[r.index] ~= unit and pvp and pvp.RequestCrowdControlSpell then
    A.asked[r.index] = unit
    call(pvp.RequestCrowdControlSpell, unit)
  end
  local id, start, length = call(pvp and pvp.GetArenaCrowdControlInfo, unit)
  local hasSpell = HasSpell(id)
  if hasSpell then Spell(r, id) end
  -- An empty duration object can exist even with no trinket data. Require
  -- a spell response before treating it as a live timer.
  local duration = hasSpell and call(pvp and pvp.GetArenaCrowdControlDuration, unit)
  if hasSpell and type(duration) ~= "nil" and cd.SetCooldownFromDurationObject
    and pcall(cd.SetCooldownFromDurationObject, cd, duration, true) then
    r.trinketKnown = true
  else
    start, length = plain(start), plain(length)
    r.trinketKnown = hasSpell and type(start) == "number" and start >= 0 and start < math.huge
      and type(length) == "number" and length >= 0 and length < math.huge
    if r.trinketKnown and length > 0 and start + length > GetTime() * 1000 then
      cd:SetCooldown(start / 1000, length / 1000)
    else cd:Clear() end
  end
end

-- Request data when the actual opponent becomes visible or changes unit
-- token. Native cooldown events update it thereafter; row ticks never
-- restart completed sweeps. Missing data stays explicitly unknown.
function A.RefreshTrinket(r, exists)
  if not exists then r.trinketUnit = nil
  elseif r.trinketUnit ~= r.unit or r.trinketDirty or (r.sampleEnd and GetTime() >= r.sampleEnd) then
    Update(r)
  end
  Paint(r)
end
