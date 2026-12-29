local _, ns = ...
local Core = ns.Core

-- Roster (scoreboard)
---------------------------------------------------------------------------
local Api, U = ns.Api, ns.Util

local function KnownClass(token)
  return (RAID_CLASS_COLORS and RAID_CLASS_COLORS[token]) or Core.classSpecs[token]
end

-- Some servers send the name ("Death Knight") instead of a class token.
function Core.ClassToken(value)
  if type(value) ~= "string" or not Core.plain(value) or value == "" then return nil end
  if KnownClass(value) then return value end
  local token = value:upper():gsub("[%s_%-]", "")
  if KnownClass(token) then return token end
  if LOCALIZED_CLASS_NAMES_MALE then
    for t, name in pairs(LOCALIZED_CLASS_NAMES_MALE) do if name == value then return t end end
  end
  if LOCALIZED_CLASS_NAMES_FEMALE then
    for t, name in pairs(LOCALIZED_CLASS_NAMES_FEMALE) do if name == value then return t end end
  end
end

local function ScoreKey(name, last)
  if not Core.plain(name) or type(name) ~= "string" or name == "" or name == UNKNOWNOBJECT or name == UNKNOWNBEING then return end
  -- Scoreboard positions tend to stay put. Still check identity and the
  -- player's realm before reusing a normalized key.
  if last and last.name == name and Core.myRealm and Core.myRealm ~= "" and last.realm == Core.myRealm then
    return last.key
  end
  if name:find("^[%s%-]") or name:find("[%c|,;:]") then return end
  return Core.Canon(name)
end

local function ScoreClass(row)
  return Core.ClassToken(row.classToken) or Core.ClassToken(row.className)
end

function Core.RaidNames()
  local set = {}
  local n = U.read(GetNumGroupMembers)
  if type(n) == "number" and n % 1 == 0 then
    for i = 1, math.min(40, n) do
      local key = ScoreKey(U.read(GetRaidRosterInfo, i))
      if key then set[key] = true end
    end
  end
  return set
end

-- Keep the old list while the scoreboard is filtered. Do not disturb a
-- player's open faction tab or re-enter a synchronous score update.
local resettingFilter = false
local function ResetFilter()
  local board = PVPMatchScoreboard or WorldStateScoreFrame
  if resettingFilter or not SetBattlefieldScoreFaction or (board and board:IsShown()) then return end
  resettingFilter = true
  if pcall(SetBattlefieldScoreFaction, -1) then Core.RequestScores() end
  resettingFilter = false
end

-- Reuse the read buffers and diagnostic snapshot. Never wipe a table
-- supplied by SavedVariables, which could be aliased to another setting.
local rows, seen, legacy, dbg = {}, {}, {}, {}
local function ReadScores(n)
  wipe(seen)
  wipe(dbg)
  dbg.t, dbg.scores, dbg.noInfo, dbg.badName, dbg.badClass, dbg.badFaction = date("%H:%M:%S"), n, 0, 0, 0, 0
  dbg.matchState = U.read(C_PvP and C_PvP.GetActiveMatchState)
  Core.db.rosterDebug = dbg
  local count = 0
  for index = 1, n do
    local info = Api.ScoreInfo(index, legacy)
    if not info or type(info.name) == "nil" then
      dbg.noInfo = dbg.noInfo + 1
    else
      local last = rows[count + 1]
      local key, class, faction = ScoreKey(info.name, last), ScoreClass(info), info.faction
      if not key then
        dbg.badName = dbg.badName + 1
      elseif not class then
        dbg.badClass = dbg.badClass + 1
      elseif not Core.plain(faction) or (faction ~= 0 and faction ~= 1) then
        dbg.badFaction = dbg.badFaction + 1
      elseif seen[key] then
        local first = seen[key]
        dbg.duplicates = (dbg.duplicates or 0) + 1
        if faction ~= first.faction or class ~= first.class then first.conflict = true end
      else
        count = count + 1
        local r = last or {}
        rows[count], seen[key] = r, r
        r.name, r.realm = info.name, Core.myRealm
        r.key, r.class, r.faction, r.spec, r.conflict = key, class, faction, info.talentSpec, nil
      end
    end
  end
  for i = count + 1, #rows do rows[i] = nil end
  dbg.rows = count
end

-- Group membership is a fallback until our own row arrives. Require two
-- distinct group members and a clear winner, never the first tied vote.
local function InferTeam()
  local raid, a, h = Core.RaidNames(), 0, 0
  for key in pairs(raid) do
    local r = seen[key]
    if r and not r.conflict then
      if r.faction == 1 then a = a + 1 else h = h + 1 end
    end
  end
  if a >= 2 and a > h then return 1 end
  if h >= 2 and h > a then return 0 end
  local f = U.read(GetBattlefieldArenaFaction)
  if f == 0 or f == 1 then return f end
end

local function Status(message)
  Core.rosterStatus, dbg.status, dbg.allyFaction = message, message, Core.allyFaction
end

local function Unlist(list, e)
  for i = #list, 1, -1 do
    if list[i] == e then table.remove(list, i) end
  end
end

local function ApplyRow(e, r)
  e.missingAt = nil
  e.class = r.class
  local spec = r.spec
  -- Raw scoreboard spec, possibly secret: only ever handed to SetText.
  -- A class name repeats the row's icon and colour, so it is not kept;
  -- WoW Forever reports the class there, readable or not.
  e.specLive = nil
  local className = ns.Util.ClassName(r.class)
  if type(spec) == "string" and ns.GAME ~= "forever" and not (Core.plain(spec) and className
    and spec:lower() == tostring(className):lower()) then
    e.specLive = spec
  end
  if Core.plain(spec) and type(spec) == "string" and spec ~= "" and Core.specByName[r.class] then
    local id = Core.specByName[r.class][spec]
    if id then
      e.specID, e.specSrc, e.specReason = id, "live", nil
      e.liveSpecAt, e.beforeTag, e.specBy = Core.rosterAt, nil, nil
    end
  end
  if not e.specID then
    e.specID = Core.HistoricSpec(r.key, r.class)
    e.specSrc = e.specID and "hist" or nil
  end
  if Core.TakeEarlySpecTag then Core.TakeEarlySpecTag(e) end
  if e.specSrc ~= "tag" and Core.ApplySpecTag then Core.ApplySpecTag(e) end
end

local function Retire(e)
  Core.enemies[e.key] = nil
  if Core.callEntry == e then Core.callEntry = nil end
  if Core.killNow == e then Core.killNow = nil end
  Unlist(Core.order, e)
  Unlist(Core.displayOrder, e)
end

-- A partial two-team read can still introduce a new enemy. Keep missing
-- rows briefly (five normal polls), but a complete read or a confirmed
-- team change retires departed players immediately.
local MISSING_GRACE = 10
function Core.RefreshRoster()
  if Core.testMode then return end
  local now, n = GetTime(), Api.ScoreCount()
  Core.rosterAt, Core.rosterDirty = now, nil
  ReadScores(n)
  if n == 0 then
    return Status(ns.Locale:Get("battlegrounds.roster.no_scoreboard_yet.fa0ffc"))
  end
  local previous = Core.allyFaction
  local own = seen[Core.CanonUnit("player")]
  if own and not own.conflict then
    if previous ~= nil and previous ~= own.faction then
      -- A faction-only tab may expose the correct team before a full
      -- refresh. No action may remain bound to a known teammate.
      Core.ClearRoster()
      Core.rosterAt = now
    end
    Core.allyFaction = own.faction
  end
  local alliance, horde
  for _, r in ipairs(rows) do
    if not r.conflict then
      if r.faction == 1 then alliance = true else horde = true end
    end
  end
  if not (alliance and horde) then
    ResetFilter()
    return Status(ns.Locale:Get((alliance or horde) and "battlegrounds.roster.enemy_team_not_on_scoreboard_yet.dd2ad1"
      or "battlegrounds.roster.scoreboard_rows_unreadable.69cd7f"))
  end
  if Core.allyFaction == nil then Core.allyFaction = InferTeam() end
  if Core.allyFaction == nil then
    return Status(ns.Locale:Get("battlegrounds.roster.can_t_tell_which_team_is_yours.f944a6"))
  end
  local incomplete = #rows < n
  Status(incomplete and ns.Locale:Get("battlegrounds.roster.partial") or nil)
  local retired = false
  for key, e in pairs(Core.enemies) do
    local r = seen[key]
    if not r or r.conflict then
      e.missingAt = e.missingAt or now
      if not incomplete or now - e.missingAt >= MISSING_GRACE then
        Retire(e)
        retired = true
      end
    elseif r.faction == Core.allyFaction or r.class ~= e.class then
      Retire(e)
      retired = true
    end
  end
  if retired then
    -- Drop old pins before the same key can return with a corrected class.
    if ns.MapRosterChanged then ns.MapRosterChanged() end
    Core.RefreshBoundTargets()
  end
  local added = false
  for _, r in ipairs(rows) do
    if not r.conflict and r.faction ~= Core.allyFaction then
      local e = Core.enemies[r.key]
      if not e then
        e = { key = r.key, display = Core.DisplayName(r.key) }
        Core.enemies[r.key] = e
        added = true
      end
      ApplyRow(e, r)
    end
  end
  if added and ns.MapRosterChanged then ns.MapRosterChanged() end
end

-- Remembered specs: at most HISTORY_MAX names per region, none unseen for
-- HISTORY_DAYS; the most recently seen are kept. Damaged entries go first.
Core.HISTORY_MAX, Core.HISTORY_DAYS = 4000, 120
local function Seen(h)
  local t = type(h) == "table" and tonumber(h.t)
  return t and t < math.huge and t or -math.huge
end
local prunedMatch
-- WoW Forever's scoreboard names the class where the spec goes, and
-- earlier versions saved that as history: it is no spec, so it goes too.
local function Named(spec, name) return type(name) == "string" and spec == name:lower() end
local function ClassOnly(h)
  if type(h) ~= "table" or type(h.spec) ~= "string" or type(h.class) ~= "string" then return false end
  local spec = h.spec:lower()
  local female = LOCALIZED_CLASS_NAMES_FEMALE and LOCALIZED_CLASS_NAMES_FEMALE[h.class]
  return Named(spec, ns.Util.ClassName(h.class)) or Named(spec, female)
end
-- Over the cap, keys sort oldest first (one list, no table per entry).
local pruning
local function OldestFirst(a, b) return Seen(pruning[a]) < Seen(pruning[b]) end
function Core.PruneHistory(history, now)
  local cutoff, count = now - Core.HISTORY_DAYS * 86400, 0
  for key, h in pairs(history) do
    if type(key) ~= "string" or key == "" or Seen(h) < cutoff or ClassOnly(h) then
      history[key] = nil
    else
      count = count + 1
    end
  end
  if count <= Core.HISTORY_MAX then return end
  local keys = {}
  for key in pairs(history) do keys[#keys + 1] = key end
  pruning = history
  table.sort(keys, OldestFirst)
  pruning = nil
  for i = 1, count - Core.HISTORY_MAX do history[keys[i]] = nil end
end

-- After the match, specs are no longer secret: remember them for next time.
function Core.HarvestHistory()
  for idx = 1, Api.ScoreCount() do
    local info = Api.ScoreInfo(idx, legacy)
    if info then
      local key = ScoreKey(info.name)
      local class, spec = ScoreClass(info), info.talentSpec
      local id = key and Core.plain(class) and Core.plain(spec) and type(spec) == "string"
        and Core.specByName[class] and Core.specByName[class][spec]
      -- Only a spec this client knows: WoW Forever reports the class there.
      if id then
        ns.Scope.Saved("history", "social")[key] = { class = class, spec = spec, t = time() }
        local e = Core.enemies[key]
        if e and e.class == class then Core.RecordSpecMana(e, id) end
      end
    end
  end
  -- Scoreboard updates repeat after a match ends: prune once per match.
  if prunedMatch ~= (ns.MatchSerial or 0) then
    prunedMatch = ns.MatchSerial or 0
    Core.PruneHistory(ns.Scope.Saved("history", "social"), time())
    Core.PruneHistory(ns.Scope.Saved("specTags", "social"), time())
    Core.PruneHistory(ns.Scope.Saved("healerTags", "social"), time())
  end
end
