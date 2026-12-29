local _, ns = ...
local Core = ns.Core

-- Target calls and shift-click shares. During a match the game drops chat
-- sent by addon code, and a chat box addon code filled sends nothing on
-- Enter. Clicks on the enemy rows, the hero card, the timers and the call
-- key binding use a game macro for the player's own message. Timer
-- reports use Chat.ShareButton. Protected calls use Chat.WireShare.
Core.CALL_CHANNELS = { s = "/s ", i = "/i ", raid = "/raid ", y = "/y ", party = "/p " }
local CHAT_TYPES = { s = "SAY", i = "INSTANCE_CHAT", raid = "RAID", y = "YELL", party = "PARTY" }
-- Use the game client's chat commands, independently of the addon language.
if ns.GAME == "forever" then
  for key, chatType in pairs(CHAT_TYPES) do
    for _, i in ipairs({ "1", "3", "2" }) do
      local slash = _G["SLASH_" .. chatType .. i]
      if type(slash) == "string" and not ns.Util.secret(slash) and slash:match("^/[^/%s|%c]+$") then
        Core.CALL_CHANNELS[key] = slash .. " "
        break
      end
    end
  end
end

-- Core.callEntry is the current call target, set by Render.
-- Core.killNow is the sticky live target (see PickKillNow).

function Core.CallChannel()
  return Core.CALL_CHANNELS[Core.db.callChannel] or Core.CALL_CHANNELS[Core.DEFAULTS.callChannel]
end

function Core.ShareHint(channel)
  if ns.GAME ~= "forever" then return ns.Locale:Get("shared.windows.share_hint") end
  return ns.Locale:Format("battlegrounds.share.channel_hint", { channel = ns.Util.Trim(channel or Core.CallChannel()) })
end

-- The call for entry e. lasting leaves out "defensive down", which expires
-- while a protected button keeps its macro through combat.
function Core.CallText(e, lasting)
  local name = Core.ShortName(e)
  local who = Core.ClassName(e)
  local extra = ""
  local stacks = Core.CarrierStacks(e)
  if e.carrier and Core.obj.mode == "orb" then
    extra = ns.Locale:Format("highground.calling.orb_value1.9ffb19", { value1 = string.format("%d", stacks or 30) })
  elseif e.carrier then
    extra = stacks and ns.Locale:Format("highground.calling.flag_carrier_stacks_stacks.6750d7", { stacks = string.format("%d", stacks) }) or ns.Locale:Get("highground.calling.flag_carrier.6cbcf8")
  elseif not lasting and e.burnedAt and GetTime() - e.burnedAt < Core.O("goWindow") then
    extra = ns.Locale:Get("highground.calling.defensive_down_go.56bc07")
  end
  return ns.Locale:Format("highground.calling.rt8_kill_name_who_extra_rt8.36ac69", { marker = "{rt8}", name = string.format("%s", name), who = string.format("%s", who), extra = string.format("%s", extra) })
end

-- A row can still point at an earlier roster while its layout is locked.
local function Current(e)
  return Core.active and e and Core.enemies[e.key] == e
end

local function Sample(e)
  ns.Util.Say(ns.Locale:Format("battlegrounds.share.sample", { text = Core.CallText(e) }))
end

-- A Forever battleground can expose a raid or party instead of an
-- instance group. Recheck on release. Never guess a public chat channel
-- or reroute outside a battleground when group information is missing.
local function TimerGroup()
  local channels, read = Core.CALL_CHANNELS, ns.Util.read
  if read(IsInGroup, LE_PARTY_CATEGORY_INSTANCE or 2) == false then
    local inside, kind = ns.Util.call(IsInInstance)
    if ns.Util.value(inside) == true and ns.Util.value(kind) == "pvp" then
      if read(IsInRaid) == true then return channels.raid end
      if read(IsInGroup, LE_PARTY_CATEGORY_HOME or 1) == true then return channels.party end
    end
  end
  return channels.i
end

local function TimerChannel(group)
  if ns.GAME == "forever" and (group or Core.CallChannel() == Core.CALL_CHANNELS.i) then return TimerGroup() end
  return Core.CallChannel()
end

function Core.TimerShareHint()
  if ns.GAME ~= "forever" then return Core.ShareHint() end
  local group = TimerGroup()
  local channel = Core.CallChannel()
  if channel == Core.CALL_CHANNELS.i then channel = group end
  return ns.Locale:Format("battlegrounds.share.timer_hint", { channel = ns.Util.Trim(channel), group = ns.Util.Trim(group) })
end

function Core.ShareMacro(text, group)
  return ns.Chat.Macro(TimerChannel(group), text)
end

-- /hg call: addon code, so it sends only outside a match.
function Core.CallTarget(e)
  if Core.guidedTest then return end
  e = e or Core.callEntry
  if not Current(e) then
    ns.Util.Say(ns.Locale:Get("highground.calling.no_kill_target_to_call.ce45a3"))
  elseif Core.testMode then
    Sample(e)
  elseif ns.Chat.Locked() then
    ns.Util.Say(ns.Locale:Get("battlegrounds.calling.locked"))
  else
    ns.Api.SendChatMessage(Core.CallText(e), CHAT_TYPES[Core.db.callChannel] or "SAY")
  end
end

-- Without the action template, offer a chat draft only when permitted.
function Core.ShareInChat(text, group)
  local ok, problem = ns.Chat.Draft(text, TimerChannel(group))
  if not ok then
    ns.Util.Say(problem == "full" and ns.Locale:Get("battlegrounds.share.full")
      or problem == "locked" and ns.Locale:Get("shared.chat.locked") or ns.Locale:Get("shared.share.chat_is_not_available.20aba3"))
  end
  return ok
end
Highground_Call = function()
  Core.CallTarget()
end

-- Key binding and /click HighgroundCallButton: calls the current kill target.
local callButton = CreateFrame("Button", "HighgroundCallButton", UIParent, "SecureActionButtonTemplate")
callButton:RegisterForClicks("AnyDown", "AnyUp")
callButton:SetAttribute("useOnKeyDown", false) -- act on release: key bindings, /click and mouse
callButton:SetAttribute("type", "macro")
local function Entry(button)
  if button == callButton then return Core.callEntry end
  return button.entry
end

-- Combat may lock the attributes before PLAYER_REGEN_DISABLED. Prepare a
-- lasting call alongside the displayed target, sharing it between a row,
-- the card and the key. Only changes that affect the message reformat it.
local function LastingCall(e, channel, locale)
  if Core.testMode or not Current(e) then return "" end
  local stacks = e.carrier and Core.CarrierStacks(e)
  local carrier = e.carrier and (Core.obj.mode or true)
  if e.callLine and e.callChannel == channel and e.callLocale == locale and e.callName == e.display
    and e.callClass == e.class and e.callSpec == e.specID and e.callSource == e.specSrc
    and e.callCarrier == carrier and e.callStacks == stacks then return e.callLine end
  e.callLine = ns.Chat.Macro(channel, Core.CallText(e, true))
  e.callChannel, e.callLocale, e.callName = channel, locale, e.display
  e.callClass, e.callSpec, e.callSource = e.class, e.specID, e.specSrc
  e.callCarrier, e.callStacks = carrier, stacks
  return e.callLine or ""
end

local function Arm(button, channel, locale)
  local line = LastingCall(Entry(button), channel, locale)
  local attr = button == callButton and "macrotext" or "shift-macrotext1"
  if button:GetAttribute(attr) ~= line then button:SetAttribute(attr, line) end
end

function Core.ArmCalls()
  if InCombatLockdown() then return end
  local channel, locale = Core.CallChannel(), ns.Locale:GetLocale()
  Arm(callButton, channel, locale)
  Arm(Core.heroBtn, channel, locale)
  for _, row in ipairs(Core.rows) do
    if row.entry then Arm(row, channel, locale) end
  end
end

local function ClickMacro(button)
  local e = Entry(button)
  if Core.testMode or not Current(e) then return nil end
  return ns.Chat.Macro(Core.CallChannel(), Core.CallText(e))
end

-- PostClick runs once on release. Replace any short-lived "defensive
-- down" cue immediately, even if combat starts before the next render.
local function AfterCall(button)
  if Core.guidedTest then return end
  local e = Entry(button)
  if Core.testMode and Current(e) then
    Sample(e)
    return
  end
  -- In combat the bound call can differ from the live recommendation.
  if not InCombatLockdown() then Arm(button, Core.CallChannel(), ns.Locale:GetLocale()) end
  if button == callButton and button:GetAttribute("macrotext") == "" then
    ns.Util.Say(ns.Locale:Get("highground.calling.no_kill_target_to_call.ce45a3"))
  end
end

function Core.WireCall(button)
  ns.Chat.WireShare(button, ClickMacro, AfterCall, button == callButton and "macrotext" or nil)
end
Core.WireCall(callButton)
ns.Localization.Define(_G, { BINDING_NAME_HIGHGROUND_CALL = "battlegrounds.calling.binding" })

-- The key binding keeps its name, HIGHGROUND_CALL (Bindings.xml), whose own
-- action is addon code. Its keys click the call button instead; override
-- bindings change out of combat only, so a change in combat waits.
local boundKeys, waiting
function Core.BindCallKeys(event)
  if event == "PLAYER_REGEN_ENABLED" and not waiting then return end
  waiting = InCombatLockdown()
  if waiting then return end
  local keys = table.concat({ ns.Util.call(GetBindingKey, "HIGHGROUND_CALL") }, "\031")
  if keys == boundKeys then return end -- the override itself fires UPDATE_BINDINGS
  boundKeys = keys
  ns.Util.call(ClearOverrideBindings, callButton)
  for key in keys:gmatch("[^\031]+") do
    ns.Util.call(SetOverrideBindingClick, callButton, false, key, "HighgroundCallButton", "LeftButton")
  end
end

ns.Util.Events({ PLAYER_REGEN_DISABLED = Core.ArmCalls, PLAYER_LOGIN = Core.BindCallKeys,
  UPDATE_BINDINGS = Core.BindCallKeys, PLAYER_REGEN_ENABLED = Core.BindCallKeys }, "kill calls", "battlegrounds")
