local t = dofile("../../tools/harness.lua")("macro rank text")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function Forever()
  return new("retail", {}, function(_, env)
    env.SLASH_CAST1 = "/lancer"
    env.GetCursorInfo = function() return nil end
    env.GetBuildInfo = function() return "1.60.1", "70532", "Oct 22 2026", 16001 end
  end)
end

local function Upgrade(name, rank)
  if name == "Frostbolt" and rank == 1 then return 3 end
end

t.test("only spell actions and tooltip targets change in a mixed macro", function()
  local s = Forever()
  local keep = "/say Frostbolt(Rank 1)\n/run print('keep;Frostbolt(Rank 1)')\n#note Frostbolt(Rank 1)"
  local body = "#showtooltip Frostbolt(Rank 1)\n/cast Frostbolt(Rank 1)\n" .. keep
  local result, changed = s.ns.Macros.Ranks.Rewrite(body, Upgrade)
  t.equal(result, "#showtooltip Frostbolt(Rank 3)\n/cast Frostbolt(Rank 3)\n" .. keep, "literal text preserved")
  t.equal(changed, 2, "only spell references counted")
  s:assertHealthy()
end)

t.test("condition commas, forced actions, reset rules, tabs and line endings survive a rewrite", function()
  local s = Forever()
  local body = " #SHOW [@focus,harm][] Frostbolt(Rank 1)\r\n"
    .. "/castsequence [mod:alt,@focus][] reset=4/target  !Frostbolt(Rank 1), Blink,\tFrostbolt(Rank 1);"
    .. " [mod:shift] Frostbolt(Rank 1)  \n"
    .. "/CASTRANDOM Blink, Frostbolt(Rank 1)\r/use !Frostbolt(Rank 1) \n/userandom Frostbolt(Rank 1), 13\n"
    .. "/spell Frostbolt(Rank 1)\n"
  local result, changed = s.ns.Macros.Ranks.Rewrite(body, Upgrade)
  t.equal(result, (body:gsub("Rank 1", "Rank 3")), "preserved everything but the digits")
  t.equal(changed, 8, "one change per reference")
  local keep = "/cast Frostbolt(Phase 1)\n/cast Frostbolt(Rank 1) more\n/cast [broken,Frostbolt(Rank 1)"
    .. "\n/target Frostbolt(Rank 1)\n/cast [known:Frostbolt(Rank 1)] Blink\n#showother Frostbolt(Rank 1)"
    .. "\n/cast [broken;Frostbolt(Rank 1);harm] Blink"
    .. "\n/script print('a;Frostbolt(Rank 1)')\n/custom Frostbolt(Rank 1)\n/cast Frostbolt(Rank 0)"
  t.equal(s.ns.Macros.Ranks.Rewrite(keep, error), keep, "no lookup of non-spells or malformed references")
  s:assertHealthy()
end)

t.test("client slash alias, translated rank and multibyte name are shared by compiler and updater", function()
  local s = Forever()
  local M = s.ns.Macros
  s.env.RANK = "Rang"
  local action = "Éclair de givre"
  s.known[action] = true
  local body = "/lancer " .. action .. "(Rang 1)"
  local out = M.Ranks.Rewrite(body, function(name, rank)
    t.equal(name, action, "full name")
    t.equal(rank, 1, "translated rank")
    return 12
  end)
  t.equal(out, "/lancer Éclair de givre(Rang 12)", "two-digit replacement")
  t.equal(M.Analyze(out).warnings, 0, "recognized as a known spell")
  s:command("macros build")
  local actions = M.BuildPanel.ReadActions("/cast !Éclair de givre(Rang 12)")
  t.equal(actions[1].rank, "12", "reopened builder rank")
  t.equal(actions[1].spell, action, "reopened builder spell")
  s:assertHealthy()
end)

t.test("localized presets keep the rank and forced-step spelling while resolving the spell", function()
  local s = new("retail", {}, function(_, env)
    env.GetLocale = function() return "frFR" end
    env.RANK = "Rang"
  end)
  local M = s.ns.Macros
  M.Host.SpellName = function(id) if id == 1766 then return "Coup de pied" end end
  local text = "/castsequence [@focus][] reset=target !Kick(Rang 1), Kick(Rang 2)"
  t.equal(M.LocalBody(text, "forever"), "/castsequence [@focus][] reset=target !Coup de pied(Rang 1), Coup de pied(Rang 2)",
    "preset list retains conditions, reset and rank")
  s.known["Coup de pied"] = true
  t.equal(#M.Missing({ verb = "castsequence", spell = "!Kick(Rang 1), Kick(Rang 2)" }), 0, "localized spellbook check")
  t.equal(M.LocalBody("/run print('Kick(Rang 2)')", "forever"), "/run print('Kick(Rang 2)')", "script stays literal")
  s:assertHealthy()
end)

t.test("learned and manual upgrades preserve chat and support undo", function()
  local s = Forever()
  local M, top = s.ns.Macros, 2
  M.Ranks.Highest = function(name) if name == "Frostbolt" then return 100 + top, top end end
  local text = "/say Frostbolt(Rank 2)\n/run print('go;Frostbolt(Rank 2)')"
  local function body(a, b)
    return "/castsequence reset=target Frostbolt(Rank " .. a .. "), Frostbolt(Rank " .. b .. ")\n" .. text
  end
  s.macros[1] = { name = "Rotation", body = body(2, 1) }
  s.macros[2] = { name = "Chat", body = text }
  s:event("UPDATE_MACROS")
  s:event("SPELLS_CHANGED")
  top = 3
  s:event("SPELLS_CHANGED")
  t.equal(s.macros[1].body, body(3, 1), "only learned rank advanced")
  s:command("macros ranks")
  t.equal(s.macros[1].body, body(3, 3), "explicit downrank upgrade")
  t.equal(s.macros[2].body, text, "chat untouched")
  local backups = M.Backups.All()
  t.equal(#backups, 2, "one backup per changed macro per edit")
  assert(M.Backups.Undo(backups[1]))
  t.equal(s.macros[1].body, body(3, 1), "manual upgrade undone")
  assert(M.Backups.Undo(backups[2]))
  t.equal(s.macros[1].body, body(2, 1), "original text restored exactly")
  s.env.GetCursorInfo = nil
  s:command("macros ranks")
  t.equal(M.Ranks.upgrade.state, "failed", "an unreadable cursor blocks the whole batch")
  t.equal(s.macros[1].body, body(2, 1), "failed batch does not touch the text")
  s:assertHealthy()
end)

t.test("review every sequence and random step without flagging owned items or intentional downranks", function()
  local s = Forever()
  local M = s.ns.Macros
  s.known.Frostbolt, s.known.Blink = true, true
  s.bags, s.equipped = { "Potion" }, { [13] = "Charm" }
  M.Ranks.Highest = function(name) if name == "Frostbolt" then return 103, 3 end end
  local line = "/castsequence [@focus,harm][] reset=target Blink, Frostbolt(Rank 1), Blink; Potion, Charm, Typo, Typo, null"
  local r = M.Analyze(line)
  t.equal(r.warnings, 2, "one missing step and one pinned rank")
  t.equal(r.errors, 0, "valid syntax")
  local explain = M.Explain(r)[1]
  assert(explain:find("your focus") and explain:find("your target") and explain:find("Potion, then Charm"))
  t.equal(M.Analyze("/cast [mod:shift] Frostbolt(Rank 2); Frostbolt").warnings, 0, "deliberate downrank")
  t.equal(M.Analyze("/castsequence Frostbolt(Rank 2), Frostbolt").warnings, 0, "alternating ranks")
  t.equal(M.Analyze("/castrandom !Frostbolt(Rank 4), Blink").warnings, 1, "unlearned rank")
  t.equal(M.Analyze("/castrandom Typo, Typo").warnings, 1, "repeated miss")
  t.equal(M.Analyze("/use Frostbolt\n/userandom 13, 0 2, Charm, Blink, Potion").warnings, 0, "spell and item choices")
  t.equal(M.Analyze("/userandom Charm, Missing").warnings, 1, "missing item")
  t.equal(M.Analyze("/equip Blink").warnings, 1, "equip needs an item")
  t.equal(M.Analyze("/castsequence Bite, Growl", { pet = true }).warnings, 0, "pet spells")
  t.equal(#M.Missing({ verb = "castsequence", spell = "!Blink, Frostbolt(Rank 1), Potion, 13, null" }), 0, "usable")
  s:assertHealthy()
end)

t.finish("Macro rank text: " .. t.tests .. " scenarios")
