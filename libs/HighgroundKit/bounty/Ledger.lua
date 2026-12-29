local _, ns = ...
local B, Kit = ns.Bounty, ns.Kit
local L = {}
B.Ledger = L
local pending = {}
B.Listen("scope", function() wipe(pending) end)

-- A claim is a player's report, never proof of a kill or gold transfer.
-- Keep the offer snapshot so removing/expiring a bounty keeps its history.
function L.All()
  return B.Scope.Saved("bountyClaims")
end

function L.Tracking(c) return c.personal and not c.ownerOnly and c.by == c.claimant end

function L.Find(name, killedAt)
  local found
  local function Check(c)
    if B.Key(c.name) == B.Key(name) and c.claimant == B.Me() and (not killedAt or c.killedAt == killedAt)
      and (not found or (c.killedAt or c.claimedAt) > (found.killedAt or found.claimedAt)) then found = c end
  end
  for _, c in ipairs(L.All()) do Check(c) end
  for _, c in pairs(B.Public.Data().claims) do Check(c) end
  return found
end

function L.ForBounty(row)
  local found
  local sources = row.pot and row.pot.contributions or row.shared and row.shared.contributions
    or { row.offer or row.guild or row.personal }
  local function Check(c)
    if c.claimant ~= B.Me() and not ((c.state == "claimed" or c.state == "approved") and L.CanManage(c)) then return end
    for _, b in ipairs(sources) do
      if c.pledge == (b.id or b.publicID) and c.public or not c.public and B.Pot.MatchesClaim(c, b) then
        if not found or (c.killedAt or c.claimedAt) > (found.killedAt or found.claimedAt) then found = c end
      end
    end
  end
  for _, c in ipairs(L.All()) do Check(c) end
  for _, c in pairs(B.Public.Data().claims) do Check(c) end
  return found
end

-- Old tracking notes and unanswered reports can age out. Keep approved
-- payments and the paid kills still needed for a live bounty's progress.
L.KEEP = 200
local function Ended(c)
  local contract = type(c.contract) == "table" and c.contract
  return contract and contract.expiresAt or (c.claimedAt or 0) + B.Pot.MAX_DURATION
end
function L.Prune(now, keep)
  local all = L.All()
  keep = keep or L.KEEP
  local reviewing
  if #all > keep then
    reviewing = {}
    for _, c in ipairs(all) do
      if type(c) == "table" and c.state == "claimed" and c.name and Ended(c) + B.Public.CONTRACT_GRACE >= now then
        reviewing[c.name] = true
      end
    end
  end
  for i = #all, 1, -1 do
    local c = all[i]
    if type(c) ~= "table" then table.remove(all, i)
    elseif c.state ~= "approved" then
      local ended = Ended(c)
      if ended + B.Public.CONTRACT_GRACE < now or #all > keep
        and (c.state == "rejected" or c.state == "paid" and not reviewing[c.name] and ended + B.Public.CLAIM_WINDOW < now) then
        if c.id then pending[c.id] = nil end
        table.remove(all, i)
      end
    end
  end
end

-- A kill before the bounty was posted does not count. killedAt is server
-- time and b.at the poster's clock: compare on ours, allowing some skew.
L.CLOCK_TOLERANCE = 300
function L.Before(b, killedAt)
  return killedAt + time() - B.Public.Now() < (b.potAt or b.at or 0) - L.CLOCK_TOLERANCE
end

local function ID(b, from) return table.concat({ b.name, b.by or "", b.at or 0, from or "", b.state == "personal" and "personal" or B.Organizations.Key(b) or b.organization or "" }, ";") end
function L.Record(b, from, killedAt, evidence, cause)
  if not B.Kills.Reportable(evidence or "manual report", cause) then return nil end
  killedAt = killedAt or B.Public.Now()
  if killedAt >= B.Pot.Expires(b) then return nil end
  if b.publicID then
    local p = B.LinkedOffer(b)
    return p and B.Public.GuildClaim(p, from, killedAt, evidence, cause) or nil
  end
  if L.Before(b, killedAt) then return nil end
  local id = ID(b, from) .. (B.Terms.Count(b) > 1 and (";" .. killedAt) or "")
  for _, c in ipairs(L.All()) do if c.id == id then return c end end
  if #L.All() >= B.Public.MAX_CLAIMS then L.Prune(B.Public.Now(), B.Public.MAX_CLAIMS - 1) end
  if #L.All() >= B.Public.MAX_CLAIMS then return nil end
  local reports, awarded = 0, 0
  for _, c in ipairs(L.All()) do
    if B.Pot.MatchesClaim(c, b) then
      if c.claimant == from and c.killedAt == killedAt then return c end
      if c.claimant == from and c.state ~= "rejected" then reports = reports + 1 end
      if c.state == "approved" or c.state == "paid" then awarded = awarded + 1 end
    end
  end
  if reports >= B.Terms.Count(b) or awarded >= B.Terms.Count(b) then return nil end
  local c = { id = id, name = b.name, gold = b.gold, by = b.by, offerAt = b.at,
    claimant = from, killedAt = killedAt, evidence = evidence or "manual report", claimedAt = B.Public.Now(), at = B.Public.Now(), state = "claimed", personal = b.state == "personal",
    organization = b.organization, guild = b.state ~= "personal" and not b.organization and B.GuildKey() or nil, cause = cause and B.Public.Copy(cause) }
  B.Terms.Copy(c, b)
  c.contract = B.Pot.Contract(b)
  c.ownerOnly = b.potID ~= nil
  table.insert(L.All(), 1, c)
  if #L.All() > L.KEEP then L.Prune(B.Public.Now()) end
  if L.win then L.win:Refresh() end
  return c, true
end

function L.CanManage(c, who)
  who = who or B.Me()
  if c.ownerOnly then return c.by == who end
  if c.public then
    local p = B.Public.Data().offers[c.pledge]
    return p ~= nil and B.Public.CanManage(p) and who == B.Me()
  end
  return c.by == who or (not c.personal and (c.organization ~= nil or c.guild ~= nil and c.guild == B.GuildKey())
    and B.IsOfficer(who, c.organization))
end

local CHANGE_ERRORS = { settled = "shared.ledger.this_claim_is_already_settled.b46ca8",
  unknown = "shared.ledger.unknown_claim_state.ff2f4a", unapproved = "shared.ledger.approve_the_claim_before_marking_it_paid.32b8ad",
  obligation = "shared.ledger.an_approved_payment_obligation_cannot_be_cancelled.328913" }
local function AwardError(c)
  local awarded = 0
  for _, other in ipairs(L.All()) do
    if other.name == c.name and other.by == c.by and (other.offerAt == c.offerAt or other.contract and c.contract and other.contract.id == c.contract.id) and other.guild == c.guild and other.organization == c.organization
      and (other.state == "approved" or other.state == "paid") then
      if other.killedAt and other.killedAt == c.killedAt then return "shared.ledger.this_death_has_already_been_approved.a3f892" end
      awarded = awarded + 1
    end
  end
  if awarded >= B.Terms.Count(c) then return "shared.ledger.all_requested_kills_have_already_been_approved.2c1c3f" end
end
function L.Change(c, state)
  if c.public then return B.Public.ChangeClaim(c, state) end
  local current = false
  for _, row in ipairs(L.All()) do if row == c then current = true; break end end
  if not current then return false, ns.Locale:Get("shared.potexchange.bounty_unavailable.3d389d") end
  if not L.CanManage(c) then return false, ns.Locale:Get("shared.ledger.only_the_poster_or_an_organization_moderator.78ed58") end
  local allowed, why = B.Public.ClaimStep(c.state, state)
  if not allowed then return false, ns.Locale:Get(CHANGE_ERRORS[why]) end
  local err = state == "approved" and AwardError(c)
  if err then return false, ns.Locale:Get(err) end
  c.state, c.at, c.reviewedBy = state, math.max(B.Public.Now(), c.at + 1), B.Me()
  if state == "paid" then c.paidAt = B.Public.Now() end
  if not c.personal and (c.organization and B.Organizations.Member(c) or c.guild == B.GuildKey()) then
    local sent, guild = B.Send(L.Encode(c), c.organization), B.Organizations.Get()
    pending[c.id] = not sent and not c.organization and guild and { value = c, guild = guild.id } or nil
  end
  if B.Gold then B.Gold.Record() end
  B.Pot.Decide(c)
  B.Emit("updated")
  return true, state == "paid" and ns.Locale:Get("shared.ledger.marked_paid_manually_no_gold_was_transferred.efd5b8") or (ns.Locale:Format("shared.ledger.claim_state.d9120f", { state = state }))
end

function L.Encode(c)
  if c.cause or c.evidence and c.evidence ~= "manual report" then
    return table.concat({ "5:L", B.Clean(c.name), c.offerAt, B.Clean(c.claimant), c.state, c.at,
      c.killedAt or c.claimedAt, B.Kills.Pack(c.evidence, c.cause) }, ",")
  end
  local text = table.concat({ B.Terms.Custom(c) and "4:L" or "1:L", B.Clean(c.name), c.offerAt, B.Clean(c.claimant), c.state, c.at }, ",")
  return text .. (B.Terms.Custom(c) and ("," .. (c.killedAt or c.claimedAt)) or "")
end

function L.Progress(b)
  local n = 0
  for _, c in ipairs(L.All()) do
    if B.Pot.MatchesClaim(c, b)
      and (c.state == "approved" or c.state == "paid"
        or c.personal and not c.ownerOnly and c.by == B.Me() and c.state == "claimed") then n = n + 1 end
  end
  return n
end

function L.Receive(rest, from, version, organization)
  local killedAt, proof
  if version == "5" then
    rest, proof = rest:match("^(.*),([^,]+)$")
    proof = B.Kills.Unpack(proof)
    if not rest or not proof then return end
  end
  if version == "4" or version == "5" then
    rest, killedAt = rest:match("^(.*),(%d+)$")
    killedAt = tonumber(killedAt)
    if not rest or not killedAt or killedAt > B.Public.Now() + 30 then return end
  end
  local name, offerAt, claimant, state, at = rest:match("^,([^,]+),(%d+),([^,]+),(%a+),(%d+)$")
  offerAt, at = tonumber(offerAt), tonumber(at)
  if not at or at > B.Public.Now() + 30 or killedAt and at < killedAt or not ({ approved = true, paid = true, rejected = true })[state]
    or B.Public.Name(claimant) ~= claimant then return end
  if version == "4" or version == "5" then
    local b = B.Guild(organization)[B.Key(name)]
    if b and not b.publicID and b.at == offerAt and b.state == "approved" and (from == b.by or B.IsOfficer(from, organization)) then
      local c, created = L.Record(b, claimant, killedAt, proof and proof.evidence, proof and proof.cause)
      -- A later report may resolve to the existing single-kill row.
      if created then c.at = 0; c.claimedAt = killedAt end
    end
  end
  for _, c in ipairs(L.All()) do
    if c.organization == organization and c.name == name and c.offerAt == offerAt and c.claimant == claimant and not c.personal and (organization ~= nil or c.guild == B.GuildKey())
      and (killedAt and c.killedAt == killedAt or not killedAt and B.Terms.Count(c) == 1)
      and at > c.at and L.CanManage(c, from) and B.Public.ClaimStep(c.state, state, true)
      and (state == "rejected" or c.state == "approved" or not AwardError(c)) then
      c.state, c.at, c.reviewedBy = state, at, from
      if state == "paid" then c.paidAt = at end
    end
  end
  if L.win then L.win:Refresh() end
  B.Emit("updated")
end

function L.Retry()
  if not next(pending) then return end
  local guild = B.Organizations.Get()
  for id, item in pairs(pending) do
    if not guild or item.guild ~= guild.id or not L.CanManage(item.value) then pending[id] = nil
    elseif B.Send(L.Encode(item.value)) then pending[id] = nil
    else break end
  end
end

function L.Replay(organization, sent, target)
  sent = sent or {}
  for _, c in ipairs(L.All()) do
    if not c.personal and c.organization == organization and (organization ~= nil or c.guild == B.GuildKey()) and c.state ~= "claimed"
      and L.CanManage(c) and sent[c.id] ~= c.at then
      if not B.Send(L.Encode(c), c.organization, target) and (not target or B.Public.FreeSlots() == 0) then return false end
      sent[c.id] = c.at
    end
  end
  return true
end

function L.RetryReports()
  for _, c in ipairs(L.All()) do
    if c.claimant == B.Me() and c.by ~= B.Me() and c.state == "claimed"
      and c.killedAt and B.Public.Now() <= c.killedAt + B.Public.CLAIM_WINDOW then
      if not c.personal and (c.organization and B.Organizations.Member(c) or c.guild ~= nil and c.guild == B.GuildKey()) then
        B.Send(table.concat({ "5:K", B.Clean(c.name), c.killedAt, c.offerAt, B.Kills.Pack(c.evidence, c.cause) }, ","), c.organization)
      elseif c.personal and c.ownerOnly and c.contract then
        B.Public.Retry("report:" .. c.id, c.contract.by, c.killedAt + B.Public.CLAIM_WINDOW,
          function() return B.Pot.Report(c.contract, c.killedAt, c.evidence, c.cause) end)
      end
    end
  end
end

function L.Entry(c)
  local Name = ns.Core.DisplayName
  return { key = c.id, claim = c, title = B.Label(c.name), summary = c.state .. "  ·  " .. c.gold .. "g",
      detail = ns.Locale:Format("shared.ledger.value1_reward_c_gold_g_posted_by.eedf83", { value1 = Name(c.name), c_gold = c.gold, value5 = Name(c.by), value7 = Name(c.claimant), value9 = B.Terms.Summary(c), c_state = c.state, value13 = ns.Util.When(c.claimedAt), value15 = B.Kills.EvidenceText(c.evidence, B.Kills.Confirmed(c)), value17 = B.Kills.CauseText(c.cause), value19 = ns.Util.Exact(c.killedAt or c.claimedAt), value20 = (c.public and (ns.Locale:Format("shared.ledger.shared_contribution_c_pledge_each_kill_is.cd065f", { c_pledge = c.pledge })) or ""), value21 = (c.reviewedBy and (ns.Locale:Format("shared.ledger.reviewed_by_value2.7c9b54", { value2 = Name(c.reviewedBy, true) })) or ""), value22 = (c.paidAt and (ns.Locale:Format("shared.ledger.marked_paid_value2.e03e80", { value2 = ns.Util.When(c.paidAt) })) or "") }) }
end

function L.Entries()
  local out, claims = {}, {}
  for _, c in ipairs(L.All()) do claims[#claims + 1] = c end
  if B.Public then for _, c in pairs(B.Public.Data().claims) do claims[#claims + 1] = c end end
  table.sort(claims, function(a, b) return a.claimedAt > b.claimedAt end)
  for _, c in ipairs(claims) do
    if c.by == B.Me() or c.claimant == B.Me() or L.CanManage(c) then out[#out + 1] = L.Entry(c) end
  end
  return out
end

function L.Focus(w, name, killedAt, claimID)
  local query, selected, index = ns.Core.DisplayName(name), nil, 0
  w:RestoreNavigation({ query = query })
  for i, e in ipairs(w.items) do
    if B.Key(e.claim.name) == B.Key(name) then
      if (not killedAt or e.claim.killedAt == killedAt) and (not claimID or e.key == claimID) then selected, index = e.key, i - 1; break end
    end
  end
  w:RestoreNavigation({ query = query, selected = selected, offset = selected and math.floor(index / w.visible) * w.visible or 0 })
end

function L.Build()
  if not L.win then
    -- Reject cannot be undone: its first click arms it for the selected
    -- claim and relabels it; a second click confirms. Another action, another
    -- claim or closing the window disarms it (Kit.Confirmation).
    local actions, confirm = {}, nil
    for _, choice in ipairs({ { ns.Locale:Get("shared.boardactions.approve.7b2c7f"), "approved" }, { ns.Locale:Get("shared.ledger.mark_paid.938e0a"), "paid" }, { ns.Locale:Get("shared.ledger.reject.2b03b5"), "rejected" } }) do
      local reject = choice[2] == "rejected"
      actions[#actions + 1] = { label = choice[1], enabled = function(e)
        local p = e.claim.public and B.Public.Data().offers[e.claim.pledge]
        return not L.Tracking(e.claim) and L.CanManage(e.claim) and (not p or not p.contract or choice[2] == "paid") and (choice[2] == "paid" and e.claim.state == "approved"
          or choice[2] ~= "paid" and e.claim.state == "claimed")
      end, text = reject and function(e)
        return ns.Locale:Get(e and confirm:Armed(e.key) and "bounty.claims.reject.confirm" or "shared.ledger.reject.2b03b5")
      end or nil, run = function(e)
        if not reject then confirm:Reset()
        elseif not confirm:Request(e.key) then return nil, ns.Locale:Get("bounty.claims.reject.prompt") end
        return L.Change(e.claim, choice[2])
      end }
    end
    L.win = Kit.Browser((ns.FRAME_PREFIX or "Highground") .. "BountyLedger", { title = ns.Locale:Get("shared.ledger.claims_payments.772800"),
      router = B.Navigation.GetRouter(), route = "claims",
      width = 820, height = 680, listRatio = 0.36, rowHeight = 62,
      renderDetail = B.ClaimView.Render, renderRow = B.ClaimView.Row,
      strata = "FULLSCREEN_DIALOG", alpha = 1,
      hint = "",
      state = function() return { error = B.Public.loadError, loading = not B.Public.ready } end,
      data = L.Entries, empty = ns.Locale:Format("shared.ledger.no_kill_reports_yet_value2_offering_a.a5f059", { value2 = B.Kills.Hint() }), actions = actions,
      selected = function(e) if not (e and confirm:Armed(e.key)) then confirm:Reset() end end })
    confirm = Kit.Confirmation(L.win)
    B.Widgets.BrowserHelp(L.win, {
      ns.Locale:Get("shared.ledger.accept_this_kill_report_and_record_that.2aa5a3"),
      ns.Locale:Get("shared.ledger.after_paying_the_hunter_through_the_game.3e51b6"),
      ns.Locale:Get("shared.ledger.decline_a_pending_kill_report_after_review.f0ed6a"),
    })
    local w = L.win
    w.back = ns.Localization.Bind(Kit.Button(w, ns.Locale:Get("shared.board.back_to_board.c4cc8d"), 156, 28, { onClick = function() w:Hide() end }), "shared.board.back_to_board.c4cc8d")
    w.back:SetPoint("TOPRIGHT", -22, -88)
    Kit.Tooltip(w.back, function() return { ns.Locale:Get("shared.ledger.back_to_the_bounty_board.ea51fe"), ns.Locale:Get("shared.ledger.return_to_the_board_without_changing_any.c627f7") } end)
    w.empty = Kit.EmptyState(w, { title = { key = "shared.ledger.from_a_kill_report_to_a_payment.3383f0" },
      message = { key = "shared.ledger.no_kill_reports_yet_hunting_value2_follow.343d48",
        values = function() return { value2 = B.Kills.Hint() } end } })
    w.empty:SetPoint("TOPLEFT", 24, -150)
    local refresh = w.Refresh
    function w:Refresh()
      refresh(self)
      local empty = self.viewState.kind == "empty"
      self.empty:SetShown(empty)
      if empty then self.empty:Layout(self:GetWidth() - 48) end
      self.search:SetShown(not empty); self.search.caption:SetShown(not empty); self.detailScroll:SetShown(not empty)
      self.status:SetShown(not empty)
      for _, button in ipairs(self.actions) do button:SetShown(not empty) end
      -- Reject sits alone on the last row; a longer translation of it (or of
      -- Confirm reject) may use the whole row instead of being clipped.
      local actions = self.actions
      local last, first, second = actions[#actions], actions[1], actions[2]
      if #actions % 2 == 1 and second and Kit.LabelWidth(last) > last:GetWidth() then
        local _, _, _, x1 = first:GetPoint(1)
        local _, _, _, x2 = second:GetPoint(1)
        last:SetWidth(math.min(Kit.LabelWidth(last), x2 + second:GetWidth() - x1))
      end
    end
    w.LayoutPage = function(self) self:Layout(); self.back:SetWidth(self.back.label:GetStringWidth() + 24) end
  end
  return L.win
end

function L.Open(name, killedAt, claimID) return B.Navigation.Open("claims", { name = name, killedAt = killedAt, claimID = claimID }) end

B.Listen("claimed", L.Record)
B.Listen("updated", function() if L.win and L.win:IsShown() then L.win:Refresh() end end)
