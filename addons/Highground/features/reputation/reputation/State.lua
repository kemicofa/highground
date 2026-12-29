local _, ns = ...
local W = { VERSION = 1, PREFIX = "HighgroundRep", MAX_OPS = 4000, MAX_REPORTS = 2000, MAX_MEMBERS = 1000,
  REPORTS_PER_MEMBER = 50, REPORT_DAYS = 180,
  communities = {}, peers = {}, listeners = {}, ready = false }
ns.Reputation = W
W.caseCache = setmetatable({}, { __mode = "k" })
local U = ns.Util
W.CATEGORIES = { ns.Localization.Define({ "toxic", ns.Locale:Get("reputation.state.toxicity_harassment.213705") }, { [2] = "reputation.state.toxicity_harassment.213705" }), ns.Localization.Define({ "cheating", ns.Locale:Get("reputation.state.cheating_hacking.df20b5") }, { [2] = "reputation.state.cheating_hacking.df20b5" }),
  ns.Localization.Define({ "scamming", ns.Locale:Get("reputation.state.scamming.93cef4") }, { [2] = "reputation.state.scamming.93cef4" }), ns.Localization.Define({ "boosting", ns.Locale:Get("reputation.state.boosting.70ddd8") }, { [2] = "reputation.state.boosting.70ddd8" }), ns.Localization.Define({ "griefing", ns.Locale:Get("reputation.state.griefing.096192") }, { [2] = "reputation.state.griefing.096192" }), ns.Localization.Define({ "other", ns.Locale:Get("reputation.state.other.6e6a6f") }, { [2] = "reputation.state.other.6e6a6f" }) }
W.categoryNames = {}
for _, category in ipairs(W.CATEGORIES) do W.categoryNames[category[1]] = category[2] end

function W.Count(t) local n = 0; for _ in pairs(t or {}) do n = n + 1 end; return n end
function W.Copy(v)
  if type(v) ~= "table" then return v end
  local out = {}; for key, value in pairs(v) do out[key] = W.Copy(value) end; return out
end
function W.Int(n, lo, hi)
  return type(n) == "number" and not U.secret(n) and n == n and n == math.floor(n) and n >= lo and n <= hi
end
function W.String(s, max, empty)
  return type(s) == "string" and not U.secret(s) and #s <= max and (empty or #s > 0) and not s:find("[%c|]")
end
function W.Text(s, max)
  if type(s) ~= "string" or U.secret(s) then return "" end
  s = s:gsub("[%c|]", " "):match("^%s*(.-)%s*$")
  if #s <= max then return s end
  local last = max
  while last > 0 and s:byte(last + 1) and s:byte(last + 1) >= 128 and s:byte(last + 1) < 192 do last = last - 1 end
  return s:sub(1, last)
end
function W.ID(s) return W.String(s, 80) and not s:find("[^%w%.%-]") end
function W.OrganizationID(s) return W.String(s, 512) and (s:match("^club:%d+$") or s:match("^guild:.+@.+$")) ~= nil end
function W.Now() return U.read(GetServerTime) or time() end
W.Scope = ns.Scope.Social
local MAX_COUNTER = 1000000000
local function NewPrefix()
  local hash, seed = 5381, U.read(UnitGUID, "player") or W.Me() or "reputation"
  for i = 1, #seed do hash = (hash * 33 + seed:byte(i)) % 2147483647 end
  return string.format("%08x%08x%08x", W.Now(), hash, math.random(0, 2147483646))
end

-- Keep the account that owns historical votes. Only the prefix of new
-- transfer and report IDs changes when the wire counter is exhausted.
function W.NewID()
  local db = W.db
  if db.sequence >= MAX_COUNTER then
    local prefix = NewPrefix()
    if prefix == (db.series or db.id) then prefix = prefix .. ".next" end
    db.series, db.sequence = prefix, 0
  end
  db.sequence = db.sequence + 1
  return (db.series or db.id) .. "." .. db.sequence
end
function W.Say(text) return U.Say(ns.Locale:Format("reputation.state.reputation_value2.ea4a4f", { value2 = tostring(text) })) end
function W.Listen(fn) W.listeners[#W.listeners + 1] = fn end
function W.Changed(c)
  W.index = nil
  if c then W.caseCache[c] = nil end
  for _, fn in ipairs(W.listeners) do U.Guard("reputation changed", fn, c) end
end

function W.Joined(c)
  return c ~= nil and c.enabled == true and c.scope == W.Scope() and ns.Organizations.IsMember(c.id)
end
function W.Get(id) return W.ready and W.communities[id or W.db.selected] end
function W.Name(c) local org = c and ns.Organizations.Get(c.id); return org and org.name or ns.Locale:Get("reputation.state.unavailable_organization.1e3c5f") end
function W.Role(c, who) return W.Joined(c) and ns.Organizations.Role(c.id, who) or nil end
function W.CanModerate(c, who)
  return W.Joined(c) and (who and who ~= W.Me() or c.activated == true)
    and ns.Organizations.CanModerate(c.id, who) or false
end
function W.MemberCount(c) return c and #ns.Organizations.Members(c.id) or 0 end
function W.List()
  local list = {}
  for _, c in pairs(W.communities) do if W.Joined(c) then list[#list + 1] = c end end
  table.sort(list, function(a, b) return W.Name(a) == W.Name(b) and a.id < b.id or W.Name(a) < W.Name(b) end)
  return list
end
function W.SnapshotProgress(incoming)
  if incoming.count and incoming.count > 0 then
    return ns.Locale:Format("reputation.overview.progress", { received = incoming.received, total = incoming.count })
  end
  return ns.Locale:Get("reputation.state.receiving_moderation_decisions.9e7908")
end

function W.Status(c, compact)
  if W.loadError then return W.loadError end
  if c and c.enabled == false then return W.Availability(c.id).message end
  if not W.Joined(c) then return ns.Locale:Get("reputation.state.choose_a_guild_or_community_then_enable.e065b4") end
  if W.inbound[c.id] then
    if compact then return ns.Locale:Get("reputation.state.receiving_moderation_decisions.9e7908") end
    return W.SnapshotProgress(W.inbound[c.id])
  end
  local state = W.Availability(c.id)
  if not W.CanSend() then return ns.Locale:Get("reputation.state.sharing_paused_by_the_game_proposals_stay.483ba0") end
  if state.ready and W.transportError then return W.transportError end
  return state.message
end

-- These records can be copied into a snapshot later. Drop unrelated fields
-- (including malformed nested data) before making any recursive copies.
local TARGET = { name = true, key = true, guid = true, scope = true }
local OPERATION = { id = true, by = true, sequence = true, clock = true, at = true, target = true,
  kind = true, categories = true, note = true, clears = true, reviewed = true }
local REPORT = { id = true, account = true, by = true, target = true, categories = true,
  note = true, revision = true, at = true, delivery = true }

local function Trim(record, fields)
  for key in pairs(record) do if not fields[key] then record[key] = nil end end
end

local function Counters(values)
  if type(values) ~= "table" then return {} end
  for author, n in pairs(values) do
    if not W.String(author, 200) or not W.Int(n, 1, MAX_COUNTER) then values[author] = nil end
  end
  return values
end

-- Recover an unambiguous misplaced row only when no valid row already
-- occupies its ID. Defer insertions until iteration over the table ends.
local function Index(c, records, fields)
  if type(records) ~= "table" then return {} end
  local moved
  for key, row in pairs(records) do
    local valid
    if fields == OPERATION then valid = W.ValidOperation(c, row) and not W.ClockAhead(row)
    else valid = W.ValidReport(row) end
    if not valid then records[key] = nil
    else
      Trim(row, fields); Trim(row.target, TARGET)
      if fields == OPERATION and row.kind ~= "ban" then
        local tags = row.categories
        if type(tags) ~= "table" or next(tags) and not W.Categories(tags) then row.categories = {} end
      end
      if key ~= row.id then
        moved = moved or {}
        if moved[row.id] == nil then moved[row.id] = row else moved[row.id] = false end
        records[key] = nil
      end
    end
  end
  if moved then
    for id, row in pairs(moved) do if row and not records[id] then records[id] = row end end
  end
  return records
end

local function ReserveID(db, id)
  local prefix, suffix = id:match("^(.+)%.(%d+)$")
  local n = tonumber(suffix)
  if prefix == (db.series or db.id) and W.Int(n, 1, MAX_COUNTER) then
    db.sequence = math.max(db.sequence, n)
  end
end

local function RestoreDeliveries(scope)
  local db, missing = W.db, {}
  for id, pending in pairs(db.pending) do
    local copy = type(pending) == "table" and pending.report
    local target = type(copy) == "table" and copy.target
    if not W.ID(id) or type(target) ~= "table" or not W.OrganizationID(pending.community)
      or type(target.scope) ~= "string" or id ~= copy.id or copy.account ~= db.id then
      db.pending[id] = nil
    elseif target.scope == scope then
      local c = W.communities[pending.community]
      local saved = c and c.reports[id]
      -- Older queues had no delivery label. Only a matching copy proves
      -- that the author intended to send this exact report.
      if saved and saved.account == db.id and (saved.delivery == "queued"
        or saved.delivery == nil and W.ValidReport(copy) and W.SameReport(saved, copy)) then
        saved.delivery = "queued"
        db.pending[id] = { community = c.id, report = W.ReportWire(saved) }
      else db.pending[id] = nil end
    else
      -- A pending report from another realmset shares the account's ID space.
      ReserveID(db, id)
    end
  end
  for _, c in pairs(W.communities) do
    for id, r in pairs(c.reports) do
      if r.account == db.id then
        ReserveID(db, id)
        if r.delivery == "queued" and not db.pending[id] then
          -- A lost queue entry can be restored from an explicit queued label.
          -- If two organizations claim the same ID, never guess the recipient.
          if missing[id] == nil then missing[id] = c else missing[id] = false end
        elseif r.delivery ~= "received" and r.delivery ~= "queued" then r.delivery = nil end
      else r.delivery = nil end
    end
  end
  for id, c in pairs(missing) do
    if c then db.pending[id] = { community = c.id, report = W.ReportWire(c.reports[id]) } end
  end
end

function W.LoadScope()
  local scope = W.Scope()
  W.db.scopes[scope] = type(W.db.scopes[scope]) == "table" and W.db.scopes[scope] or {}
  W.communities, W.currentScope = W.db.scopes[scope], scope
  for id, c in pairs(W.communities) do
    if not W.OrganizationID(id) or type(c) ~= "table" or c.id ~= id or c.scope ~= scope then
      W.communities[id] = nil
    else
      c.operations = Index(c, c.operations, OPERATION)
      c.reports = Index(c, c.reports, REPORT)
      c.sequences, c.floors = Counters(c.sequences), Counters(c.floors)
      if not W.Int(c.nextAuthority, 0, W.MAX_MEMBERS) then c.nextAuthority = nil end
      if not W.Int(c.lastSync, 1, 4102444800) then c.lastSync = nil end
      c.synced = c.synced == true
      -- A completed legacy snapshot (or local moderator activation) already
      -- established enablement. A member's old opt-in alone did not.
      c.activated = c.activated == true or c.synced == true
      -- An older version accepted any clock: drop impossible ones and take
      -- the clock from what is left. It also made decisions too large for
      -- any packet; nobody else can hold those, so they are trimmed here.
      c.clock = 0
      for _, op in pairs(c.operations) do
        c.clock = math.max(c.clock, W.FitOperation(op, W.MAX_PACKET).clock)
      end
    end
  end
  RestoreDeliveries(scope)
end

function W.Init()
  if ns.Modules and not ns.Modules.Active("reputation") then return false end
  if W.ready or ns.STANDBY then return W.ready end
  local db = _G.HighgroundReputationNetworkDB
  if type(db) == "table" and db.version ~= nil and db.version ~= W.VERSION then
    W.loadError = ns.Locale:Get("reputation.state.reputation_data_needs_a_newer_addon_version.fce758"); return false
  end
  db = type(db) == "table" and db or {}
  db.version = W.VERSION
  if not W.ID(db.id) then db.id, db.series = NewPrefix(), nil end
  -- W.ID allows 80 bytes, including a dot and up to ten decimal digits.
  if not W.ID(db.series) or #db.series > 69 then db.series = #db.id > 69 and NewPrefix() or nil end
  db.sequence = W.Int(db.sequence, 0, MAX_COUNTER) and db.sequence or 0
  for _, field in ipairs({ "scopes", "settings", "replies", "pending", "sends" }) do
    db[field] = type(db[field]) == "table" and db[field] or {}
  end
  if not W.OrganizationID(db.selected) then db.selected = nil end
  -- Missing preferences use the defaults. An unreadable reply toggle must
  -- not silently opt the character into auto-replies.
  if db.settings.reply ~= nil and type(db.settings.reply) ~= "boolean" then db.settings.reply = false end
  W.db, _G.HighgroundReputationNetworkDB, W.ready = db, db, true
  W.LoadScope()
  W.Changed()
  return true
end
