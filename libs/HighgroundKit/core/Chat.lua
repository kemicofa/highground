local _, ns = ...
local Util = ns.Util
local Chat = {}
ns.Chat = Chat

-- Chat API compatibility and link plumbing. Features own their wire
-- formats, validation, labels and the action taken when a link is clicked.
local MAX_CHAT = 255
local EVENTS = { "SAY", "YELL", "WHISPER", "WHISPER_INFORM", "PARTY", "PARTY_LEADER", "RAID", "RAID_LEADER",
  "RAID_WARNING", "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER", "GUILD", "OFFICER", "CHANNEL",
  "BN_WHISPER", "BN_WHISPER_INFORM", "COMMUNITIES_CHANNEL" }

-- A delayed event can carry a channel number that has since been reused.
-- Prefer its name when supplied; only fall back to the current local ID.
function Chat.MatchesChannel(channel, joined, id, name)
  if not channel or not joined then return false end
  name = Util.value(name)
  if type(name) == "string" and name ~= "" then return name:lower() == channel:lower() end
  return tonumber(Util.value(id)) == joined
end

local suffixes = { "", "PvE", "PvP", "RP", "RPPvP", "Hardcore" }
function Chat.LeaveOtherChannels(base, keep)
  if not ns.Caps.rulesetRealms then return end
  -- Called only at startup or a channel/preference change. Also removes
  -- permanent membership restored by the game after an upgrade or reload.
  for _, suffix in ipairs(suffixes) do
    local name = base .. suffix
    if name ~= keep then
      local id = Util.read(GetChannelName, name)
      if type(id) == "number" and id > 0 then Util.call(LeaveChannelByName, name) end
    end
  end
end

-- True during a match: the game drops chat sent by addon code, including a
-- chat box addon code filled (Enter then sends nothing).
function Chat.Locked()
  return C_ChatInfo ~= nil and Util.read(C_ChatInfo.InChatMessagingLockdown) == true
end

---------------------------------------------------------------------------
-- Messages sent with a click. A game macro run by a secure button is the
-- player's own message, so it also sends during a match (quick callouts).
---------------------------------------------------------------------------
-- One macro line, channel ("/s ") then text: no line breaks or escape
-- codes, cut to 255 bytes on a character boundary. nil for no text.
function Chat.Macro(channel, text)
  if type(text) ~= "string" or Util.secret(text) then return nil end
  text = Util.Trim((text:gsub("[%c|]", " ")))
  if text == "" then return nil end
  return ns.Text.ClipBytes((channel or "/s ") .. text, MAX_CHAT)
end

-- Blizzard's InsecureActionButtonTemplate runs its macro out of combat
-- only, but its frame stays free to move and hide in combat. Forever
-- supports this template even on builds without XML template metadata.
local ACTION = "InsecureActionButtonTemplate"
local canReport = ns.GAME == "forever" or C_XMLUtil and Util.call(C_XMLUtil.GetTemplateInfo, ACTION)

-- Writes button's macro attribute from macro(self) ("/s text" or nil) just
-- before a click runs it: out of combat PreClick may, also on protected
-- buttons. In combat a protected button keeps its last macro and the
-- insecure template does nothing. attr: "shift-macrotext1" (shift-left
-- click, the default) or "macrotext" (any click: key bindings, /click).
-- after(self) runs once per such click, after the action.
function Chat.WireShare(button, macro, after, attr)
  attr = attr or "shift-macrotext1"
  local shift = attr == "shift-macrotext1"
  local function Wanted(mouse) return not shift or mouse == "LeftButton" and IsShiftKeyDown() end
  button:SetAttribute(attr, "")
  button:SetScript("PreClick", function(self, mouse)
    if Wanted(mouse) and not InCombatLockdown() then self:SetAttribute(attr, macro(self) or "") end
  end)
  button:SetScript("PostClick", function(self, mouse, down)
    if not down and after and Wanted(mouse) then after(self) end
  end)
end

-- Countdown reports are valid only for this release. Unlike a protected
-- kill call they cannot keep a previous message through combat or reuse.
function Chat.ShareButton(parent, macro, after)
  local button = canReport and Util.call(CreateFrame, "Button", nil, parent, ACTION)
  local action = not not button
  button = button or CreateFrame("Button", nil, parent)
  button:RegisterForClicks("AnyUp")
  if action then
    button:SetAttribute("useOnKeyDown", false)
    button:SetAttribute("type", "macro")
  end
  local wanted, group
  button:SetScript("PreClick", function(self, mouse, down)
    wanted, group = false, false
    if action then self:SetAttribute("macrotext", nil) end
    if down or mouse ~= "LeftButton" then return end
    group = ns.GAME == "forever" and Util.read(IsControlKeyDown)
    if not group and not IsShiftKeyDown() then return end
    wanted = true
    if action and not InCombatLockdown() then self:SetAttribute("macrotext", macro(self, group) or nil) end
  end)
  button:SetScript("PostClick", function(self)
    if action then self:SetAttribute("macrotext", nil) end
    if wanted then
      wanted = false
      after(self, group, action)
    end
  end)
  return button
end

-- Distinguish an empty chat box from one whose draft we cannot read.
local function Window()
  local active = ChatFrameUtil and ChatFrameUtil.GetActiveWindow or ChatEdit_GetActiveWindow
  if not active then return end
  local ok, edit = pcall(active)
  if not ok or Util.secret(edit) then return end
  -- OpenChat can redirect text into a different focused editor.
  if Util.secret(CHAT_FOCUS_OVERRIDE) or CHAT_FOCUS_OVERRIDE and CHAT_FOCUS_OVERRIDE ~= edit then return end
  if not edit then return nil, "" end
  if type(edit) ~= "table" and type(edit) ~= "userdata" then return end
  local text = Util.read(edit.GetText, edit)
  if type(text) == "string" then return edit, text end
end

local function Destination(edit)
  if not edit then return end
  local kind = Util.read(edit.GetChatType, edit)
  if kind == "WHISPER" or kind == "BN_WHISPER" then return kind, Util.read(edit.GetTellTarget, edit) end
  if kind == "CHANNEL" then return kind, Util.read(edit.GetChannelTarget, edit) end
  return kind
end

-- ChatFrameEditBox clears slash input after dispatch. Only the latest
-- request owns the next frame, and only while chat is still free or has
-- the same draft. A new conversation belongs to the player.
local delayed, pending
local function Deliver()
  local prepare = pending
  pending = nil
  prepare()
end

local function Cancel()
  if delayed then delayed.Stop() end
  pending = nil
end

function Chat.AfterCommand(run, say)
  delayed = delayed or Util.Delay("prepare chat draft", true)
  local before, original = Window()
  local kind, recipient = Destination(before)
  local function Prepare()
    local edit, text = Window()
    if not text then return say(ns.Locale:Get("shared.share.chat_is_not_available.20aba3")) end
    local current, target = Destination(edit)
    local changed = edit and (edit ~= before or current ~= kind or target ~= recipient or text ~= "" and text ~= original)
    local abandoned = original ~= "" and not original:match("^%s*/") and (not edit or text ~= original)
    if changed or abandoned then
      return say(ns.Locale:Get("shared.chat.changed"))
    end
    run()
  end
  pending = Prepare
  if not original or not delayed.pending and delayed.Start(0.01, Deliver) == false then
    Cancel()
    say(ns.Locale:Get("shared.share.chat_is_not_available.20aba3"))
  end
end

local function Apply(fn, ...)
  if type(fn) ~= "function" then return false end
  local ok, result = pcall(fn, ...)
  return ok and not Util.secret(result) and result ~= false
end

-- Append to the player's draft or open one, on channel ("/i ") when given.
-- The player still chooses the channel and presses Enter. Failures return
-- nil and "full" / "locked" (a match: Enter would send nothing) /
-- "unavailable".
function Chat.Draft(token, channel)
  Cancel()
  if not Util.plain(token) or type(token) ~= "string" or Util.secret(channel)
    or channel ~= nil and type(channel) ~= "string" then return nil, "unavailable" end
  if #token > MAX_CHAT then return nil, "full" end
  if Chat.Locked() then return nil, "locked" end
  local edit, text = Window()
  if not text then return nil, "unavailable" end
  if edit then
    local insert = (text ~= "" and " " or "") .. token
    local draft = text .. insert
    local bytes = Util.read(edit.GetMaxBytes, edit)
    local letters = Util.read(edit.GetMaxLetters, edit)
    if #draft > MAX_CHAT or type(bytes) == "number" and bytes > 0 and #draft > bytes
      or type(letters) == "number" and letters > 0 and ns.Text.Len(draft) > letters then return nil, "full" end
    -- Insert normally replaces a selection or splits text at the cursor.
    if edit.HighlightText and not Apply(edit.HighlightText, edit, #text, #text)
      or edit.SetCursorPosition and not Apply(edit.SetCursorPosition, edit, #text) then return nil, "unavailable" end
    if not Apply(edit.Insert, edit, insert) then return nil, "unavailable" end
    local actual = Util.read(edit.GetText, edit)
    if actual ~= draft then
      if type(actual) == "string" and #actual > #text and draft:sub(1, #actual) == actual then
        Apply(edit.SetText, edit, text)
        return nil, "full"
      end
      return nil, "unavailable"
    end
  else
    local open = ChatFrameUtil and ChatFrameUtil.OpenChat or ChatFrame_OpenChat
    local draft = (channel or "") .. token
    if #draft > MAX_CHAT then return nil, "full" end
    if not Apply(open, draft) then return nil, "unavailable" end
  end
  return true
end

-- format(payload) returns a hyperlink, or nil to leave an invalid or newer
-- token as plain text. Preserve every other chat argument, including nils.
function Chat.LinkFilter(pattern, format)
  return function(_, _, message, ...)
    if type(message) ~= "string" or Util.secret(message) then return end
    local text = message:gsub(pattern, format)
    return false, text, ...
  end
end

local installed = {}
function Chat.InstallLinks(filter, onLink, stage)
  if ns.STANDBY then return false end
  if installed[filter] then return true end
  local add = ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter or ChatFrame_AddMessageEventFilter
  if not (add and hooksecurefunc and SetItemRef) then return false end
  installed[filter] = true
  for _, event in ipairs(EVENTS) do add("CHAT_MSG_" .. event, filter) end
  -- Keep Blizzard's item-link handling and other addons' hooks intact.
  hooksecurefunc("SetItemRef", function(link) Util.Guard(stage, onLink, link) end)
  return true
end
