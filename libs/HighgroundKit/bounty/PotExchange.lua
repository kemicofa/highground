local _, ns = ...
local B, P, E, C = ns.Bounty, ns.Bounty.Public, ns.Bounty.Exchange, ns.Codec
local M = B.Pot
local decode, import = E.Decode, E.Import
E.LINK = "highground://bounty/"
E.POT_MAX = 32768
local FIELDS = { "id", "contributor", "name", "guid", "gold", "by", "createdAt", "expiresAt", "revision", "state",
  "changedAt", "note", "funds", "checkedAt", "fundsRevision", "closedAt", "winner", "killsRequired", "killMethods",
  "killsAwarded", "killsPaid", "contract", "audience", "killsStarted", "intel", "organization" }

-- Export and review use the same allowlist. Wallet, owner and live
-- membership fields are local to the posting account.
function E.PotOffer(b)
  local out = {}
  for _, key in ipairs(FIELDS) do out[key] = P.Copy(b[key]) end
  out.intel = B.Sightings.Pack(b)
  return out
end

local function Validate(b, audience)
  if type(b) ~= "table" then return nil end
  if b.id then
    local out = E.PotOffer(b)
    if not P.Valid(out) or not P.Active(out) or M.Audience(out) ~= audience
      and not (audience == "guild" and M.Audience(out) == "global") then return nil end
    return out
  end
  if audience == "global" or not P.ValidName(b.name) or not P.ValidName(b.by) or not P.ID(b.potID)
    or not P.Integer(b.gold, 0, B.MAX_GOLD) or not P.Integer(b.at, 1, P.Now() + 30)
    or not P.Integer(b.potAt, 1, b.at) or not P.Integer(b.expiresAt, b.potAt + 1, b.potAt + M.MAX_DURATION)
    or b.expiresAt <= P.Now() or type(b.note) ~= "string" or #b.note > B.NOTE_MAX or B.Clean(b.note) ~= b.note
    or not B.Terms.ValidRecord(b)
    or not P.Integer(b.killsAwarded or 0, 0, B.Terms.Count(b) - 1) then return nil end
  return B.Terms.Copy({ name = b.name, by = b.by, gold = b.gold, note = b.note, at = b.at,
    potID = b.potID, potAt = b.potAt, expiresAt = b.expiresAt, killsAwarded = b.killsAwarded or 0,
    state = "personal", audience = audience, importAudience = audience, intel = B.Sightings.Pack(b) }, b)
end

function E.Decode(text)
  if type(text) ~= "string" or ns.Core.issecret(text) or #text > E.POT_MAX + 8192 then return nil, ns.Locale:Get("shared.potexchange.invalid_bounty_link.6ad0f2") end
  if text:match("^%s*HGB[23]%-%u+:[%w+/=%s]+%s*$") then text = text:gsub("%s+", "") end
  local selected, ambiguous
  local function Choose(code)
    if selected and selected ~= code then ambiguous = true end
    selected = code
  end
  local plain = text:gsub("highground://bounty/([%w:=%-_]+)", function(uri)
    Choose((uri:gsub("%-", "+"):gsub("_", "/"):gsub("^(HGB[23])%+", "%1-")))
    return ""
  end)
  for code in plain:gmatch("HGB[23]%-%u+:[%w+/=]+") do Choose(code) end
  if ambiguous then return nil, ns.Locale:Get("shared.exchangedata.paste_one_bounty_at_a_time.f72bd2") end
  local code = selected and selected:match("^HGB3%-%u+:[%w+/=]+$")
  if not code then return decode(selected or text) end
  local audience, body = code:match("^HGB3%-(%u+):([%w+/=]+)$")
  audience = audience and audience:lower()
  if not ({ private = true, guild = true, community = true, global = true })[audience] or #code > E.POT_MAX then return nil, ns.Locale:Get("shared.potexchange.invalid_pot_code.3fb6a8") end
  local raw = C.Decode64(body)
  local packet = raw and C.Unpack(raw)
  if type(packet) ~= "table" or packet.version ~= 3 or packet.scope ~= P.Scope() or packet.audience ~= audience
    or type(packet.contributions) ~= "table" or #packet.contributions < 1 or #packet.contributions > 40 then return nil, ns.Locale:Get("shared.potexchange.invalid_pot_or_different_realm_faction.32483b") end
  -- A sparse or keyed table can hide unreviewed entries after ipairs stops.
  local count = 0
  for index in pairs(packet.contributions) do
    count = count + 1
    if not P.Integer(index, 1, #packet.contributions) then return nil, ns.Locale:Get("shared.potexchange.invalid_or_duplicate_pot_contribution.8fef70") end
  end
  if count ~= #packet.contributions then return nil, ns.Locale:Get("shared.potexchange.invalid_or_duplicate_pot_contribution.8fef70") end
  local root, entries, ids, authors, accounts = Validate(packet.bounty, audience), {}, {}, {}, {}
  if not root then return nil, ns.Locale:Get("shared.potexchange.the_original_bounty_is_invalid_or_expired.a9b173") end
  for _, value in ipairs(packet.contributions) do
    local b = Validate(value, audience)
    if not b or b.name ~= root.name or ids[M.ID(b)] or authors[B.Key(b.by)]
      or b.contributor and accounts[b.contributor] then return nil, ns.Locale:Get("shared.potexchange.invalid_or_duplicate_pot_contribution.8fef70") end
    if M.ID(b) == M.ID(root) and C.Pack(b) ~= C.Pack(root) then return nil, ns.Locale:Get("shared.potexchange.the_original_reward_does_not_match_the.cf4d97") end
    ids[M.ID(b)], authors[B.Key(b.by)] = true, true
    if b.contributor then accounts[b.contributor] = true end
    entries[#entries + 1] = b
  end
  if not ids[M.ID(root)] then return nil, ns.Locale:Get("shared.potexchange.the_original_reward_is_missing_from_this.dfa9b3") end
  return { version = 3, audience = audience, scope = packet.scope, bounty = root, contributions = entries }
end

-- An offline top-up can only advance an existing offer. It cannot change
-- the target, original terms or the kills this contributor agreed to fund.
local function SameOffer(old, b)
  return old.by == b.by and old.contributor == b.contributor and old.name == b.name
    and old.guid == b.guid and old.createdAt == b.createdAt and old.note == b.note
    and M.Audience(old) == M.Audience(b) and M.SameContract(old.contract, b.contract)
    and (old.killsStarted or 0) == (b.killsStarted or 0) and B.Terms.Same(old, b)
end

function E.Import(packet, replace)
  if type(packet) ~= "table" or packet.version and packet.version ~= 2 and packet.version ~= 3 then
    return nil, ns.Locale:Get("shared.exchangedata.invalid_bounty_import_code.d7c08e")
  end
  if not P.ready and (packet.version == 3 or packet.audience == "global") then
    return nil, P.loadError or ns.Locale:Get("shared.potcontributions.bounties_are_still_loading.4cfe40")
  end
  if packet.version ~= 3 then return import(packet, replace) end
  -- Revalidate every entry before making any change, including when the
  -- review window has been left open across expiry or a realm switch.
  local code = "HGB3-" .. tostring(packet.audience):upper() .. ":" .. C.Encode64(C.Pack(packet))
  local current, err = E.Decode(code)
  if not current then return nil, err end
  local offers, originals, count, changes = P.Data().offers, M.Originals(), 0, {}
  for _ in pairs(offers) do count = count + 1 end
  for _ in pairs(originals) do count = count + 1 end
  local foreign, me = false, B.Me()
  for _, b in ipairs(current.contributions) do
    local mine = b.by == me or b.id and P.Account(b)
    if not mine then foreign = true end
    if b.id then
      local old = offers[b.id]
      if old and old.imported and not SameOffer(old, b) then
        return nil, ns.Locale:Get("shared.potexchange.the_import_changes_the_original_contribution.2f055b")
      end
      if not mine and (not old or old.imported and b.revision > old.revision) then
        if old and (old.state ~= "active" or b.gold < old.gold or b.expiresAt < old.expiresAt
          or (b.killsPaid or 0) < (old.killsPaid or 0) or (b.killsAwarded or 0) < (old.killsAwarded or 0)) then
          return nil, ns.Locale:Get("shared.potexchange.the_update_changes_the_original_contribution.eeb6c5")
        end
        for id, other in pairs(offers) do
          if id ~= b.id and P.Active(other) and B.Key(other.name) == B.Key(b.name)
            and (other.by == b.by or other.contributor == b.contributor) then return nil, ns.Locale:Get("shared.potexchange.this_player_already_has_a_live_reward.d1b748") end
        end
        if not old then count = count + 1 end
        b.imported, b.funds, b.checkedAt, b.fundsRevision = true, "unknown", 0, 0
        b.importAudience = current.audience ~= "global" and current.audience or nil
        b.importers = old and P.Copy(old.importers) or {}
        b.importers[ns.Scope.Character()] = true
        changes[#changes + 1] = b
      elseif not mine and old and old.imported then
        local known = P.Copy(old)
        known.importers = known.importers or {}
        known.importers[ns.Scope.Character()] = true
        changes[#changes + 1] = known
      end
    else
      local own = M.Own(b.name)
      local replacing = own == replace and own and own.state == "personal" and not own.potID and own.by == B.Me()
      if own and not replacing and M.ID(own) ~= M.ID(b) and not (own.contract and own.contract.id == M.ID(b) and own.contract.by == b.by) then
        return nil, ns.Locale:Get("shared.potexchange.you_already_have_a_live_bounty_on.025256")
      end
      local old = M.Source(M.ID(b))
      if not mine then
        if old and not old.id and old.importAudience then
          if old.by ~= b.by or old.name ~= b.name or old.potAt ~= b.potAt or old.expiresAt ~= b.expiresAt
            or not B.Terms.Same(old, b) or (old.note or "") ~= b.note then
            return nil, ns.Locale:Get("shared.potexchange.the_original_completion_terms_cannot_change.6b751f")
          end
          if b.at >= old.at and b.gold >= old.gold and b.killsAwarded >= (old.killsAwarded or 0) then changes[#changes + 1] = b end
        elseif not old then
          for _, other in pairs(originals) do
            if other.by == b.by and other.name == b.name and M.Live(other) then return nil, ns.Locale:Get("shared.potexchange.this_player_already_has_a_live_reward.d1b748") end
          end
          count = count + 1; changes[#changes + 1] = b
        end
      end
    end
  end
  if not foreign then return nil, ns.Locale:Get("shared.exchangedata.this_is_your_contribution_manage_it_on.a3d8d8") end
  if count > P.MAX_OFFERS then return nil, ns.Locale:Get("shared.potexchange.the_bounty_board_is_full.4990b7") end
  for _, b in ipairs(changes) do
    B.Sightings.Copy(b, M.Source(M.ID(b)), true)
    if b.id then offers[b.id] = b
    else
      originals[M.ID(b)] = b
      local old = B.Personal()[B.Key(b.name)]
      if not old or old.by ~= B.Me() or old == replace and not old.potID then B.Personal()[B.Key(b.name)] = b end
    end
  end
  if current.audience == "global" then ns.Core.SetOption("bountyReceive", true); P.TransportTick() end
  P.cache = nil; B.Emit("updated")
  return current.bounty, ns.Locale:Get("shared.potexchange.pot_imported_offline_offers_are_unverified_the.b5688a")
end
