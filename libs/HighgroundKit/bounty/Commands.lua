local _, ns = ...
local Commands, Core = ns.Commands, ns.Core
local CMD = ns.BOUNTY_CMD or "/hg bounty"

local USAGE = ns.Locale:Format("shared.commands.cmd_board_list_add_gold_name_note.cf3ad9", { CMD = CMD })

-- The name as typed, keeping case and spaces; "target" reads your target.
local function NameArg(text)
  text = ns.Util.Trim(text)
  if text:lower() == "target" then
    return (ns.Bounty.Board.TargetPlayer())
  end
  return text ~= "" and text or nil
end

-- Optional audience and format follow a semicolon, never part of a name.
local function Export(text, say)
  local name, options = text:match("^([^;]*)(.*)$")
  local board, format
  for value in options:gmatch(";([^;]*)") do
    value = ns.Util.Trim(value):lower()
    if not format and (value == "link" or value == "code" or value == "post") then
      format = value
    elseif not format and not board and (value == "private" or value == "global"
        or value == "guild" or ns.Bounty.Organizations.ValidID(value)) then
      board = value
    else return say(ns.CommandCatalog.Usage("bounty export")) end
  end
  local target = NameArg(name)
  if not target then return say(ns.CommandCatalog.Usage("bounty export")) end
  local E = ns.Bounty.Exchange
  local b = E.ForName(target, board)
  if not b then
    E.RetireShare()
    return say(ns.Locale:Get("shared.commands.no_bounty_to_export.4b6690"))
  end
  E.Show(b, ns.Bounty.Pot.Audience(b), format)
end

-- /hg bounty: bounties (bounty/). Names may contain spaces. Actions and
-- their messages are shared with the board (bounty/Messages.lua).
function Commands.bounty(arg, msg, say)
  local Bounty = ns.Bounty
  local M = Bounty.Messages
  local raw = (msg or ""):match("^%S+%s*(.-)%s*$") or ""
  local sub, rest = raw:match("^(%S*)%s*(.-)$")
  sub = sub:lower()
  if sub == "" or sub == "board" then
    Bounty.Board.Toggle()
  elseif sub == "shared" then
    Bounty.Public.Command(rest)
  elseif sub == "import" then
    Bounty.Exchange.OpenImport(rest)
  elseif sub == "export" then
    Export(rest, say)
  elseif sub == "claims" then
    Bounty.Ledger.Open()
  elseif sub == "gold" then
    Bounty.GoldView.Open()
  elseif sub == "suggestions" then
    Bounty.Board.SetTab("suggestions"); Bounty.Board.Open()
  elseif sub == "on" or sub == "off" then
    say(ns.Locale:Format("shared.commands.bounty_alerts_value2.41d0af", { value2 = (Core.SetFeature("bounty", sub == "on") and "on" or "OFF") }))
  elseif sub == "add" then
    -- Gold is optional: "add 500 Name" or "add Name" (names never start with a digit).
    local gold, who = Bounty.Terms.SplitGold(rest)
    local name, note = (who or ""):match("^([^;]-)%s*;%s*(.*)$")
    name = NameArg(name or who)
    if not name then return say(ns.Locale:Format("shared.commands.usage_cmd_add_gold_name_note.fd63aa", { CMD = CMD })) end
    if not gold and not note and Bounty.Personal()[Bounty.Key(name)] then
      return say(ns.Locale:Get("bounty.form.changed"))
    end
    local b, err = Bounty.Add(name, gold, note)
    if not b then return say(err or ns.Locale:Get("shared.commands.bounty_not_added.b3001e")) end
    say(M.AddedPersonal(b))
  elseif sub == "share" then
    local name = NameArg(rest)
    if not name then return say(ns.Locale:Format("shared.commands.usage_cmd_share_name.6722b3", { CMD = CMD })) end
    Bounty.Share.ToChat(name)
  elseif M.done[sub] then
    local name = NameArg(rest)
    if not name then return say(ns.Locale:Format("shared.commands.usage_cmd_sub_name.b6396d", { CMD = CMD, sub = sub })) end
    local _, text = Bounty.Act(sub, name)
    say(text)
  elseif sub == "sync" then
    local id = rest ~= "" and rest:lower() or "guild"
    if id ~= "guild" and not Bounty.Organizations.ValidID(id) then return say(ns.CommandCatalog.Usage("bounty sync")) end
    say(M.Sync(Bounty.RequestSync(id)))
  elseif sub == "test" then
    Bounty.Preview.Command(rest)
  elseif sub == "guide" then
    Bounty.Preview.GuideCommand(rest)
  elseif sub == "list" then
    local list = Bounty.All()
    say(ns.Locale:Plural("bounty.count", #list, { count = #list, status = (Core.On("bounty") and "" or ns.Locale:Get("shared.commands.alerts_off.1cdabd")) }))
    for _, b in ipairs(list) do
      say(ns.Locale:Format("shared.commands.value1_value2_b_state_by_value4_value5.51af01", { value1 = string.format("%s", Bounty.GoldText(b)), value2 = string.format("%s", Core.DisplayName(b.name)), b_state = string.format("%s", b.state), value4 = string.format("%s", Core.DisplayName(b.by or "?")), value5 = string.format("%s", b.note and ("  " .. b.note) or "") }))
    end
  else
    say(USAGE)
  end
end
