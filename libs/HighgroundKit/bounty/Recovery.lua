local _, ns = ...
local B, Saved = ns.Bounty, ns.Saved
local P, R = B.Public, {}
B.Recovery = R

-- Saved rows can predate today's wire format or come from another realm
-- and clock. Check the shapes needed by readers without replaying messages.
-- Keep unreadable originals outside the active collections, in their scope.
local changed
local function Keep(store, bucket, key, row)
  local recovery = Saved.Table(Saved.Table(store, "bountyRecovery"), bucket)
  if recovery[key] == nil then recovery[key] = Saved.Copy(row) end
  changed = true
end

local function Collection(store, name)
  local value = store[name]
  if value ~= nil and type(value) ~= "table" then
    Keep(store, "collections", name, value)
    store[name] = nil
    return nil
  end
  return value
end

local function Text(value) return type(value) == "string" and value:find("%S") ~= nil end
local function Time(value) return P.Integer(value, 0, 100000000000) end
local function Optional(value, kind) return value == nil or type(value) == kind end
local function Terms(b)
  if type(b.killsRequired) == "string" and b.killsRequired:match("^%d+$") then
    local n = tonumber(b.killsRequired)
    if P.Integer(n, 1, B.Terms.MAX_KILLS) then b.killsRequired = n end
  end
  return (b.killsRequired == nil or P.Integer(b.killsRequired, 1, B.Terms.MAX_KILLS))
    and Optional(b.killMethods, "string") and Optional(b.organization, "string")
    and (b.killsStarted == nil or P.Integer(b.killsStarted, 0, B.Terms.Count(b)))
end
local function Contract(c)
  return c == nil or type(c) == "table" and P.ID(c.id) and Text(c.by) and Text(c.name)
    and Time(c.at) and Time(c.expiresAt) and Terms(c) and Optional(c.note, "string") and Text(c.audience)
end
local function Reward(b)
  return type(b) == "table" and Text(b.name) and Text(b.by) and P.Integer(b.gold, 0, B.MAX_GOLD)
    and Terms(b) and Contract(b.contract)
end

local OFFERS = { active = true, withdrawn = true, claimed = true, paid = true }
local CLAIMS = { claimed = true, approved = true, rejected = true, paid = true }
local LOCAL = { personal = true, approved = true, pending = true, removed = true }

local function Snapshot(p, id)
  return Reward(p) and p.id == id and P.ID(id) and P.ID(p.contributor) and Time(p.createdAt)
    and Time(p.expiresAt) and Time(p.changedAt) and P.Integer(p.revision, 1, 1000000)
end

local function Offer(p, id)
  return Snapshot(p, id) and p.gold > 0 and OFFERS[p.state] and Time(p.closedAt)
    and Optional(p.note, "string") and Optional(p.guid, "string") and Optional(p.winner, "string")
    and Optional(p.guild, "string") and Optional(p.guildID, "string") and Optional(p.walletScope, "string")
    and Optional(p.importers, "table") and Optional(p.audience, "string")
    and (p.killsAwarded == nil or P.Integer(p.killsAwarded, 0, B.Terms.Count(p)))
    and (p.killsPaid == nil or P.Integer(p.killsPaid, 0, B.Terms.Count(p)))
end

local function Claim(c)
  return Reward(c) and Text(c.id) and Text(c.claimant) and CLAIMS[c.state]
    and Time(c.claimedAt) and Time(c.at) and (c.killedAt == nil or Time(c.killedAt))
    and (c.paidAt == nil or Time(c.paidAt)) and Optional(c.reviewedBy, "string")
end

local function Proof(c, store, bucket)
  if Optional(c.evidence, "string") and B.Kills.ValidCause(c.cause) then return end
  Keep(store, bucket, c.id, { evidence = c.evidence, cause = c.cause })
  if not Optional(c.evidence, "string") then c.evidence = "manual report" end
  if not B.Kills.ValidCause(c.cause) then c.cause = nil end
end

local function PublicClaim(c, id, store)
  local valid = Claim(c) and c.id == id and P.ID(id) and P.ID(c.pledge) and P.ID(c.contributor)
    and Time(c.killedAt) and Time(c.offerExpiresAt) and P.Integer(c.revision, 1, 4)
    and P.Integer(c.offerRevision, 1, 1000000) and (c.decision == nil or P.ID(c.decision))
  if valid then Proof(c, store, "proof"); c.public = true end
  return valid
end

local function Sighting(b, key, store, bucket)
  if (b.seenAt == nil or Time(b.seenAt)) and Optional(b.seenZone, "string")
    and Optional(b.seenBy, "string") and Optional(b.class, "string") then return end
  Keep(store, bucket, key, { at = b.seenAt, zone = b.seenZone, by = b.seenBy, class = b.class })
  if not Time(b.seenAt) then b.seenAt = nil end
  if not Optional(b.seenZone, "string") then b.seenZone = nil end
  if not Optional(b.seenBy, "string") then b.seenBy = nil end
  if not Optional(b.class, "string") then b.class = nil end
end

local function Entry(b, key, store, bucket)
  local valid = Reward(b) and LOCAL[b.state] and Time(b.at)
    and (b.expiresAt == nil or Time(b.expiresAt)) and (b.potAt == nil or Time(b.potAt))
    and Optional(b.potID, "string") and Optional(b.publicID, "string")
    and Optional(b.approver, "string") and Optional(b.note, "string")
    and (b.killsAwarded == nil or P.Integer(b.killsAwarded, 0, B.Terms.Count(b)))
  if valid then Sighting(b, key, store, bucket or "sightings") end
  return valid
end

local function Decision(d, id)
  return type(d) == "table" and id == d.id and P.ID(id) and P.ID(d.contract)
    and Text(d.claimant) and Text(d.name) and Text(d.owner) and Time(d.killedAt) and Time(d.claimedAt)
    and Time(d.at) and (d.state == "approved" or d.state == "rejected") and Optional(d.organization, "string")
    and Optional(d.evidence, "string") and B.Kills.ValidCause(d.cause)
end

local function Map(store, name, valid)
  local rows = Collection(store, name)
  if not rows then return end
  for key, row in pairs(rows) do
    if not valid(row, key, store) then Keep(store, name, key, row); rows[key] = nil end
  end
end

-- Keep the original order, including valid rows after holes in a saved list.
local function List(store, name, valid)
  local rows = Collection(store, name)
  if not rows then return end
  local count, last = 0, 0
  for i, row in pairs(rows) do
    if not P.Integer(i, 1, 1000000000) or not valid(row, store) then
      Keep(store, name, i, row)
      rows[i] = nil
    else
      count, last = count + 1, math.max(last, i)
    end
  end
  if count == last then return end
  local order = {}
  for i in pairs(rows) do order[#order + 1] = i end
  table.sort(order)
  for to, from in ipairs(order) do
    if to ~= from then rows[to], rows[from] = rows[from], nil end
  end
end

local function RecoverOffer(p, id, store)
  if not Offer(p, id) then return false end
  Sighting(p, id, store, "sightings")
  if type(p.history) ~= "table" then
    if p.history ~= nil then Keep(store, "histories", id, p.history) end
    p.history = P.Mine(p) and {} or nil
  else
    for rev, row in pairs(p.history) do
      if not Snapshot(row, id) or rev ~= row.revision then
        Keep(store, "history." .. id, rev, row)
        p.history[rev] = nil
      end
    end
  end
  if not Time(p.checkedAt) or not P.Integer(p.fundsRevision, 0, 1000000000) or not Text(p.funds) then
    Keep(store, "funding", id, { checkedAt = p.checkedAt, funds = p.funds, fundsRevision = p.fundsRevision })
    p.checkedAt, p.funds = 0, "unknown"
    if not P.Integer(p.fundsRevision, 0, 1000000000) then p.fundsRevision = 0 end
  end
  p.note, p.guid, p.winner = p.note or "", p.guid or "", p.winner or ""
  return true
end

local function Delivery(d)
  return type(d) == "table" and Time(d.at) and Time(d.nextAt) and Time(d.attempts)
    and (d.expires == nil or Time(d.expires))
end

-- A lost or rolled-back sequence must never replace a saved offer or claim.
local function Reserve(db, id)
  if type(id) ~= "string" then return end
  local owner, n = id:match("^(.+)%.(%d+)$")
  if owner == db.id then
    n = tonumber(n)
    if P.Integer(n, 1, 1000000000) then db.sequence = math.max(db.sequence, n) end
  end
end

function R.Network(db)
  db.scopes = Collection(db, "scopes") or {}
  for key, data in pairs(db.scopes) do
    if type(data) ~= "table" then
      Keep(db, "scopes", key, data)
      db.scopes[key] = nil
    else
      data.offers = Collection(data, "offers") or {}
      data.claims = Collection(data, "claims") or {}
      for id in pairs(data.offers) do Reserve(db, id) end
      for id, c in pairs(data.claims) do
        Reserve(db, id)
        if type(c) == "table" then Reserve(db, c.pledge) end
      end
      Map(data, "offers", RecoverOffer)
      Map(data, "claims", PublicClaim)
      Map(data, "decisions", Decision)
      Map(data, "deliveries", Delivery)
    end
  end
  local characters = type(db.scoped) == "table" and db.scoped.character
  if type(characters) ~= "table" then return end
  for _, data in pairs(characters) do
    local suggestions = type(data) == "table" and data.bountySuggestions
    local events = type(suggestions) == "table" and suggestions.events
    if type(events) == "table" then
      for _, row in pairs(events) do if type(row) == "table" then Reserve(db, row.id) end end
    end
  end
end

local function LocalClaim(c, store)
  if not (Claim(c) and not c.public and Time(c.offerAt) and Optional(c.guild, "string")) then return false end
  Proof(c, store, "proof")
  return true
end

local function Kill(k)
  return type(k) == "table" and Text(k.name) and Text(k.hunter) and Time(k.killedAt)
    and Optional(k.evidence, "string") and B.Kills.ValidCause(k.cause)
end

local function Organizations(store, name, buckets)
  if not buckets then return end
  for key, rows in pairs(buckets) do
    if type(rows) ~= "table" then Keep(store, name, key, rows); buckets[key] = nil
    else
      local bucket = name .. "." .. tostring(key)
      local sightings = bucket .. ".sightings"
      for k, row in pairs(rows) do
        if not Entry(row, k, store, sightings) then Keep(store, bucket, k, row); rows[k] = nil end
      end
    end
  end
end

function R.Local()
  local character, social = ns.Scope.Store("character"), ns.Scope.Store("social")
  Map(character, "bountyPersonal", Entry)
  List(character, "bountyKills", Kill)
  Map(character, "bountyMatchesAt", Time)
  List(ns.Scope.Store("faction"), "bountyClaims", LocalClaim)
  Organizations(social, "bountyGuild", Collection(social, "bountyGuild"))
  local communities = Collection(social, "bountyOrganizations")
  if communities then Organizations(social, "bountyOrganizations", Collection(communities, ns.Scope.Social())) end
  if P.ready then Map(ns.Scope.Store("character", P.db), "bountyOriginals", Entry) end
  if changed then
    changed = nil
    B.Say(ns.Locale:Get("bounty.recovery.notice"))
  end
end
