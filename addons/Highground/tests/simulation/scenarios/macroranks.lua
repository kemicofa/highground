local test, new, equal = ...

local function macro(sim, name)
  for _, m in ipairs(sim.macros) do if m.name == name then return m end end
end

test("macro tools use Highground only through macros/Host.lua", function()
  -- The macro tools are Highground Macros' (features/macros); Highground's
  -- own half of Macros.Host is macros/Host.lua.
  local pipe = assert(io.popen("ls features/macros/macros/*.lua"))
  local checked = 0
  for path in pipe:lines() do
    if path ~= "features/macros/macros/HostBase.lua" then
      local file = assert(io.open(path))
      local text = file:read("*a")
      file:close()
      local n = 0
      for line in (text .. "\n"):gmatch("(.-)\n") do
        n = n + 1
        local code = line:gsub("%-%-.*$", "")
        for name in code:gmatch("%f[%w_]ns%.(%a+)") do
          assert(name == "Macros", path .. ":" .. n .. " uses ns." .. name .. ": go through macros/Host.lua")
        end
        assert(not code:find("%f[%w_]Core%."), path .. ":" .. n .. " uses Core: go through macros/Host.lua")
      end
      checked = checked + 1
    end
  end
  pipe:close()
  assert(checked >= 15, "macro files found")
end)

test("macros window switches between PvP and PvE presets", function()
  local sim = new("retail")
  sim.units.player.classID = 5 -- priest
  sim:command("macros")
  local Win = sim.ns.Macros.Window
  equal(Win.Mode(), "pvp", "PvP by default")
  local function names()
    local set = {}
    for _, e in ipairs(Win.List()) do set[e.name] = e end
    return set
  end
  Win.SetTab("class")
  assert(names()["Psychic Scream"] and not names()["SW:Pain"], "PvP presets")
  local w = sim.env.HighgroundMacroFrame
  w.modes.pve.scripts.OnClick(w.modes.pve)
  equal(Win.Mode(), "pve", "PvE selected")
  equal(sim.env.HighgroundDB.macroMode, "pve", "mode saved")
  local pve = names()
  assert(pve["SW:Pain"] and pve["Flash Heal"] and not pve["Psychic Scream"], "PvE presets")
  equal(sim.ns.Macros.Build(Win.Resolve(pve["SW:Pain"])),
    "#showtooltip\n/cast [@mouseover,harm,nodead][] Shadow Word: Pain", "mouseover dot")
  Win.variant[pve["SW:Pain"]] = "focus"
  local o = Win.Resolve(pve["SW:Pain"])
  equal(o.name, "SW:Pain F", "focus variant name")
  equal(sim.ns.Macros.Build(o), "#showtooltip\n/cast [@focus,harm,nodead][] Shadow Word: Pain", "focus variant")
  Win.SetTab("general")
  local general = names()
  assert(general["Mark Skull MO"] and general["Trinket 1"] and not general["Target Arena 1"],
    "general: PvE and shared presets, no arena macros")
  sim:command("macros pvp")
  equal(Win.Mode(), "pvp", "/hg macros pvp")
  for _, e in ipairs(sim.ns.Macros.catalog) do
    for _, game in ipairs({ "cata", "retail", "forever" }) do
      if sim.ns.Macros.InGame(e, game) then
        local body = sim.ns.Macros.Build(e, game)
        local r = sim.ns.Macros.Compiler.Compile(body, game)
        assert(r.errors == 0, e.name .. " (" .. game .. ") compiles: " .. ((r.problems[1] or {}).text or ""))
        assert(#e.name <= 16, e.name .. " fits 16 characters")
      end
    end
  end
end)

-- Forever with ranked Frostbolt: spells[id] = { name, rank }, known[id].
local SPELLS = { [101] = { "Frostbolt", 1 }, [102] = { "Frostbolt", 2 }, [103] = { "Frostbolt", 3 },
  [104] = { "Frostbolt", 4 }, [201] = { "Blink" }, [301] = { "Flash Heal", 1 }, [302] = { "Flash Heal", 2 },
  [401] = { "Desperate Prayer", 1 }, [402] = { "Desperate Prayer", 2 } }
local function ranked(s)
  s.env.GetBuildInfo = function() return "1.60.1", "70532", "Oct 22 2026", 16001 end
  s.spellIDs, s.bar, s.cursor = { [101] = true, [102] = true, [201] = true, [301] = true, [302] = true, [401] = true, [402] = true }, {}, nil
  local spell = s.env.C_Spell
  local byName = spell.GetSpellInfo
  spell.GetSpellInfo = function(name)
    local top
    for id in pairs(s.spellIDs) do
      if SPELLS[id][1] == name and (not top or id > top) then top = id end
    end
    if top then return { name = name, spellID = top } end
    return byName(name)
  end
  spell.GetSpellName = function(id) return SPELLS[id] and SPELLS[id][1] end
  spell.GetSpellSubtext = function(id) local r = SPELLS[id] and SPELLS[id][2]; return r and ("Rank " .. r) or "" end
  spell.PickupSpell = function(id) s.cursor = id end
  spell.IsSpellHelpful = function(name) return name == "Flash Heal" or name == "Desperate Prayer" end
  spell.SpellHasRange = function(name) return name ~= "Desperate Prayer" end
  s.env.GetActionInfo = function(slot) if s.bar[slot] then return "spell", s.bar[slot] end end
  s.env.PlaceAction = function(slot) assert(not s.combat, "PlaceAction in combat"); s.bar[slot], s.cursor = s.cursor, s.bar[slot] end
  s.env.ClearCursor = function() s.cursor = nil end
  s.env.GetCursorInfo = function() return s.cursor and "spell" or nil end
end

test("rank upgrades skip failed pickups and report only verified button and macro changes", function()
  local sim = new("retail", nil, ranked)
  local R, env = sim.ns.Macros.Ranks, sim.env
  sim.bar[1] = 101
  sim.macros[1] = { name = "FB", body = "/cast Frostbolt(Rank 1)" }
  local pickup, place, edit = env.C_Spell.PickupSpell, env.PlaceAction, env.EditMacro
  local writes = 0
  env.C_Spell.PickupSpell = function() error("unavailable spell") end
  env.PlaceAction = function(slot) writes = writes + 1; place(slot) end
  env.EditMacro = function() return false end
  local buttons, macros, failed = R.Apply()
  equal(writes, 0, "an empty cursor cannot replace a button")
  equal(buttons + macros, 0, "ignored changes do not count")
  equal(failed, 2, "both errors are reported")
  equal(sim.bar[1], 101, "the current action stays intact")
  equal(#sim.ns.Macros.Backups.All(), 0, "no phantom restore")
  env.C_Spell.PickupSpell = pickup
  env.PlaceAction = function() end
  sim:command("macros ranks")
  assert(sim.messages[#sim.messages]:find("could not update", 1, true))
  equal(sim.cursor, nil, "failed placement releases our spell")
  env.PlaceAction, env.EditMacro = place, edit
  buttons, macros, failed = R.Apply()
  equal(buttons, 1, "the button can be retried")
  equal(macros, 1, "the macro can be retried")
  equal(failed, 0, "retry succeeded")
  sim:assertHealthy()
end)

test("WoW Forever: new spell ranks move buttons and macros up, downranks stay", function()
  local sim = new("retail", nil, ranked)
  local Ranks = sim.ns.Macros.Ranks
  equal(Ranks.upgrade.state, "idle", "no rank update requested")
  equal(Ranks.Supported(), true, "Forever has spell ranks")
  sim.bar[1], sim.bar[2], sim.bar[3] = 102, 101, 201
  sim.macros[1] = { name = "FB", body = "#showtooltip Frostbolt(Rank 2)\n/cast [@focus,harm][] Frostbolt(Rank 2)" }
  sim.macros[2] = { name = "FB1", body = "/cast Frostbolt(Rank 1)" }
  sim.macros[3] = { name = "FB Top", body = "/cast Frostbolt" }
  sim:event("SPELLS_CHANGED") -- remembers rank 2 as the highest

  sim.spellIDs[103] = true
  sim:event("SPELLS_CHANGED")
  equal(sim.bar[1], 103, "button on the replaced rank moves up")
  equal(sim.bar[2], 101, "downranked button stays")
  equal(sim.bar[3], 201, "spells without ranks stay")
  equal(sim.cursor, nil, "cursor left empty")
  equal(macro(sim, "FB").body, "#showtooltip Frostbolt(Rank 3)\n/cast [@focus,harm][] Frostbolt(Rank 3)", "macro moves up")
  equal(macro(sim, "FB1").body, "/cast Frostbolt(Rank 1)", "downranked macro stays")
  equal(macro(sim, "FB Top").body, "/cast Frostbolt", "no rank: already the highest")

  sim:setCombat(true)
  sim.spellIDs[104] = true
  sim:event("SPELLS_CHANGED")
  equal(sim.bar[1], 103, "nothing moves in combat")
  sim:setCombat(false)
  equal(sim.bar[1], 104, "moves after combat")
  equal(macro(sim, "FB").body, "#showtooltip Frostbolt(Rank 4)\n/cast [@focus,harm][] Frostbolt(Rank 4)", "macro after combat")

  local r = sim.ns.Macros.Analyze("/cast Frostbolt(Rank 1)")
  assert(r.problems[1] and r.problems[1].text:find("you know rank 4", 1, true), "pinned low rank flagged")
  equal(sim.ns.Macros.Build({ spell = "Frostbolt", target = "focus", kind = "harm", rank = 1 }),
    "#showtooltip\n/cast [@focus,harm,nodead] Frostbolt(Rank 1)", "builder pins a rank")

  sim:command("macros ranks")
  equal(sim.bar[2], 104, "/hg macros ranks moves downranks up too")
  equal(macro(sim, "FB1").body, "/cast Frostbolt(Rank 4)", "and downranked macros")
end)

test("deferred spell ranks merge into an update that arrives before the cursor retry", function()
  local sim = new("retail", nil, ranked)
  local Ranks = sim.ns.Macros.Ranks
  sim.bar[1], sim.bar[2] = 102, 101
  sim.macros[1] = { name = "FB", body = "/cast Frostbolt(Rank 2)" }
  sim:event("SPELLS_CHANGED")
  sim.cursor = 201
  sim.spellIDs[103] = true
  sim:event("SPELLS_CHANGED")
  local first = Ranks.upgrade.current
  equal(first.value.kind, "learned", "automatic update has an explicit scope")
  equal(first.value.waitingFor, "cursor", "cursor blocks the update")
  sim.cursor = nil
  sim.spellIDs[104] = true
  sim:event("SPELLS_CHANGED")
  equal(first.state, "cancelled", "new observation replaces the deferred attempt")
  equal(Ranks.upgrade.state, "succeeded", "merged update completes")
  equal(sim.bar[1], 104, "original rank advances directly to the newest rank")
  equal(sim.bar[2], 101, "deliberate downrank is preserved")
  equal(macro(sim, "FB").body, "/cast Frostbolt(Rank 4)", "macro advances to the newest rank")
  sim:advance(1.1)
  equal(sim.bar[1], 104, "old cursor callback cannot apply the intermediate rank")
  sim:assertHealthy()
end)

test("manual rank requests keep their scope through combat, new ranks and a busy cursor", function()
  local sim = new("retail", nil, ranked)
  local op = sim.ns.Macros.Ranks.upgrade
  sim.bar[1], sim.bar[2] = 102, 101
  sim:event("SPELLS_CHANGED")
  sim:setCombat(true)
  sim.spellIDs[103] = true
  sim:event("SPELLS_CHANGED")
  equal(op.current.value.waitingFor, "combat", "combat blocks the update")
  equal(op.current.value.kind, "learned", "new ranks start an automatic update")
  sim:command("macros ranks")
  equal(op.current.value.kind, "all", "manual request broadens the scope")
  sim.spellIDs[104] = true
  sim:event("SPELLS_CHANGED")
  equal(op.current.value.kind, "all", "automatic observations do not narrow a manual request")
  sim.cursor = 201
  sim:setCombat(false)
  equal(op.current.value.waitingFor, "cursor", "cursor still blocks after combat")
  assert(sim.ns.Macros.Ranks.Command():find("cursor is free", 1, true), "command explains the current blocker")
  equal(sim.bar[1], 102, "cursor contents are preserved while waiting")
  equal(sim.cursor, 201, "no spell is picked up while the cursor is busy")
  sim.cursor = nil
  sim:advance(1.1)
  equal(op.state, "succeeded", "update completes once both blockers clear")
  equal(op.current, nil, "finished update releases the pending attempt")
  equal(sim.bar[1], 104, "latest rank is applied")
  equal(sim.bar[2], 104, "manual request includes deliberate downranks")
  sim:assertHealthy()
end)

test("a busy cursor can outlast timer refusal and combat without losing the upgrade", function()
  local sim = new("retail", nil, ranked)
  local op, env = sim.ns.Macros.Ranks.upgrade, sim.env
  sim.bar[1], sim.cursor = 101, 201
  env.C_Timer.NewTicker = function() return false end
  env.C_Timer.After = function() return false end
  sim:command("macros ranks")
  local first = op.current
  sim:advance(3)
  equal(op.current, first, "polling keeps one pending request")
  equal(sim.cursor, 201, "leave a busy cursor alone")
  sim:setCombat(true)
  sim.cursor = nil
  sim:advance(1.1)
  equal(op.current.value.waitingFor, "combat", "recheck combat before placing")
  equal(sim.bar[1], 101, "no change in combat")
  sim:setCombat(false)
  equal(sim.bar[1], 102, "combat exit finishes the upgrade")
  equal(op.current, nil, "no pending work")
  sim:assertHealthy()
end)

test("rank placement rechecks the spell, slot and cursor owner", function()
  local sim = new("retail", nil, ranked)
  local R, env = sim.ns.Macros.Ranks, sim.env
  local pickup = env.C_Spell.PickupSpell
  sim.bar[1] = 101
  env.GetCursorInfo = function() if sim.cursor then return "spell", 3, "spell", sim.cursor end end
  env.C_Spell.PickupSpell = function() sim.cursor = 201 end
  local buttons, _, failed = R.Apply()
  equal(buttons, 0, "wrong spell never placed")
  equal(failed, 1, "wrong spell reported")
  equal(sim.bar[1], 101, "original button intact")
  equal(sim.cursor, 201, "unexpected cursor contents left alone")
  sim.cursor = nil
  env.C_Spell.PickupSpell = function(id) pickup(id); sim.bar[1] = 201 end
  R.Apply()
  equal(sim.bar[1], 201, "a changed slot is no longer ours to update")
  equal(sim.cursor, nil, "only the picked spell is released")
  sim.bar[1], env.C_Spell.PickupSpell = 101, pickup
  env.PlaceAction = function(slot) sim.bar[slot], sim.cursor = sim.cursor, 201 end
  R.Apply()
  equal(sim.bar[1], 102, "correct spell moved")
  equal(sim.cursor, 201, "new cursor content preserved after placement")
  env.GetCursorInfo = function() error("unavailable") end
  sim:command("macros ranks")
  equal(R.upgrade.state, "failed", "unreadable cursor ends the operation safely")
  equal(sim.cursor, 201, "unreadable cursor preserved")
  sim:assertHealthy()
end)

test("rank feedback is whole sentences with each language's counts and lists", function()
  local sim = new("retail", nil, ranked)
  local Ranks, Loc = sim.ns.Macros.Ranks, sim.ns.Localization
  assert(Loc.SetPreference("ruRU"))
  sim.bar[1], sim.bar[2], sim.bar[3] = 101, 101, 101
  sim.macros[1] = { name = "FB", body = "/cast Frostbolt(Rank 1)" }
  sim:event("SPELLS_CHANGED")
  sim:setCombat(true)
  sim:command("macros ranks")
  equal(Ranks.Command(), sim.ns.Util.Prefix() .. " " .. "После боя: кнопки и макросы будут переведены на высшие ранги", "combat")
  sim.cursor = 201
  sim:setCombat(false)
  assert(Ranks.Command():find("Когда курсор освободится: ", 1, true), "busy cursor")
  sim.cursor = nil
  sim:advance(1.1)
  equal(sim.bar[1], 102, "moved")
  local said = table.concat(sim.messages, "\n")
  assert(said:find("3 кнопки и 1 макрос", 1, true), "Russian few/one forms joined as a list: " .. said)
  assert(Loc.SetPreference("zhCN"))
  sim.bar[1] = 101
  sim:command("macros ranks")
  local text = sim.messages[#sim.messages]
  assert(text:find("1 个按钮", 1, true) and not text:find("个宏", 1, true), "only the counts that moved: " .. text)
  Loc.SetPreference("enUS")
  sim:assertHealthy()
end)

test("a retired cursor timer cannot flush a newer pending rank attempt", function()
  local sim = new("retail", nil, ranked)
  local op = sim.ns.Macros.Ranks.upgrade
  sim.bar[1] = 102
  sim:event("SPELLS_CHANGED")
  sim.cursor = 201
  sim.spellIDs[103] = true
  sim:event("SPELLS_CHANGED")
  local first = op.current
  sim:advance(0.5)
  sim.spellIDs[104] = true
  sim:event("SPELLS_CHANGED")
  local current = op.current
  equal(first.state, "cancelled", "old cursor callback is retired")
  sim:advance(0.6)
  assert(op:IsCurrent(current), "old deadline cannot start another retry")
  sim.cursor = nil
  sim:advance(0.5)
  equal(op.state, "succeeded", "current retry completes")
  equal(sim.bar[1], 104, "merged moves survive timer replacement")
  sim:assertHealthy()
end)

test("highest spell rank switch: off leaves buttons alone, Also in macros off leaves macros", function()
  local sim = new("retail", nil, ranked)
  sim.bar[1] = 102
  sim.macros[1] = { name = "FB", body = "/cast Frostbolt(Rank 2)" }
  sim:event("SPELLS_CHANGED")
  sim.ns.Core.SetFeature("highestRankMacros", false)
  sim.spellIDs[103] = true
  sim:event("SPELLS_CHANGED")
  equal(sim.bar[1], 103, "buttons move")
  equal(macro(sim, "FB").body, "/cast Frostbolt(Rank 2)", "macros stay")
  sim.ns.Core.SetFeature("highestRank", false)
  sim.spellIDs[104] = true
  sim:event("SPELLS_CHANGED")
  equal(sim.bar[1], 103, "switched off: nothing moves")
end)

test("spell ranks: Retail and Cata have none", function()
  for _, client in ipairs({ "retail", "cata" }) do
    local sim = new(client)
    equal(sim.ns.Macros.Ranks.Supported(), false, client .. " has no ranks")
    sim:command("macros ranks")
    local r = sim.ns.Macros.Analyze("/cast Frostbolt(Rank 1)")
    local found
    for _, p in ipairs(r.problems) do if p.text:find("no spell ranks", 1, true) then found = true end end
    assert(found, client .. ": pinned rank flagged")
  end
end)

test("WoW Forever: RANKS presets for every ranked spell you know", function()
  local sim = new("retail", nil, ranked)
  sim.spellbook = { "Frostbolt", "Blink", "Flash Heal", "Desperate Prayer" }
  sim:event("SPELLS_CHANGED")
  sim:command("macros presets")
  local Win = sim.ns.Macros.Window
  equal(Win.Mode(), "ranks", "/hg macros presets opens the RANKS mode")
  local w = sim.env.HighgroundMacroFrame
  assert(w.modes.ranks:IsShown(), "RANKS button shown where spells have ranks")
  local list = Win.List()
  equal(#list, 3, "ranked spells only: Blink has no ranks")
  equal(list[1].spell, "Desperate Prayer", "sorted by name")
  equal(sim.ns.Macros.Build(Win.Resolve(list[1])), "#showtooltip\n/cast Desperate Prayer", "self-only: a plain /cast")
  equal(Win.Variants(list[1]), nil, "self-only: no target variants")
  equal(sim.ns.Macros.Build(Win.Resolve(list[2])),
    "#showtooltip\n/cast [@mouseover,help,nodead][@target,help,nodead][@player] Flash Heal", "heal: mouseover chain")
  equal(sim.ns.Macros.Build(Win.Resolve(list[3])), "#showtooltip\n/cast Frostbolt", "damage: bare name, highest rank")
  assert(list[3].desc:find("rank 2", 1, true), "shows the current rank")
  local card
  for _, r in ipairs(w.rows) do if r:IsShown() and r.entry.spell == "Frostbolt" then card = r end end
  assert(card.desc.text:find("rank 2", 1, true), "preset explains the rank without showing source code")
  card.use.scripts.OnClick(card.use)
  equal(macro(sim, "Frostbolt").body, "#showtooltip\n/cast Frostbolt", "copied")
  sim.spellIDs[103] = true
  sim:event("SPELLS_CHANGED")
  assert(Win.List()[3].desc:find("rank 3", 1, true), "refreshed after learning a rank")
  equal(macro(sim, "Frostbolt").body, "#showtooltip\n/cast Frostbolt", "bare name needs no change")

  local cata = new("cata")
  cata:command("macros")
  equal(cata.env.HighgroundMacroFrame.modes.ranks, nil, "no Spell ranks choice without ranks")
  cata.ns.Macros.Window.SetMode("ranks")
  equal(cata.ns.Macros.Window.Mode(), "pvp", "RANKS mode falls back to PvP")
end)
