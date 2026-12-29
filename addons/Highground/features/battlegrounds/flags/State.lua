local _, ns = ...
local Timers = ns.Timers
ns.Flags = {}
local Flags = ns.Flags

---------------------------------------------------------------------------
-- Flags window (Warsong Gulch, Twin Peaks, Eye of the Storm): who holds
-- each flag, their health, Focused/Brutal Assault stacks, time held.
-- Rows are secure buttons, usable in combat:
--   left-click = target, right-click = focus.
-- Combat actions follow live arena units. Out of combat, the target
-- action can also use an unambiguous scoreboard or raid name.
---------------------------------------------------------------------------

Flags.FROW_H, Flags.FTOP = Timers.THEME.flags.row, Timers.TOP
Flags.carriers = {} -- [team] = { name, since, dropped = time }
Flags.lastCarrier = {} -- [team] = name of whoever last picked up a flag

-- A death can arrive just after the drop or return. Don't turn the
-- former carrier into a sap alert on unrelated deaths later in the match.
local ended = {}
function Flags.LastEnemyCarrier()
  local team = Timers.Other(Timers.MyTeam())
  if not ended[team] or GetTime() - ended[team] <= (ns.Core.SAP_REPEAT or 10) then return Flags.lastCarrier[team] end
end
ns.LastEnemyCarrier = Flags.LastEnemyCarrier

Flags.pendingMacro = false

function Flags.FlagsEnabled()
  return Timers.DB() and ns.Core.On("flags") and ns.IsActive and ns.IsActive()
end

-- Flag announcements feed the carrier panel and the rogue sap calls
-- (core/SapCall.lua), so either one keeps them read.
function Flags.ReadChat()
  return ns.Core.active or Flags.FlagsEnabled() or (Timers.DB() and ns.Core.On("sapCall") and ns.IsActive and ns.IsActive()) or false
end

function Flags.InBG()
  local _, t = IsInInstance()
  return t == "pvp"
end

function Flags.FlagBG()
  local objective = Timers.Rules().objective
  return objective == "flag" or objective == "carry"
end

function Flags.Strip(s)
  return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local U, T, Core = ns.Util, ns.UnitTokens, ns.Core
local TEAMS, SELECTED = { "A", "H" }, { "target", "focus", "mouseover" }
local retired, checkedAt = {}, nil

function Flags.Reset()
  wipe(Flags.carriers)
  wipe(Flags.lastCarrier)
  wipe(retired)
  wipe(ended)
  checkedAt = nil
end

-- Don't interpret an unavailable reaction as friendly.
local function Side(u, me)
  local harm = U.read(UnitCanAttack, "player", u)
  if harm then return Timers.Other(me) end
  if harm == false and (not UnitIsFriend or U.read(UnitIsFriend, "player", u)) then return me end
end

-- A token can outlive a return, handoff or drop. Ignore that exact
-- association until the slot changes, disappears or confirms a new pickup.
local function Retire(team, keep)
  local me = Timers.MyTeam()
  for i = 1, 4 do
    local u = T.arena[i]
    if U.read(UnitExists, u) and (not team or Side(u, me) == team) then
      local key = T.UnitKey(u)
      local short = key and key:match("^[^-]+")
      if keep and (keep == key or keep == short or ns.GAME == "forever" and Core.FirstName(short) == keep) then
        retired[u] = nil
      else
        retired[u] = key
      end
    end
  end
  checkedAt = nil
end

local function Pickup(team, who, single)
  local c = team and Flags.carriers[team]
  if single then wipe(Flags.carriers) end
  Retire(not single and team or nil, who)
  if not team then return end
  if not c or c.name ~= who then c = { name = who, since = GetTime() } end
  Flags.carriers[team], Flags.lastCarrier[team], ended[team] = c, who, nil
end

-- A delayed drop for the previous holder must not retire a different
-- carrier already visible on a live unit.
function Flags.OlderDrop(team, who)
  local c = Flags.carriers[team]
  if not (c and c.token and who and T.UnitKey(c.token) == c.key) then return false end
  if who:find("-", 1, true) and Core.Canon then return Core.Canon(who) ~= c.key end
  local short = c.key:match("^[^-]+")
  return who ~= short and not (ns.GAME == "forever" and Core.FirstName(short) == who)
end

-- A scoreboard change can reveal a capture even if chat was missed.
function Flags.BackAtBase()
  Retire()
  wipe(Flags.carriers)
  wipe(Flags.lastCarrier)
end

function Flags.OnChat(event, msg)
  if type(msg) ~= "string" or not Timers.plain(msg) then return end
  if ns.LocalizedChat then msg = ns.LocalizedChat(msg) end
  msg = Flags.Strip(msg)
  if msg:find("placed at their bases") or event == "CHAT_MSG_BG_SYSTEM_NEUTRAL" and msg:find("%f[%a]wins%f[%A]")
    or msg:find("captured the [Ff]lag") or msg:find("captured the %a+ [Ff]lag") or msg:find("flag has been reset") then
    Flags.BackAtBase()
    return
  end
  local flag = msg:match("The (%a+) [Ff]lag")
  if flag == "Alliance" or flag == "Horde" then
    -- Cross-faction chat announces on the player's original faction.
    local team = flag == "Alliance" and "H" or "A"
    local who = msg:match("was picked up by (.+)!")
    if who then
      Pickup(team, who)
    elseif msg:find("was dropped by ") or msg:find("was returned") then
      if Flags.OlderDrop(team, msg:match("was dropped by (.+)!")) then return end
      Retire(team)
      ended[team] = ended[team] or GetTime()
      Flags.carriers[team] = msg:find("was dropped by ") and { dropped = GetTime() } or nil
    end
    return
  end
  -- Single flag. A neutral announcement has no faction to fall back to.
  local channel = event == "CHAT_MSG_BG_SYSTEM_ALLIANCE" and "A"
    or event == "CHAT_MSG_BG_SYSTEM_HORDE" and "H" or nil
  local who = msg:match("^(.+) has taken the flag!")
  if who then
    local team, ambiguous = Timers.TeamOfName(who)
    Pickup(team or not ambiguous and channel, who, true)
  elseif msg:find("flag has been dropped") then
    local team = Flags.carriers.A and Flags.carriers.A.name and "A"
      or Flags.carriers.H and Flags.carriers.H.name and "H" or channel
    Retire()
    wipe(Flags.carriers)
    if team then Flags.carriers[team] = { dropped = GetTime() } end
  end
end

local tokens, identities = {}, {}
local function ScanTokens(me)
  tokens.A, tokens.H, identities.A, identities.H = nil, nil, nil, nil
  for i = 1, 4 do
    local u = T.arena[i]
    if not U.read(UnitExists, u) then
      retired[u] = nil
    else
      local team = Side(u, me)
      if team and not tokens[team] then
        local key = T.UnitKey(u)
        if key and retired[u] ~= key then
          if U.read(UnitIsDeadOrGhost, u) then
            retired[u] = key
            local c = Flags.carriers[team]
            if c and c.key == key then
              Flags.carriers[team], ended[team] = { dropped = GetTime() }, GetTime()
            end
          else
            tokens[team], identities[team], retired[u] = u, key, nil
          end
        end
      end
    end
  end
  -- With a single flag the previous holder can linger for a frame.
  -- Prefer the new side only if we can identify the old one.
  if tokens.A and tokens.H and Timers.Rules().objective == "carry" then
    local old = Flags.carriers.A and Flags.carriers.A.key == identities.A and "A"
      or Flags.carriers.H and Flags.carriers.H.key == identities.H and "H"
    if old then
      retired[tokens[old]], tokens[old], identities[old] = identities[old], nil, nil
    else
      tokens.A, tokens.H, identities.A, identities.H = nil, nil, nil, nil
    end
  end
end

-- Only a roster match can turn chat text into a target. Repeat that
-- work when a team changes, not for each health or countdown update.
local generation = 0
function Flags.RosterChanged()
  generation, checkedAt = generation + 1, nil
end

local function Resolve(c, ours)
  if c.generation ~= generation or c.member and T.UnitKey(c.member) ~= c.key then
    c.generation = generation
    local member, key = T.Participant(c.name)
    c.member = ours and member or nil
    c.key = ours and c.member and T.UnitKey(c.member) or not ours and key or nil
  end
end

-- One authoritative identity for the row, the health bar, ranking and
-- alerts. Never carry a predecessor's hold time over to the next player.
function Flags.Refresh(now)
  if now == checkedAt then return end
  checkedAt = now
  local me = Timers.MyTeam()
  local single = Timers.Rules().objective == "carry"
  ScanTokens(me)
  for _, team in ipairs(TEAMS) do
    local c = Flags.carriers[team]
    local unit, key = tokens[team], identities[team]
    if c and c.name and not c.token then Resolve(c, team == me) end
    if unit then
      if single then Flags.carriers[Timers.Other(team)] = nil end
      if not c or c.key ~= key then
        c = { name = Core.DisplayName and Core.DisplayName(key) or key, key = key }
        Flags.carriers[team] = c
      end
      c.token, c.seen = unit, now
      Flags.lastCarrier[team], ended[team] = key, nil
    elseif c and c.token then
      c.token = nil
      c.name, c.generation = c.key, nil
    end
    -- A missed pickup has only the live token as evidence. Give a brief
    -- outage time to recover, but never invent a holder for the whole game.
    if c and c.seen and not c.since and now - c.seen > 3 then
      Flags.carriers[team], ended[team] = nil, c.seen
    end
  end
end

function Flags.CarrierUnit(team, name, c)
  if c and c.token then return c.token end
  if not c then
    ScanTokens(Timers.MyTeam())
    if not name then return tokens[team] end
    c = { name = name }
    Resolve(c, team == Timers.MyTeam())
    if tokens[team] and c.key == identities[team] then return tokens[team] end
  end
  if c.member then return c.member end
  if not c.key then return end
  for _, u in ipairs(SELECTED) do
    if U.read(UnitExists, u) and Side(u, Timers.MyTeam()) == team and T.UnitKey(u) == c.key then return u end
  end
end

-- Pre-arm the four game-provided carrier tokens. Only one option can run.
-- A stale named fallback is never used while attributes are combat-locked.
local function Options(react)
  local lists, choices = {}, {}
  for slot = 0, 4 do
    for i = 1, 4 do
      -- A stale token may remain after a drop. Only the displayed slot
      -- should work out of combat. In combat WoW owns the live roster.
      choices[i] = string.format("[@arena%d,%s,nodead%s] arena%d", i, react, slot == i and "" or ",combat", i)
    end
    lists[T.arena[slot] or false] = table.concat(choices, "; ")
  end
  return lists
end
local HELP, HARM = Options("help"), Options("harm")

function Flags.SetMacros()
  if not Flags.frows then return end
  if InCombatLockdown() then
    Flags.pendingMacro = true
    return
  end
  Flags.pendingMacro = false
  for _, r in ipairs(Flags.frows) do
    local c = Flags.carriers[r.team]
    local key = c and c.key
    local token = c and c.token
    local choices = (r.side == "mine" and HELP or HARM)[token or false]
    local name = key and Core.DisplayName and Core.DisplayName(key, true)
    local target = name and name ~= "" and not name:find("[%c|/;%[%]]") and "; [nocombat] " .. name or ""
    local member = c and c.member
    local focus = member and "; [@" .. member .. ",help,nodead,nocombat] " .. member or ""
    local preview = Timers.previewing
    r:SetAttribute("macrotext1", preview and "" or "/targetexact " .. choices .. target)
    r:SetAttribute("macrotext2", preview and "" or "/focus " .. choices .. focus)
    r.macroFor, r.macroMember, r.macroToken, r.macroTeam, r.sample = key, member, token, r.team, preview
  end
end
