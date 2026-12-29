local _, ns = ...
local B, U = ns.Bounty, ns.Util
local K = { recent = {}, fatal = {} }
B.Kills = K
local SPELLS = { SPELL_DAMAGE = true, SPELL_PERIODIC_DAMAGE = true, RANGE_DAMAGE = true,
  DAMAGE_SHIELD = true, DAMAGE_SPLIT = true, SPELL_INSTAKILL = true }
local ENVIRONMENT = ns.Localization.Define(ns.Localization.Define({ FALLING = ns.Locale:Get("shared.kills.fall_damage.30d901"), DROWNING = ns.Locale:Get("shared.terms.drowning.1998e4"), FATIGUE = ns.Locale:Get("shared.kills.fatigue.849afd"),
  FIRE = ns.Locale:Get("shared.kills.fire.78baeb"), LAVA = ns.Locale:Get("shared.kills.lava.b9a3fb"), SLIME = ns.Locale:Get("shared.kills.slime.1d4b24") }, { DROWNING = "shared.terms.drowning.1998e4", FATIGUE = "shared.kills.fatigue.849afd", FIRE = "shared.kills.fire.78baeb", LAVA = "shared.kills.lava.b9a3fb", SLIME = "shared.kills.slime.1d4b24" }), { FALLING = "shared.kills.fall_damage.30d901" })
local EVIDENCE = { ["manual report"] = true, ["observed killing blow"] = true, ["honor credit"] = true, ["observed death"] = true }

function K.ValidEvidence(value) return EVIDENCE[value] == true end

function K.EvidenceText(evidence, localLog)
  if evidence == "observed killing blow" then
    return localLog and ns.Locale:Get("shared.kills.killing_blow_confirmed_by_your_combat_log.bf9a3d") or ns.Locale:Get("shared.kills.hunter_s_addon_detected_a_killing_blow.93ad54")
  end
  return ({ ["honor credit"] = ns.Locale:Get("shared.kills.honor_credit_detected_may_include_assists.ed1c78"),
    ["observed death"] = ns.Locale:Get("shared.kills.death_observed_killer_unconfirmed.550d87"),
    ["manual report"] = ns.Locale:Get("shared.kills.manual_report_killing_blow_unconfirmed.55b335") })[evidence] or evidence or ns.Locale:Get("shared.kills.manual_report.cc4c84")
end

function K.Confirmed(c)
  if c.previewManage ~= nil then return false end
  for _, item in ipairs(K.History()) do
    if B.Key(item.name) == B.Key(c.name) and item.hunter == c.claimant and item.killedAt == c.killedAt
      and item.evidence == "observed killing blow" then return true end
  end
  return false
end

function K.Hint()
  return ns.Caps.combatLog and ns.Locale:Get("shared.kills.kills_are_reported_automatically_use_report_kill.6bac93")
    or ns.Locale:Get("shared.kills.named_honor_credit_is_reported_automatically_it.9395c7")
end

local CAUSE_KEYS = { event = true, spellID = true, spellName = true, environment = true, pet = true }
function K.ValidCause(cause)
  if cause == nil then return true end -- older reports have no cause
  if type(cause) ~= "table" or type(cause.event) ~= "string" then return false end
  for key in pairs(cause) do
    if not CAUSE_KEYS[key] then return false end
  end
  if cause.pet ~= nil and type(cause.pet) ~= "boolean" then return false end
  if SPELLS[cause.event] then
    return B.Public.Integer(cause.spellID, 1, 10000000) and type(cause.spellName) == "string"
      and #cause.spellName > 0 and #cause.spellName <= 128 and not cause.spellName:find("[%c|]") and cause.environment == nil
  end
  if cause.spellID ~= nil or cause.spellName ~= nil then return false end
  return cause.event == "SWING_DAMAGE" and cause.environment == nil
    or cause.event == "ENVIRONMENTAL_DAMAGE" and ENVIRONMENT[cause.environment] ~= nil
end

-- Uncredited observations belong in local history only. Every claim path,
-- including imported and organization reports, uses the same boundary.
function K.Reportable(evidence, cause)
  return evidence ~= "observed death" and K.ValidEvidence(evidence) and K.ValidCause(cause)
end

function K.CauseText(cause)
  if not cause or not K.ValidCause(cause) then return ns.Locale:Get("shared.kills.cause_unavailable.e648ef") end
  local text = cause.spellName or ENVIRONMENT[cause.environment] or ns.Locale:Get("shared.kills.melee_attack.6206f3")
  if cause.event == "SPELL_PERIODIC_DAMAGE" then text = ns.Locale:Format("shared.kills.text_damage_over_time.4cef14", { text = text }) end
  if cause.event == "DAMAGE_SHIELD" then text = ns.Locale:Format("shared.kills.text_damage_shield.254d2e", { text = text }) end
  return text .. (cause.pet and ns.Locale:Get("shared.kills.pet.fb5cb1") or "")
end

function K.History() return B.Scope.Saved("bountyKills") end

function K.Record(b, evidence, guid, at, cause)
  local history = K.History()
  local item = { name = b.name, guid = guid, killedAt = at, evidence = evidence,
    cause = cause and B.Public.Copy(cause), hunter = B.Me() }
  table.insert(history, 1, item)
  while #history > 200 do table.remove(history) end
  return item
end

function K.Latest(name)
  for _, item in ipairs(K.History()) do if B.Key(item.name) == B.Key(name) then return item end end
end

function K.Pack(evidence, cause)
  return ns.Codec.Encode64(ns.Codec.Pack({ evidence = evidence or "manual report", cause = cause }))
end

function K.Unpack(text)
  if type(text) ~= "string" or #text > 1024 then return end
  local value = ns.Codec.Unpack(ns.Codec.Decode64(text))
  if type(value) == "table" and K.Reportable(value.evidence, value.cause) then return value end
end

-- A named honor award includes assists. Never call it a verified killing blow.
function K.HonorName(message)
  local name = ns.Honor.Name(message)
  if not name then return end
  local canon = ns.Core.Canon(name)
  if ns.Caps.hideRealmNames or name:find("-", 1, true) then return canon end
  -- A short Retail honor line usually means our realm. Do not send a
  -- reward report when the journal or active rewards contradict that.
  if not B.Known(name) then return end
  local key, short = B.Key(name), name:lower() .. "-"
  if ns.NearbyHistory then
    local known, ambiguous = ns.NearbyHistory.KnownName(name)
    if ambiguous or known and B.Key(known) ~= key then return end
  end
  for _, pot in ipairs(B.Pot.All()) do
    local other = B.Key(pot.name)
    if other and other ~= key and other:sub(1, #short) == short then return end
  end
  return canon
end

function K.Handle(name, evidence, guid, cause, killedAt)
  if not B.Enabled() or not B.Known(name) then return end
  local key, now = B.Key(name), GetTime()
  if not key or now - (K.recent[key] or -math.huge) < 5 then return end
  -- Death reports require exact identity. Sighting-only first-name matching
  -- must not claim another Forever character's bounty.
  local shared = B.Public.Find(name)
  local groups, personal = {}, B.Personal()[key]
  for _, entry in ipairs(B.Organizations.Entries(key)) do
    local linked = B.LinkedOffer(entry)
    if B.Key(entry.name) == key and entry.state == "approved"
      and (not guid or not linked or linked.guid == "" or linked.guid == guid) then groups[#groups + 1] = entry end
  end
  if guid and shared then
    local matches, gold, pledged = {}, 0, 0
    for _, offer in ipairs(shared.contributions) do
      if offer.guid == "" or offer.guid == guid then
        matches[#matches + 1] = offer; pledged = pledged + offer.gold
        if B.Public.Funds(offer) == "available" then gold = gold + offer.gold end
      end
    end
    shared = #matches > 0 and B.Public.Copy(shared) or nil
    if shared then shared.contributions, shared.gold, shared.pledgedGold = matches, gold, pledged end
  end
  local pot = B.Pot.Find(name)
  if personal and guid and personal.guid and personal.guid ~= "" and personal.guid ~= guid then personal = nil end
  local b = shared or groups[1] or personal
  if not b and pot then
    for _, entry in ipairs(pot.contributions) do
      if not guid or not entry.guid or entry.guid == "" or entry.guid == guid then b = entry; break end
    end
  end
  if not b then return end
  for k, at in pairs(K.recent) do if now - at >= 5 then K.recent[k] = nil end end
  K.recent[key] = now
  killedAt = killedAt or B.Public.Now()
  local reported, message
  local record = K.Record(b, evidence, guid, killedAt, cause)
  if pot and K.Reportable(evidence, cause) then
    reported, message = B.Pot.Claim(pot, killedAt, evidence, true, cause, guid)
  end
  record.reported = reported ~= nil
  record.reportText = message or (evidence == "observed death" and ns.Locale:Get("shared.kills.no_report_sent_the_game_did_not.d1e446")
    or ns.Locale:Get("shared.kills.no_eligible_reward_to_report_this_observation.a0ad4c"))
  -- Screenshots and the killed poster do not depend on funding, alert
  -- minimums, or whether a claim could be sent (including one's own offer).
  B.Proof.Show(b, evidence, killedAt, cause, record.reportText)
  B.Say(ns.Core.DisplayName(b.name) .. ": " .. K.EvidenceText(evidence, true) .. ". " .. record.reportText)
  B.Emit("updated")
end

-- Independent credit can arrive after environmental or transferred damage.
-- Keep arrival order for the poster queue, and retire each pending event
-- by victim. One timer covers the same two seconds as the cause lookup.
local grace, pending, alarm = 2, {}
local function Forget(guid)
  local hit = K.fatal[guid]
  if not hit then return end
  K.fatal[guid] = nil
  for i = 1, #pending do
    if pending[i] == hit then table.remove(pending, i); break end
  end
  if #pending == 0 then alarm.Stop() end
  return hit
end

local function Observe()
  local now = GetTime()
  while pending[1] and pending[1].at + grace <= now + 0.000001 do
    local hit = table.remove(pending, 1)
    K.fatal[hit.guid] = nil
    if hit.scope == ns.Scope.Character() then
      U.Guard("bounty observation", K.Handle, hit.name, "observed death", hit.guid, hit.cause, hit.killedAt)
    end
  end
  if pending[1] then alarm.Start(pending[1].at + grace - now, Observe) end
end

local function WaitForCredit(name, guid, cause)
  local scope = ns.Scope.Character()
  if not scope or K.fatal[guid] or #pending >= 256 then return end
  local hit = { at = GetTime(), killedAt = B.Public.Now(), name = name, guid = guid, cause = cause, scope = scope }
  K.fatal[guid], pending[#pending + 1] = hit, hit
  alarm = alarm or U.Delay("bounty observations", true)
  if not alarm.pending then alarm.Start(grace, Observe) end
end

function K.CombatLog()
  if not B.Enabled() then return end
  local _, sub, _, source, _, _, _, guid, name, flags, _, a, b, c, _, e = CombatLogGetCurrentEventInfo()
  -- Most events are neither kills nor lethal hits. Reject them before
  -- reading GUIDs, constructing a cause or walking a full reward board.
  if U.secret(sub) then return end
  local overkill
  if sub == "SWING_DAMAGE" then overkill = b
  elseif sub == "ENVIRONMENTAL_DAMAGE" then overkill = c
  elseif SPELLS[sub] then overkill = sub == "SPELL_INSTAKILL" and 0 or e
  elseif sub ~= "PARTY_KILL" then return end
  guid, name = U.value(guid), U.value(name)
  if type(guid) ~= "string" or guid == "" or type(name) ~= "string" or name == "" then return end
  if not guid:find("^Player%-.") and not (U.plain(flags) and type(flags) == "number" and bit.band(flags, 0x400) ~= 0) then return end
  if sub ~= "PARTY_KILL" and not (U.plain(overkill) and type(overkill) == "number" and overkill >= 0 and overkill < math.huge) then
    Forget(guid); return
  end
  source = U.value(source)
  local identified = type(source) == "string" and source ~= ""
  local mine = identified and source == U.read(UnitGUID, "player")
  local pet = identified and source == U.read(UnitGUID, "pet")
  if sub == "PARTY_KILL" then
    if not (mine or pet) then return end
    local hit = Forget(guid)
    if hit and (hit.scope ~= ns.Scope.Character() or GetTime() - hit.at > grace or B.Key(hit.name) ~= B.Key(name)) then hit = nil end
    K.Handle(name, "observed killing blow", guid, hit and hit.cause, hit and hit.killedAt)
    return
  end
  local indirect = sub == "ENVIRONMENTAL_DAMAGE" or sub == "DAMAGE_SPLIT"
  if not indirect then
    Forget(guid)
    if not (mine or pet) then return end
  end
  if not B.Known(name) then return end
  local cause
  if sub == "SWING_DAMAGE" then cause = { event = sub }
  elseif sub == "ENVIRONMENTAL_DAMAGE" then cause = { event = sub, environment = U.value(a) }
  else cause = { event = sub, spellID = U.value(a), spellName = U.value(b) } end
  if not K.ValidCause(cause) then Forget(guid); return end
  if indirect then return WaitForCredit(name, guid, cause) end
  if pet then cause.pet = true end
  K.Handle(name, "observed killing blow", guid, cause)
end

function K.Honor(_, message)
  if not B.Enabled() then return end
  local name = K.HonorName(message)
  if name then K.Handle(name, "honor credit") end
end

B.Listen("scope", function()
  if alarm then alarm.Stop() end
  wipe(pending); wipe(K.recent); wipe(K.fatal)
end)
