local _, ns = ...
local B, P, E = ns.Bounty, ns.Bounty.Public, ns.Bounty.Exchange
local M, C, encode = B.Pot, ns.Codec, E.Encode

-- A target can have several audiences. A pledge in the same pot is not
-- necessarily on the selected board, even when it belongs to this player.
local function Shared(b)
  if not b then return end
  for _, p in ipairs(b.contributions) do if P.Mine(p) then return p end end
  return b.contributions[1]
end

function E.ForRow(row)
  if row.scope == "public" then return Shared(row.shared) end
  if row.scope == "guild" then return row.guild or row.offer end
  return row.personal or row.offer or row.guild or Shared(row.shared)
end

function E.ForName(name, board)
  if not board then
    local b = B.Entry(name)
    if b and b.state == "public" then return Shared(b) end
    return b
  end
  if board == "global" then return Shared(P.Find(name)) end
  if board == "private" then
    local b = B.Personal()[B.Key(name)]
    if b and M.Audience(b) == "private" then return b end
    return
  end
  if not B.Organizations.Get(board) then return end
  local row = B.BoardModel.Find("guild", name, board)
  if row then return E.ForRow(row) end
end

-- Resolve only the original record. A guild listing may point to a global
-- pledge with the same ID. The guild entry still controls its visibility.
local function Current(b, audience)
  if type(b) ~= "table" or not b.name or not b.by then return end
  local current
  if b.id then
    current = P.Data().offers[b.id]
    if not current or not M.Visible(current) then return end
    if audience == "global" and not (P.Mine(current) or P.Receiving()) then return end
  elseif b.state == "personal" then
    current = B.Personal()[B.Key(b.name)]
    if not current or M.ID(current) ~= M.ID(b) then current = M.Originals()[M.ID(b)] end
  else
    current = B.Guild(b.organization)[B.Key(b.name)]
    if not current or not B.GuildListed(current) then return end
  end
  if current and current.name == b.name and current.by == b.by and M.ID(current) == M.ID(b)
      and M.Audience(current) == audience and M.Live(current) then return current end
end

local function Export(b)
  if b.id then
    local out = E.PotOffer(b)
    -- Funding is deliberately unverified in an offline snapshot.
    out.funds, out.checkedAt, out.fundsRevision = "unknown", 0, 0
    return out
  end
  local id = M.ID(b)
  return B.Terms.Copy({ name = b.name, by = b.by, gold = b.gold, note = b.note or "", at = b.at,
    potID = id, potAt = b.potAt or b.at, expiresAt = M.Expires(b), state = b.state, intel = B.Sightings.Pack(b),
    killsAwarded = math.max(b.killsAwarded or 0, B.Ledger.Progress(b), M.DecisionProgress(id)) }, b)
end

-- Include the selected source exactly once, under its own audience.
local function Entries(b, audience)
  if audience == "community" then return { b }, b end
  local pot, out, root = M.Find(b.name), {}
  for _, p in ipairs(pot and pot.contributions or {}) do
    local scope = M.Audience(p)
    local included = scope == audience and (scope ~= "global" or P.Receiving() or P.Mine(p))
    if included or audience == "guild" and scope == "global" and P.GuildOffer(p) then
      out[#out + 1] = p
      if M.ID(p) == M.ID(b) and p.by == b.by and p.name == b.name then root = p end
    end
  end
  return out, root
end

local function Snapshot(b, audience)
  local current = Current(b, audience)
  if not current then return nil, ns.Locale:Get("shared.potexchange.bounty_unavailable.3d389d") end
  local entries, root = Entries(current, audience)
  if not root then return nil, ns.Locale:Get("shared.potexchange.the_original_reward_is_missing_from_this.dfa9b3") end
  if #entries > 40 then return nil, ns.Locale:Get("shared.potexchange.this_pot_cannot_fit_in_one_bounty.51deb1") end
  -- Community links remain private drafts. Keep the compact HGB2 form
  -- when it can represent a single offer without losing contract history.
  if audience == "community" or #entries == 1 and root.id and not root.contract and not root.potID
      and root.revision <= 1 and (root.killsStarted or 0) == 0 then
    local code, err = encode(root, audience)
    return code, err, current, entries
  end
  local values, original = {}
  for i, p in ipairs(entries) do
    values[i] = Export(p)
    if p == root then original = values[i] end
  end
  local packet = { version = 3, scope = P.Scope(), audience = audience, bounty = original, contributions = values }
  local code = "HGB3-" .. audience:upper() .. ":" .. C.Encode64(C.Pack(packet))
  if #code > E.POT_MAX then return nil, ns.Locale:Get("shared.potexchange.this_pot_is_too_large_for_one.836203") end
  -- Freeze the original terms only after a valid snapshot fits.
  for i, p in ipairs(entries) do
    if not p.id then
      local value = values[i]
      p.potID, p.potAt, p.expiresAt = value.potID, value.potAt, value.expiresAt
    end
  end
  return code, nil, current, entries
end

function E.Encode(b, audience)
  local code, err = Snapshot(b, audience)
  return code, err
end

function E.Link(b, audience)
  local code, err = E.Encode(b, audience)
  return code and E.URLForCode(code) or nil, err
end

local function Present(b, audience, code, entries, mode, updating)
  local total, expires = 0, M.Expires(b)
  for _, p in ipairs(entries) do
    total, expires = total + p.gold, math.min(expires, M.Expires(p))
  end
  local info = { total = total, count = #entries }
  local w = E.OpenShare(b, audience, code, mode, info, updating)
  w.bountySource, w.bountyAudience, w.record = M.ID(b), audience, b
  w.changes, w.expires, w.receiving = B.changes, expires, P.Receiving()
  return w
end

function E.RetireShare()
  local w = E.shareWin
  if not w then return end
  -- A window returning from the Discord address dialog is still inside
  -- the router. Clear its text now and close once navigation has settled.
  w.record, w.bountySource, w.chatPayload = nil, nil, nil
  w.code, w.post, w.bountyURL = nil, nil, nil
  w.box:SetText("")
  w.hint:SetText("")
  w:SetStatus(ns.Locale:Get("bounty.form.changed"), "warning")
  if not ns.Kit.Windows.switching then ns.Kit.Windows.Close(w) end
end

function E.Show(b, audience, mode)
  local code, err, current, entries = Snapshot(b, audience)
  if not code then
    E.RetireShare()
    B.Say(err)
    return
  end
  return Present(current, audience, code, entries, mode)
end

-- Recheck the selected source and channel before preparing a chat draft.
function E.CurrentShare(w)
  local b = Current(w.record, w.bountyAudience)
  if b and M.ID(b) == w.bountySource then return b end
end

function E.RefreshShare()
  local w = E.shareWin
  if not w or w.opening or not w:IsVisible() then return end
  local code, _, current, entries = Snapshot(w.record, w.bountyAudience)
  if not code or M.ID(current) ~= w.bountySource then return E.RetireShare() end
  local changed = code ~= w.code
  if changed or w.language ~= ns.Locale:GetLocale() then
    Present(current, w.bountyAudience, code, entries, w.payloadMode, true)
    if changed then w:SetStatus(ns.Locale:Get("shared.potexchange.pot_updated_press_ctrl_c_to_copy.9d49dd")) end
  else
    w.record, w.changes, w.receiving = current, B.changes, P.Receiving()
  end
  return true
end

-- Check current visibility even in the absence of an event. Repack only
-- after a change, at the first expiry or when explicitly copying again.
local ticker = ns.Util.Ticker(1, function()
  local w = E.shareWin
  if not w or not w:IsVisible() then return end
  if not E.CurrentShare(w) then return E.RetireShare() end
  if B.changes ~= w.changes or P.Receiving() ~= w.receiving or P.Now() >= w.expires then E.RefreshShare() end
end, "bounty share updates", "bounties")

function E.WatchShare(w)
  w:HookScript("OnShow", function()
    ticker.Start()
    if not w.opening then E.RefreshShare() end
  end)
  w:HookScript("OnHide", ticker.Stop)
end

B.Listen("updated", E.RefreshShare)
