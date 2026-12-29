local _, ns = ...
local B, U = ns.Bounty, ns.Util
local P, G = B.Public, B.Gold

function P.Balance() return G.Total() end

-- G.Offers groups each board together. Sum its reports once, using the
-- same ID index that deduplicated the wallet's offers across boards.
local function SumClaims(data, byID)
  for _, c in pairs(data.claims) do
    local item = byID[c.pledge]
    if item and item.data == data then
      if c.state == "approved" then item.approved = (item.approved or 0) + c.gold
      elseif c.state == "claimed" then item.pending = (item.pending or 0) + c.gold end
    end
  end
end

local function Hold(item, now)
  local p = item.offer
  if p.state == "paid" then return 0 end
  local remaining = math.max(0, B.Terms.Count(p) - (p.killsAwarded or 0)) * p.gold
  local untilAt = p.closedAt > 0 and math.min(p.closedAt, p.expiresAt) or p.expiresAt
  local pending = item.pending or 0
  if (p.state == "active" or p.state == "withdrawn") and now <= untilAt + P.CLAIM_WINDOW then
    pending = remaining
  end
  return ((item.approved or 0) + math.min(pending, remaining)) * 10000
end

function P.Hold(p, data)
  local item = { offer = p, data = data or P.Data() }
  SumClaims(item.data, { [p.id] = item })
  return Hold(item, P.Now())
end

local function Wallet()
  local offers, byID = G.Offers()
  local previous
  for _, item in ipairs(offers) do
    if item.data ~= previous then
      SumClaims(item.data, byID)
      previous = item.data
    end
  end
  return offers
end

-- Only unfilled slots expire. Offline characters keep each approved payment
-- separately so it cannot extend the reservation for the other slots.
function P.LegacyObligations(skipGuild)
  local obligations, claims, me, now = {}, B.Scope.Saved("bountyClaims"), B.Me(), P.Now()
  local awards
  for _, c in ipairs(claims) do
    if not c.personal and c.by == me and (c.state == "approved" or c.state == "paid") then
      awards = awards or {}
      local rows = awards[c.name] or {}
      rows[#rows + 1] = c
      awards[c.name] = rows
      if c.state == "approved" then obligations["approved:" .. c.id] = { copper = c.gold * 10000, expiresAt = 0 } end
    end
  end
  for _, list in ipairs(B.Organizations.Lists()) do
    for key, b in pairs(list) do
      local expires = B.Pot.Expires(b)
      if b ~= skipGuild and not b.publicID and b.by == me and b.state ~= "removed" and expires > now then
        key = key .. (b.organization and (":" .. b.organization) or "")
        local rows, awarded = awards and awards[b.name], 0
        for i = 1, rows and #rows or 0 do
          if B.Pot.MatchesClaim(rows[i], b) then awarded = awarded + 1 end
        end
        local slots = B.Terms.Count(b) - awarded
        if slots > 0 then obligations[key .. ":" .. b.at] = { copper = slots * b.gold * 10000, expiresAt = expires } end
      end
    end
  end
  return obligations
end

local function LegacyHold(skipGuild)
  local total = G.OtherHolds()
  for _, hold in pairs(P.LegacyObligations(skipGuild)) do total = total + hold.copper end
  return total
end

function P.Reserved(skip, skipGuild)
  local reserved, now = LegacyHold(skipGuild), P.Now()
  for _, item in ipairs(Wallet()) do
    if item.offer.id ~= skip then reserved = reserved + Hold(item, now) end
  end
  return reserved
end

function P.Available(skip, skipGuild)
  local balance = P.Balance()
  if balance == nil then return nil end
  return math.max(0, balance - P.Reserved(skip, skipGuild))
end

function P.FundingWarning(gold, skip, skipGuild)
  local available = P.Available(skip, skipGuild)
  if gold <= 0 then return nil, available end
  if available == nil then return ns.Locale:Get("shared.funding.your_gold_balance_is_unavailable.c72cf0"), available end
  if gold * 10000 > available then
    return ns.Locale:Format("shared.funding.insufficient_gold_value2_needed_value4_available_after.f2a80f", { value2 = U.Gold(gold), value4 = U.Gold(math.floor(available / 10000)) }), available
  end
  return nil, available
end

function P.CheckReward(gold, skip, skipGuild)
  local warning, available = P.FundingWarning(gold, skip, skipGuild)
  if warning and G.Required() then return false, warning, available end
  if warning then B.Say(ns.Locale:Format("shared.funding.warning_bounty_creation_is_allowed_because_require.e06e0e", { warning = warning })) end
  return true, warning, available
end

function P.CheckFunds(heartbeat, replying)
  if not P.ready then return end
  local balance, list, now = P.Balance(), {}, P.Now()
  if balance then balance = math.max(0, balance - LegacyHold()) end
  for _, item in ipairs(Wallet()) do
    item.hold = Hold(item, now)
    if item.hold > 0 then
      item.claimed = item.approved ~= nil or item.pending ~= nil
      list[#list + 1] = item
    end
  end
  table.sort(list, function(a, b)
    if a.claimed ~= b.claimed then return a.claimed end
    return a.offer.createdAt < b.offer.createdAt or a.offer.createdAt == b.offer.createdAt and a.offer.id < b.offer.id
  end)
  local changed, short, active, refreshed = false, false, P.Data(), false
  for _, item in ipairs(list) do
    local p, hold = item.offer, item.hold
    local state = balance == nil and "unknown" or balance >= hold and "available" or "insufficient"
    if balance then balance = math.max(0, balance - hold) end
    if item.data == active and P.CanManage(p) and (p.funds ~= state or heartbeat or now - (p.checkedAt or 0) >= 120) then
      changed = changed or p.funds ~= state
      short = short or state == "insufficient" and p.funds ~= state
      p.funds, p.checkedAt, p.fundsRevision = state, now, (p.fundsRevision or 0) + 1
      -- A refresh must not also republish every stale balance to all
      -- boards. The independent heartbeat still announces fresh funding.
      if replying then refreshed = true else P.PublishChange(p) end
    end
  end
  if refreshed then P.cache = nil; B.Emit("updated") end
  if short then B.Say(ns.Locale:Get("shared.funding.insufficient_funds_for_your_bounty_commitments_shared.4eb121"))
  elseif changed then B.Say(ns.Locale:Get("shared.funding.bounty_funding_status_updated_open_the_board.bbae92")) end
end
