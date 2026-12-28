local _, ns = ...
local W = ns.Reputation

function W.ValidReport(r)
  return type(r) == "table" and W.ID(r.id) and W.ID(r.account) and W.String(r.by, 200)
    and W.Actor(r.by) == r.by and W.ValidTarget(r.target) and W.Categories(r.categories) ~= nil
    and W.String(r.note, 280, true) and W.Int(r.revision, 1, 1000000000) and W.Int(r.at, 1, 4102444800)
end

function W.ReportWire(r)
  return { id = r.id, account = r.account, by = r.by, target = W.Copy(r.target), categories = W.Copy(r.categories),
    note = r.note, revision = r.revision, at = r.at }
end

-- Delivery status is private to the sender. Compare the validated report
-- fields without copying and encoding two notes on every snapshot retry.
function W.SameReport(a, b)
  if a.id ~= b.id or a.revision ~= b.revision or a.account ~= b.account or a.by ~= b.by
    or a.at ~= b.at or a.note ~= b.note or a.target.name ~= b.target.name
    or a.target.guid ~= b.target.guid or a.target.scope ~= b.target.scope then return false end
  for category in pairs(a.categories) do if not b.categories[category] then return false end end
  return W.Count(a.categories) == W.Count(b.categories)
end

-- A retry must still refer to the current local revision. The packet in the
-- transport queue can outlive an amendment, a receipt or a snapshot commit.
function W.QueuedReport(c, id, copy)
  local pending, saved = W.db.pending[id], c and c.reports[id]
  return saved and saved.delivery == "queued" and saved.id == id and saved.account == W.db.id
    and pending and pending.community == c.id and pending.report.target.scope == c.scope
    and copy.target.scope == c.scope and W.SameReport(saved, copy)
end

function W.OwnReport(c, target)
  for _, r in pairs(c.reports) do
    if r.account == W.db.id and W.Same(r.target, target) then return r end
  end
end

local function Reviewed(c, target, account)
  local row = W.FindCase(c, target)
  return row and row.reviewed[account] or 0
end

local function Expired(r)
  return r.at < W.Now() - W.REPORT_DAYS * 86400
end

-- A missed receipt can leave a second copy of the note waiting to go out.
-- Clear only this revision and organization, never a later amendment. A
-- snapshot's candidate is private until it commits.
local function Retire(c, r)
  c.reports[r.id] = nil
  if c ~= W.Get(c.id) then return end
  local pending = W.db.pending[r.id]
  local copy = pending and pending.community == c.id and pending.report
  if not copy or copy.id ~= r.id or copy.account ~= r.account or copy.by ~= r.by
    or not W.Int(copy.revision, 1, r.revision)
    or not W.Same(copy.target, r.target) then return end
  W.db.pending[r.id], W.deliveries[r.id] = nil, nil
  for i = #W.outbox, 1, -1 do
    local packet = W.outbox[i].packet
    if packet.community == c.id and packet.kind == "report" and packet.report.id == r.id
      and packet.report.revision <= r.revision then table.remove(W.outbox, i) end
  end
end

-- Returns whether the report is stored, and why not: "invalid" (bad data,
-- sender or identity), "stale" (older or conflicting), "full" or "duplicate".
function W.MergeReport(c, r, sender, attested)
  if not W.Joined(c) or not ns.Organizations.IsMember(c.id, sender) or not W.ValidReport(r) or (attested and not W.CanModerate(c, sender)) or (not attested and sender ~= r.by) then return false, "invalid" end
  local old = c.reports[r.id]
  if old then
    if old.account ~= r.account or old.by ~= r.by or not W.Same(old.target, r.target) then return false, "invalid" end
    if r.revision <= old.revision then return W.SameReport(r, old), "stale" end
  elseif Expired(r) and Reviewed(c, r.target, r.account) >= r.revision then return false, "stale" end
  -- Changing characters or inventing another report ID never adds a second
  -- vote for this account and target. The account ID is not Blizzard-verified,
  -- so one character also has one vote per target and a bounded share.
  local mine, total, replace = 0, 0
  for id, other in pairs(c.reports) do
    if id ~= r.id and (other.account == r.account or other.by == r.by) and W.Same(other.target, r.target) then
      -- The reporter can have pruned the prior report a sync round earlier.
      if other.account ~= r.account or not Expired(other) or r.revision <= other.revision
        or Reviewed(c, other.target, other.account) < other.revision then return false, "duplicate" end
      replace = other
    else
      total = total + 1
      if other.by == r.by then mine = mine + 1 end
    end
  end
  if not old and (mine >= W.REPORTS_PER_MEMBER or total >= W.MAX_REPORTS) then return false, "full" end
  if replace then Retire(c, replace) end
  c.reports[r.id] = W.ReportWire(r)
  W.caseCache[c] = nil
  return true
end

function W.Submit(c, target, categories, note)
  if not W.Joined(c) then return nil, ns.Locale:Get("reputation.reports.choose_one_of_your_guilds_or_communities.487b18") end
  if not W.ValidTarget(target) then return nil, ns.Locale:Get("highground.coachrecords.select_an_exact_player_identity.d6a825") end
  categories = W.Categories(categories)
  if not categories then return nil, ns.Locale:Get("highground.coachrecords.choose_at_least_one_category.2d9bda") end
  if target.name == W.Me() then return nil, ns.Locale:Get("reputation.reports.you_cannot_report_yourself.6630da") end
  local old = W.OwnReport(c, target)
  local reviewed = Reviewed(c, target, W.db.id)
  if old and old.by ~= W.Me() then
    return nil, ns.Locale:Format("reputation.reports.already_reported_on_this_account_log_into.3e6c1d", { old_by = old.by })
  end
  local r = { id = old and old.id or W.NewID(), account = W.db.id, by = W.Me(), target = W.Copy(target),
    categories = categories, note = W.Text(note, 280), revision = math.max(old and old.revision or 0, reviewed) + 1, at = W.Now() }
  if not W.MergeReport(c, r, W.Me()) then return nil, ns.Locale:Get("reputation.reports.the_report_could_not_be_stored_the.7b5a0a") end
  c.reports[r.id].delivery = W.CanModerate(c) and "received" or "queued"
  W.db.pending[r.id] = not W.CanModerate(c) and { community = c.id, report = W.ReportWire(r) } or nil
  W.Changed(c)
  if W.SendReports then W.SendReports(c) end
  return c.reports[r.id]
end

function W.ReportsFor(c, target)
  local out = {}
  for _, r in pairs(c.reports) do if W.Same(r.target, target) then out[#out + 1] = r end end
  table.sort(out, function(a, b) return a.at == b.at and a.id < b.id or a.at > b.at end)
  return out
end

-- Reviewed reports become history after REPORT_DAYS and are dropped, so the
-- store does not fill. Every client applies the same rule to the same
-- decisions, so moderators' report digests agree again after a sync.
function W.PruneReports(c)
  local cutoff, removed = W.Now() - W.REPORT_DAYS * 86400, false
  for _, row in pairs(W.Cases(c)) do
    for account, r in pairs(row.reports) do
      if r.at < cutoff and (row.reviewed[account] or 0) >= r.revision and c.reports[r.id] == r then
        Retire(c, r)
        removed = true
      end
    end
  end
  if removed then W.Changed(c) end
end
