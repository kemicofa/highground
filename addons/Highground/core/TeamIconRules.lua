local _, ns = ...
local Core = ns.Core
local Read, Call = ns.Util.read, ns.Util.call

---------------------------------------------------------------------------
-- The icon each group member shows: the leader's hand mark
-- (core/TeamIcons.lua), else an automatic icon when "Automatic role icons"
-- is on: Tank, Healer, Melee or Caster from what this client knows (the
-- group role, team healers in core/HealerTags.lua, a known spec, else the
-- class when all its damage specs are melee or all ranged), else the class
-- icon; nobody gets one outside a group, nor in dungeons and raids unless
-- "Automatic icons in dungeons and raids" is on. In a battleground, players outside
-- your own group are strangers: they get automatic icons only with "Icons
-- for the whole battleground team", drawn smaller and without an outline,
-- and a stranger who heals keeps the green cross instead
-- (ui/HealerMarks.lua). Automatic icons of your group take the next free
-- outline colours in name order. Rebuilt after a change; never per frame.
---------------------------------------------------------------------------
local resolved, dirty = {}, true
local units, auto, used, counts = {}, {}, {}, {}

function Core.InvalidateTeamIcons() dirty = true end

-- "melee" or "caster" when every damage spec of the class is one of them.
local reach = {}
local function ClassReach(class)
  local specs = Core.classSpecs[class]
  if not specs or #specs == 0 then return end
  if reach[class] == nil then
    local melee, ranged = false, false
    for _, id in ipairs(specs) do
      local info, p = Core.specInfo[id], ns.Specs and ns.Specs[id]
      local role = info and info.role
      if role ~= "TANK" and role ~= "HEALER" and not (p and p.healer) then
        if p and p.melee then melee = true else ranged = true end
      end
    end
    reach[class] = melee ~= ranged and (melee and "melee" or "caster") or false
  end
  return reach[class] or nil
end

local function SpecRole(spec)
  local info, p = Core.specInfo[spec], ns.Specs and ns.Specs[spec]
  if not (info or p) then return end
  if info and info.role == "TANK" then return "tank" end
  if info and info.role == "HEALER" or p and p.healer then return "healer" end
  return p and p.melee and "melee" or "caster"
end

local function RoleIcon(unit, key, class)
  if Read(UnitGroupRolesAssigned, unit) == "TANK" then return "tank" end
  if Core.TeamHealer(unit, key) then return "healer" end
  local spec, tag
  if key == Core.TeamKey("player") then
    spec = Core.me and Core.me.specID
  else
    tag = Core.HealerTag(key)
    spec = tag and tag.spec
  end
  local role = spec and SpecRole(spec)
  -- Unmarked by hand: no longer a healer, whatever spec was seen.
  if role == "healer" and tag and tag.healer == false then role = nil end
  return role or class and ClassReach(class)
end

-- The role icon, else the class icon.
local function AutoIcon(unit, key)
  local _, class = Call(UnitClass, unit)
  class = Core.plain(class) and type(class) == "string" and class or nil
  return RoleIcon(unit, key, class) or class and Core.ValidTeamIcon(class) and class or nil
end

local PVE = { party = true, raid = true, scenario = true }

local function ByKey(a, b) return a.key < b.key end

-- Automatic icon entries, reused per player key between rebuilds.
local entries, entryCount = {}, 0
local function Entry(key, icon, color, stranger)
  local e = entries[key]
  if not e then
    if entryCount >= 200 then wipe(entries); entryCount = 0 end
    e, entryCount = {}, entryCount + 1
    entries[key] = e
  end
  e.icon, e.color, e.auto, e.stranger = icon, color, true, stranger
  return e
end

-- The next outline colour for an icon: the lowest one free, else in turn.
local function NextColor(icon)
  local taken = used[icon]
  if not taken then taken = {}; used[icon] = taken end
  local n = #Core.TEAM_ICON_COLORS
  local color = 1
  while taken[color] and color <= n do color = color + 1 end
  if color > n then color = (counts[icon] or 0) % n + 1 end
  taken[color], counts[icon] = true, (counts[icon] or 0) + 1
  return color
end

-- out[key] = { icon, color, auto, stranger } for members, a list of
-- { key, auto, stranger }: a hand mark in marks wins, else auto (the
-- automatic icon, or nil). A stranger's automatic icon has no outline
-- colour. Shared by the live group and the sample window.
function Core.ResolveTeamIcons(out, marks, list)
  wipe(out); wipe(used); wipe(counts)
  local n = 0
  for _, member in ipairs(list) do
    local m = marks[member.key]
    if type(m) == "table" and Core.ValidTeamIcon(m.icon) then
      if m.icon ~= "none" then
        out[member.key] = m
        local taken = used[m.icon] or {}
        used[m.icon], taken[Core.TeamIconColorIndex(m.color)] = taken, true
        counts[m.icon] = (counts[m.icon] or 0) + 1
      end
    elseif member.auto and member.stranger then
      out[member.key] = Entry(member.key, member.auto, nil, true)
    elseif member.auto then
      n = n + 1
      local a = auto[n] or {}
      auto[n], a.key, a.icon = a, member.key, member.auto
    end
  end
  for i = #auto, n + 1, -1 do auto[i] = nil end
  table.sort(auto, ByKey)
  for i = 1, n do
    local a = auto[i]
    out[a.key] = Entry(a.key, a.icon, NextColor(a.icon))
  end
  return out
end

-- Player key -> { icon, color, auto, stranger } for every group member
-- with an icon. Each member's group token is kept until the roster changes.
-- Outside a match your group is your own: it is remembered as home.
local members, tokens = {}, {}
function Core.TeamIconsResolved()
  if not dirty then return resolved end
  dirty = false
  wipe(tokens)
  if not Core.db then wipe(resolved); return resolved end
  local _, kind = Call(IsInInstance)
  local home, match = Core.TeamIconHome(), kind == "pvp" or kind == "arena"
  -- Your own group only: not a battleground's or a dungeon finder's.
  local own = not match and Read(IsInGroup, LE_PARTY_CATEGORY_HOME) == true
    and not (LE_PARTY_CATEGORY_INSTANCE and Read(IsInGroup, LE_PARTY_CATEGORY_INSTANCE) == true)
  if own then wipe(home) end
  Core.TeamUnits(units)
  local autoOn = #units > 1 and Core.On("teamIconAuto") and (not PVE[kind] or Core.On("teamIconPvE"))
  local everyone = autoOn and Core.On("teamIconStrangers")
  -- As ui/HealerMarks.lua decides whether teammates' crosses show.
  local crosses = Core.active and not Core.guidedTest and Core.On("healerMarks")
  local me, n = Core.TeamKey("player"), 0
  for _, unit in ipairs(units) do
    local key = Core.CanonUnit(unit)
    if key then
      tokens[key] = unit
      if own then home[key] = true end
      local stranger = match and key ~= me and not home[key]
      local icon = autoOn and (everyone or not stranger) and AutoIcon(unit, key) or nil
      -- A stranger who heals keeps the green cross.
      if stranger and icon == "healer" and crosses then icon = nil end
      n = n + 1
      local member = members[n] or {}
      members[n], member.key, member.auto, member.stranger = member, key, icon, stranger or nil
    end
  end
  for i = #members, n + 1, -1 do members[i] = nil end
  return Core.ResolveTeamIcons(resolved, Core.TeamIconMarks(), members)
end

-- A member's group token (party1, raid7, player) by player key.
function Core.TeamIconUnit(key) return tokens[key] end

-- Roles and specs change the automatic icons.
local function Changed() if Core.On("teamIconAuto") then Core.TeamIconsChanged() end end
Core.TeamIconRolesChanged = Changed
ns.Util.Events({
  PLAYER_SPECIALIZATION_CHANGED = Changed,
  ROLE_CHANGED_INFORM = Changed,
}, "team icon rules", "battlegrounds")
