local _, ns = ...
local Core = ns.Core
ns.Bounty = {}
local Bounty = ns.Bounty

---------------------------------------------------------------------------
-- Bounties: gold put on an enemy player's head. Highground keeps and shares
-- the list; paying the gold is between players.
--
-- Personal bounties alert only their owner. Guild/community submissions
-- stay private to the submitter and native moderators until approved.
-- Communities use owner, leader and moderator roles. Guilds use native
-- officer permissions, falling back to bountyOfficerRank when unavailable.
--
-- Personal, guild and native community buckets hold
-- { name, gold, by, at, note, state, approver, organization }. State is
-- "personal", "pending", "approved" or "removed". `at` versions entries:
-- the newest wins, and removal tombstones prevent stale copies returning.
-- Scope and Organizations own storage boundaries and native identity.
-- Names may contain spaces (WoW Forever has first and last names): never
-- split them on whitespace.
--
-- State owns personal/organization entries; Scope and Organizations select
-- their stores. Public* handles shared offers and claims over core/Network.
-- Pot* combines rewards and delegated claims; Ledger keeps review/payment
-- history. Board*, Details and Form present them; Share/Import handles chat
-- links, Exchange handles offline links, and Driver wires events and scans.
-- Used by other modules: Bounty.Find(name), Bounty.Enabled(),
-- Bounty.Spot(name, class[, quiet]), Bounty.MarkRow(row, name),
-- Bounty.GoldText(b), Bounty.Board.Build/Open/Toggle/Refresh.
---------------------------------------------------------------------------
Bounty.MAX_GOLD = 9999999
Bounty.CMD = ns.BOUNTY_CMD or "/hg bounty" -- named in chat lines (standalone: /hgb)
Bounty.NOTE_MAX = 60

local Util = ns.Util
local Call, Plain = Util.call, Util.value

Bounty.Clean = Util.Clean

-- Events, so the model never calls the files that load after it:
--   added(b)            a local Add (bounty/Alerts.lua records your target)
--   publish(b)          an organization entry changed here (Sync sends it)
--   changed(b, from, was), shared(b, from, zone), claimed(b, from)
--                       guild/community messages (bounty/Sync.lua)
--   updated()           any local change (the board refreshes)
local listeners = {}
function Bounty.Listen(event, fn)
  if ns.Modules and not ns.Modules.Active("bounties") then return end
  listeners[event] = listeners[event] or {}
  table.insert(listeners[event], fn)
end

local NONE = {}
local knownStale -- set by every event; see Bounty.Known
Bounty.changes = 0 -- counts events, so periodic scans can skip unchanged data

-- Each listener runs guarded: one failing does not stop the others. Up to
-- six arguments pass through upvalues instead of per-call tables; a nested
-- event reassigns them, so they are set again before every listener. The
-- listener count is read once: one added during dispatch runs from the next
-- event.
local fn, a1, a2, a3, a4, a5, a6
local function EmitCall() fn(a1, a2, a3, a4, a5, a6) end
function Bounty.Emit(event, ...)
  knownStale, Bounty.changes = true, Bounty.changes + 1
  local list = listeners[event] or NONE
  if select("#", ...) > 6 then
    for i = 1, #list do Util.Guard("bounty", list[i], ...) end
    return
  end
  for i = 1, #list do
    fn, a1, a2, a3, a4, a5, a6 = list[i], ...
    Util.RunGuarded("bounty", EmitCall)
  end
  fn, a1, a2, a3, a4, a5, a6 = nil, nil, nil, nil, nil, nil, nil
end

-- "First Last-Realm" (lowercase) for lookups; nil for unusable names.
function Bounty.Key(name)
  local canon = Core.Canon(name)
  return canon and canon:lower()
end

-- Board rows omit the local realm and mark other realms with " (*)".
-- Detailed views keep realms except on Forever, which hides all suffixes.
function Bounty.Label(name)
  if ns.Caps.hideRealmNames then return Core.DisplayName(name, true) end
  local short, realm = name:match("^([^-]+)-(.+)$")
  if not short or realm == Core.myRealm then return short or name end
  return short .. (FOREIGN_SERVER_LABEL or " (*)")
end

function Bounty.Me()
  return Core.CanonUnit("player") or Core.Canon(Plain(Call(UnitName, "player")))
end

-- Forever hides realm suffixes in the form. Never offer an indistinguishable
-- spelling of the author as a target. Stored identities keep the exact realm.
function Bounty.TargetKey(name)
  local key = Bounty.Key(name)
  return key and ns.Caps.hideRealmNames and key:match("^[^-]+") or key
end

function Bounty.IsMe(name)
  return Bounty.TargetKey(name) == Bounty.TargetKey(Bounty.Me())
end

-- Shared organization services own membership and native rank permissions.
Bounty.InGuild = ns.Guild.InGuild
Bounty.GuildKey = ns.Guild.Key
Bounty.ranks = ns.Guild.ranks
Bounty.ReadRoster = ns.Guild.ReadRoster
function Bounty.IsOfficer(who, organization)
  return Bounty.Organizations.CanModerate(organization, who)
end

-- Personal entries use the host's saved settings through the scope service.
local function Saved(name)
  return Bounty.Scope.Saved(name)
end

function Bounty.Personal()
  return Saved("bountyPersonal")
end

-- The legacy guild API also accepts a native community ID.
function Bounty.Guild(organization) return Bounty.Organizations.Data(organization) end

-- Whether this player sees (and is alerted for) an entry.
function Bounty.Visible(b)
  if b.organization and not Bounty.Organizations.Member(b) then return false end
  if b.state == "personal" or b.state == "approved" then return true end
  return b.state == "pending" and (b.by == Bounty.Me() or Bounty.IsOfficer(nil, b))
end

-- Everything this player can see, highest reward first.
function Bounty.All()
  local out = {}
  for _, pot in ipairs(Bounty.Pot.All()) do
    local source = #pot.contributions == 1 and pot.contributions[1]
    out[#out + 1] = source and not source.id and source or pot
  end
  return out
end

-- Entries that alert: personal, approved, and your own submissions.
local function Alerts(b)
  return b and b.state ~= "removed" and (b.state ~= "pending" or b.by == Bounty.Me()) and b or nil
end

-- Scans ask about every visible player, and most are not bounty targets.
-- Answer those from an index of stored names before walking every record.
-- It covers every saved organization bucket, so membership changes
-- cannot hide a name. Every bounty event marks it stale; it is also
-- rebuilt every few seconds. A possible match still takes the full, live
-- path.
Bounty.KNOWN_REFRESH = 5
local known, knownAt = {}, -math.huge
local function Index(list, byKey)
  for k, b in pairs(list) do
    local key = type(b) == "table" and Bounty.Key(b.name)
    if key then known[key] = true end
    if byKey and type(k) == "string" then known[k] = true end
  end
end

-- Raw names found absent from the current index: kill-order rows and
-- nameplates ask about the same players many times between rebuilds.
local misses, missCount = {}, 0
local function Absent(name)
  return type(name) == "string" and not knownStale and GetTime() - knownAt < Bounty.KNOWN_REFRESH
    and not Util.secret(name) and misses[name] == true
end
local function Miss(name)
  if type(name) == "string" and missCount < 1024 and not Util.secret(name) and not misses[name] then
    misses[name], missCount = true, missCount + 1
  end
end

local function Known(key)
  local now = GetTime()
  if knownStale or now - knownAt >= Bounty.KNOWN_REFRESH then
    wipe(known); wipe(misses); missCount = 0
    knownAt, knownStale = now, false
    Index(Bounty.Personal(), true)
    for _, list in ipairs(Bounty.Organizations.Stored()) do Index(list, true) end
    local P = Bounty.Public
    if P and P.ready then Index(P.Data().offers) end
    if Bounty.Pot then Index(Bounty.Pot.Originals()) end
  end
  return known[key] == true
end

-- False only when no stored bounty record can match this name.
function Bounty.Known(name)
  if Absent(name) then return false end
  local key = Bounty.Key(name)
  if key ~= nil and Known(key) then return true end
  Miss(name)
  return false
end

-- The bounty that alerts on a name. Only the full name matches: WoW
-- Forever's "First Last" names share first names.
function Bounty.Find(name, forAlert)
  if not Bounty.Known(name) then return nil end
  local key = Bounty.Key(name)
  if forAlert and Bounty.Matches and Bounty.Matches.State(name) == "ignored" then return nil end
  local shared = Bounty.Public and Bounty.Public.Find(name, forAlert)
  if shared then return shared end
  local guild
  for _, list in ipairs(Bounty.Organizations.Lists()) do
    local candidate = list[key]
    if Alerts(candidate) and Bounty.Visible(candidate) and Bounty.Pot.Live(candidate) then
      local p = candidate.publicID and Bounty.LinkedOffer(candidate)
      if not candidate.publicID or p and Bounty.Public.Active(p) and (not forAlert
        or Bounty.Public.Funds(p) == "available" and p.gold >= (Core.O("bountyMinGold") or 0)) then
        guild = candidate; break
      end
    end
  end
  return Alerts(Bounty.Personal()[key]) or Alerts(guild)
end

-- Any visible entry on a name (board and commands act on these).
function Bounty.Entry(name)
  if not Bounty.Known(name) then return nil end
  local key = Bounty.Key(name)
  local b = Bounty.Personal()[key]
  if b then return b end
  for _, list in ipairs(Bounty.Organizations.Lists()) do
    b = list[key]
    if b and b.state ~= "removed" and Bounty.Visible(b) then return b end
  end
  return Bounty.Public and Bounty.Public.Find(name)
end

-- Keep local observations and shared location reports when an entry changes.
function Bounty.KeepSighting(b, old)
  if not old then return end
  b.class, b.seenAt, b.seenZone, b.seenBy = old.class, old.seenAt, old.seenZone, old.seenBy
  if Bounty.Sightings then Bounty.Sightings.Copy(b, old, true) end
end

-- Accept a newer entry in the specified organization.
function Bounty.Merge(e, organization)
  local key = Bounty.Key(e.name)
  if not key or type(e.gold) ~= "number" or type(e.at) ~= "number" then return nil end
  if not Bounty.Organizations.Get(organization) then return nil end
  local list = Bounty.Guild(organization)
  local old = list[key]
  if old and old.at >= e.at then return nil end
  if old and old.potID and old.by == e.by and old.state ~= "removed" then
    if not Bounty.Terms.Same(old, e) or Bounty.Clean(old.note) ~= Bounty.Clean(e.note) or e.gold < old.gold
      or e.potID and e.potID ~= old.potID then return nil end
    e.potID, e.potAt, e.expiresAt = old.potID, old.potAt, old.expiresAt
  end
  if old and old.by == e.by and old.state ~= "removed" then e.expiresAt = old.expiresAt or e.expiresAt end
  if e.at < time() - Core.O("bountyDays") * 86400
    and (not e.expiresAt or e.expiresAt + Bounty.Public.CLAIM_WINDOW < time()) then return nil end
  list[key] = { organization = Bounty.Organizations.ID(organization), name = Core.Canon(e.name), gold = e.gold, by = e.by, at = e.at, state = e.state,
    approver = e.approver ~= "" and e.approver or nil, note = e.note ~= "" and e.note or nil,
    publicID = e.publicID or (old and old.by == e.by and old.state ~= "removed" and not old.publicClosed and old.publicID),
    publicClosed = old and old.by == e.by and old.publicID == e.publicID and old.publicClosed }
  list[key].potID, list[key].potAt, list[key].expiresAt = e.potID, e.potAt, e.expiresAt
  Bounty.Terms.Copy(list[key], e)
  Bounty.KeepSighting(list[key], old)
  return list[key]
end

local function Check(name, gold)
  local canon = Bounty.Public.Name(name)
  if not canon then
    return nil, ns.Locale:Get("shared.state.invalid_name.6e8cf1")
  end
  if gold == nil or gold == "" then gold = 0 end -- optional: no reward
  gold = Bounty.Terms.Gold(gold)
  if not gold or gold < 0 or gold > Bounty.MAX_GOLD or gold ~= math.floor(gold) then
    return nil, ns.Locale:Format("shared.state.gold_must_be_empty_or_whole_gold.61feeb", { Bounty_MAX_GOLD = Bounty.MAX_GOLD })
  end
  return canon, gold
end

-- Local changes. Each returns the entry, or nil and a reason.
local function Personal(name, gold, note, terms, audience)
  local canon, g = Check(name, gold)
  if not canon then return nil, g end
  if Bounty.IsMe(canon) then return nil, ns.Locale:Get("shared.formsteps.enter_another_player_s_name.669f81") end
  local validated, err = Bounty.Terms.Validate(terms and terms.killsRequired, terms and terms.killMethods)
  if not validated then return nil, err end
  if Bounty.Public.Own(canon) or Bounty.GuildSource(canon) then return nil, ns.Locale:Get("shared.state.you_already_have_a_live_bounty_on.8687d6") end
  local by = audience and terms.by or Bounty.Me() or "?"
  if not audience or Bounty.IsMe(by) then
    local allowed, warning = Bounty.Public.CheckReward(g * validated.killsRequired)
    if not allowed then return nil, warning end
  end
  local b = { name = canon, gold = g, by = by, at = time(), state = "personal", importAudience = audience,
    note = ns.Text.ClipBytes(Bounty.Clean(note), Bounty.NOTE_MAX) }
  Bounty.Terms.Copy(b, validated)
  local previous = Bounty.Personal()[canon:lower()]
  if previous and previous.by == b.by and previous.potID and Bounty.Pot.Live(previous) then
    if Bounty.Pot.Outstanding(previous) then return nil, ns.Locale:Get("shared.potcontributions.review_outstanding_claims_before_adding_gold.7a15b1") end
    if g < previous.gold or not Bounty.Terms.Same(previous, b) or (b.note or "") ~= (previous.note or "") then
      return nil, ns.Locale:Get("shared.state.a_shared_original_s_terms_cannot_change.316e34")
    end
    b.potID, b.potAt, b.expiresAt = previous.potID, previous.potAt, previous.expiresAt
    b.at = math.max(time(), previous.at + 1)
  end
  Bounty.KeepSighting(b, previous)
  if audience then Bounty.Sightings.Merge(b, terms.intel) end
  if b.note == "" then b.note = nil end
  Bounty.Personal()[canon:lower()] = b
  Bounty.Emit("added", b)
  if not audience then Bounty.Emit("potOriginal", b) end
  return b
end

function Bounty.Add(name, gold, note, terms) return Personal(name, gold, note, terms) end

function Bounty.ImportPersonal(b, audience, replace)
  if Bounty.Personal()[Bounty.Key(b.name)] ~= replace then return nil, ns.Locale:Get("shared.import.your_personal_bounty_changed_review_the_import.0c7897") end
  if replace and replace.potID and Bounty.Pot.Live(replace) then return nil, ns.Locale:Get("shared.state.you_already_have_a_live_bounty_on.8687d6") end
  return Personal(b.name, b.gold, b.note, b, audience)
end

local function Publish(b, state, approver)
  b.state, b.approver = state, approver or b.approver
  b.at = math.max(time(), b.at + 1)
  -- Share an absolute lifetime. Approval, top-ups and recipients' retention
  -- settings cannot extend or shorten the original posting's expiry.
  b.expiresAt = b.expiresAt or Bounty.Pot.Expires(b)
  Bounty.Emit("publish", b)
  return b
end

-- Submit to an organization; its moderators approve their own submissions.
function Bounty.Submit(name, source, organization)
  organization = Bounty.Organizations.ID(organization)
  if not Bounty.Organizations.Member(organization) then
    return nil, organization and ns.Locale:Get("shared.state.join_the_selected_community_first.bc23ae") or ns.Locale:Get("shared.state.not_in_a_guild.36d265")
  end
  local key = Bounty.Key(name)
  if key and Bounty.IsMe(name) then return nil, ns.Locale:Get("shared.formsteps.enter_another_player_s_name.669f81") end
  local p = key and (Bounty.Personal()[key] or source)
  if not p then return nil, ns.Locale:Format("shared.state.no_personal_bounty_on_value2.e48735", { value2 = ns.Core.DisplayName(name, true) }) end
  local old = Bounty.Guild(organization)[key]
  if old and old.state ~= "removed" and not old.publicClosed then return nil, ns.Locale:Format("shared.state.this_organization_already_has_a_bounty_on.a84683", { value2 = ns.Core.DisplayName(p.name, true) }) end
  local shared = Bounty.Public.Own(name)
  if shared and (shared.organization and shared.organization ~= organization or shared.guild and organization) then
    return nil, ns.Locale:Get("shared.state.this_reward_is_already_linked_to_another.e01bb7")
  end
  if shared and not Bounty.Public.CanManage(shared) then return nil, ns.Locale:Format("shared.state.log_into_value2_to_share_this_contribution.ea047a", { value2 = ns.Core.DisplayName(shared.by, true) }) end
  if shared and shared.revision >= 64 then return nil, ns.Locale:Get("shared.state.this_contribution_has_reached_its_edit_limit.b7d2c7") end
  if not shared then
    local allowed, warning = Bounty.Public.CheckReward(Bounty.Terms.Budget(p))
    if not allowed then return nil, warning end
  end
  local b = { organization = organization, name = p.name, gold = shared and shared.gold or p.gold, by = Bounty.Me() or "?", note = shared and shared.note or p.note,
    publicID = shared and shared.id,
    potID = p.by == Bounty.Me() and p.potID or nil, potAt = p.by == Bounty.Me() and p.potAt or nil,
    expiresAt = p.by == Bounty.Me() and p.expiresAt or nil,
    at = math.max(p.at or time(), old and old.at or 0) }
  Bounty.Terms.Copy(b, shared or p)
  Bounty.KeepSighting(b, p)
  Bounty.Guild(organization)[key] = b
  Bounty.Personal()[key] = nil
  local officer = Bounty.IsOfficer(nil, organization)
  Publish(b, officer and "approved" or "pending", officer and Bounty.Me() or nil)
  if shared then Bounty.Public.AttachGuild(shared, b) end
  return b
end

function Bounty.Approve(name, organization)
  local b = Bounty.Guild(organization)[Bounty.Key(name)]
  if not (b and b.state == "pending") then return nil, ns.Locale:Format("shared.state.no_pending_bounty_on_value2.68d4d9", { value2 = ns.Core.DisplayName(name, true) }) end
  if not Bounty.IsOfficer(nil, organization) then return nil, ns.Locale:Get("shared.state.only_guild_officers_or_community_moderators_approve.8beed0") end
  return Publish(b, "approved", Bounty.Me())
end

-- Personal: deleted. Guild: the submitter or an officer takes it down
-- (an officer removing a pending one rejects it).
function Bounty.Remove(name, scope, organization)
  local key = Bounty.Key(name)
  if scope ~= "guild" and key and Bounty.Personal()[key] then
    local b = Bounty.Personal()[key]
    Bounty.Personal()[key] = nil
    for id, imported in pairs(Bounty.Pot.Originals()) do
      if Bounty.Key(imported.name) == key then Bounty.Pot.Originals()[id] = nil end
    end
    return b
  end
  local b = scope == "guild" and Bounty.Guild(organization)[key] or scope ~= "guild" and Bounty.Entry(name)
  if not b then return nil, ns.Locale:Format("shared.share.no_bounty_on_value2.bce987", { value2 = ns.Core.DisplayName(name, true) }) end
  if b.state == "public" then return Bounty.Public.Withdraw(Bounty.Public.Own(name)) end
  if b.by ~= Bounty.Me() and not Bounty.IsOfficer(nil, b) then
    return nil, ns.Locale:Format("shared.state.only_value2_value3.e7210e", { value2 = ns.Core.DisplayName(b.by, true), value3 = (b.organization and ns.Locale:Get("shared.state.or_a_community_moderator_can_remove_it.be1a2c") or ns.Locale:Get("shared.state.or_an_officer_can_remove_it.510510")) })
  end
  return Publish(b, "removed")
end
