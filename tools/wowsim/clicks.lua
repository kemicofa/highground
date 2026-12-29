---------------------------------------------------------------------------
-- A limited secure-click boundary (sim:click), following Blizzard's
-- SecureTemplates.lua:
-- https://github.com/Gethe/wow-ui-source/blob/classic/Interface/AddOns/Blizzard_FrameXML/SecureTemplates.lua
-- Runs the addon's wrapped OnClick snippets and the target, focus and
-- macro actions /targetexact, /focus, /targetlasttarget and /cleartarget,
-- not WoW's full secure runtime. Other actions fail.
---------------------------------------------------------------------------
return function(sim, env)
  sim.clickActions = {}
  local function target(unit)
    if sim.units.target == unit then return end
    sim.lastTarget, sim.units.target = sim.units.target, unit
    sim:event("PLAYER_TARGET_CHANGED")
  end
  local function named(name)
    for _, unit in pairs(sim.units) do
      -- Match the actual character identity independently of UnitName's
      -- split API results. First-Surname is not a Forever character name.
      local short, realm = unit.name, unit.realm or env.GetNormalizedRealmName()
      if short and (name == short or not sim.regionalNames and name == short .. "-" .. realm:gsub("%s", "")) then
        return unit
      end
    end
  end
  -- The carrier buttons use one option list. Like the game's targeting
  -- commands, take only its first passing condition. Reject other syntax.
  local function carrier(argument)
    for option in argument:gmatch("[^;]+") do
      local flags, action = option:match("^%s*%[([^%]]+)%]%s*(.-)%s*$")
      assert(flags and action ~= "", "Unsupported macro option: " .. option)
      if flags == "nocombat" then
        if not sim.combat then return named(action) end
      else
        local token, reaction, rest = flags:match("^@(%w+),(%w+),nodead(.*)$")
        assert(token == action and (reaction == "help" or reaction == "harm")
          and (rest == "" or rest == ",nocombat" or rest == ",combat"), "Unsupported carrier condition: " .. flags)
        local test = reaction == "harm" and env.UnitCanAttack or env.UnitIsFriend
        if (rest == "" or sim.combat == (rest == ",combat")) and env.UnitExists(token)
          and test("player", token) and not env.UnitIsDeadOrGhost(token) then return sim.units[token] end
      end
    end
  end
  -- Chat slash commands a macro line can send on: the player's own message.
  local CHANNELS = { ["/i"] = "INSTANCE_CHAT", ["/instance"] = "INSTANCE_CHAT", ["/s"] = "SAY", ["/say"] = "SAY",
    ["/y"] = "YELL", ["/yell"] = "YELL", ["/p"] = "PARTY", ["/party"] = "PARTY", ["/raid"] = "RAID", ["/ra"] = "RAID" }
  local function macro(text)
    for line in text:gmatch("[^\n]+") do
      local command, argument = line:match("^(/%S+)%s*(.-)%s*$")
      if command == "/targetexact" then
        local unit
        if argument:sub(1, 1) == "[" then unit = carrier(argument) else unit = named(argument) end
        if unit then target(unit) end
      elseif command == "/focus" then
        if argument == "" then
          sim.units.focus = sim.units.target
        else
          local unit = carrier(argument)
          if unit then sim.units.focus = unit end
        end
      elseif command == "/targetlasttarget" then
        if sim.lastTarget then target(sim.lastTarget) end
      elseif command == "/cleartarget" then
        target(nil)
      elseif CHANNELS[command] then
        sim.chat[#sim.chat + 1] = { text = argument, channel = CHANNELS[command], macro = true }
      else
        error("Unsupported simulated macro: " .. line)
      end
    end
  end
  local function modified(frame, name, button)
    local suffix = button == "LeftButton" and "1" or button == "RightButton" and "2" or "3"
    local prefix = sim.shift and "shift-" or ""
    local a = frame.attrs
    return a[prefix .. name .. suffix] or a[prefix .. name .. "*"]
      or a["*" .. name .. suffix] or a["*" .. name .. "*"] or a[name .. suffix] or a[name]
  end
  local function wrapper(frame, button, down)
    local snippet = frame.secureScripts and frame.secureScripts.OnClick
    if not snippet then return end
    -- Forever can register wrappers even when its restricted compiler is
    -- unavailable: the failure happens on click, before the secure action.
    assert(sim.secureSnippets ~= false, "RestrictedExecution: secure snippet compiler unavailable")
    local proxy = {
      GetAttribute = function(_, key) return frame.attrs[key] end,
      -- Attribute writes are permitted only while evaluating the secure snippet.
      SetAttribute = function(_, key, value) frame.attrs[key] = value end,
    }
    local code = assert(loadstring("return function(self, button, down)\n" .. snippet .. "\nend"))
    setfenv(code, { UnitExists = env.UnitExists })
    code()(proxy, button, down)
  end
  function sim:click(frame, button, shift, upOnly)
    frame = type(frame) == "string" and assert(env[frame]) or frame
    assert(frame.secure or frame.insecureAction, "Click fixture expects a secure action button")
    assert(frame:IsVisible() and frame.enabled ~= false and frame.mouseEnabled ~= false, "Button is not clickable")
    button, self.shift = button or "LeftButton", shift or false
    local function phase(down)
      local suffix = down and "Down" or "Up"
      if not (frame.clicks["Any" .. suffix] or frame.clicks[button .. suffix]) then return end
      if frame.scripts.PreClick then frame.scripts.PreClick(frame, button, down) end
      wrapper(frame, button, down)
      local useDown = frame.attrs.useOnKeyDown
      if useDown == nil then useDown = self.useOnKeyDown ~= false end
      -- InsecureActionButtonTemplate: "if not InCombatLockdown() then ...".
      if down == useDown and not (frame.insecureAction and self.combat) then
        local kind = modified(frame, "type", button)
        if kind == "macro" then
          local text = modified(frame, "macrotext", button)
          if text and text ~= "" then
            self.clickActions[#self.clickActions + 1] = { frame = frame.name, text = text }
            macro(text)
          end
        elseif kind == "target" or kind == "focus" then
          local token = modified(frame, "unit", button)
          self.clickActions[#self.clickActions + 1] = { frame = frame.name, kind = kind, unit = token }
          local unit = token and self.units[token]
          if unit and kind == "target" then target(unit) elseif unit then self.units.focus = unit end
        elseif kind and kind ~= "" then
          error("Unsupported simulated action: " .. kind)
        end
      end
      if frame.scripts.PostClick then frame.scripts.PostClick(frame, button, down) end
      self:assertHealthy()
    end
    if not upOnly then phase(true) end
    phase(false)
    self.shift = false
  end
end
