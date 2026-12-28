local t, new = ...

-- Scoring reuses its working tables; readable reasons only through Core.Explain.
for _, client in ipairs({ "cata", "retail" }) do
  t.test(client .. " scoring reuses bounded working data without keeping stale reasons", function()
    local sim = new(client, {})
    local C = sim.ns.Core
    sim:command("bg test"); sim:advance(3)
    local enemy, other = C.order[1], C.order[2]
    local reasons, components = enemy.reasons, enemy.comp
    assert(reasons ~= other.reasons and components ~= other.comp, "each enemy owns its explanation")
    enemy.burst, enemy.onMe = true, true; C.Explain(enemy)
    assert(enemy.comp.burst and table.concat(enemy.reasons, " "):find("targeting YOU", 1, true))
    enemy.burst, enemy.onMe = false, false; C.Explain(enemy)
    assert(not enemy.comp.burst and not table.concat(enemy.reasons, " "):find("targeting YOU", 1, true))
    t.equal(enemy.reasons, reasons, "reason array is reused")
    enemy.onMe = true; C.Score(enemy)
    t.equal(#enemy.reasons, 0, "ordinary scoring builds no readable reasons")
    local live = enemy.live
    assert(table.concat(C.Explain(enemy), " "):find("targeting YOU", 1, true), "explaining builds them on demand")
    t.equal(enemy.live, live, "explaining does not change the score")
    t.equal(enemy.comp, components, "component table is reused")
    for _ = 1, 10 do C.Recompute() end
    collectgarbage("collect"); collectgarbage("stop")
    local before = collectgarbage("count")
    local ok, err = pcall(function() for _ = 1, 200 do C.Recompute() end end)
    local allocated = collectgarbage("count") - before
    collectgarbage("restart")
    assert(ok, err)
    assert(allocated < 64, "steady scoring must not rebuild tables: " .. allocated .. " KiB / 200 ticks")
    sim:command("bg test")
    local calls, score = 0, C.Recompute
    C.Recompute = function(...) calls = calls + 1; return score(...) end
    sim:advance(3)
    t.equal(calls, 0, "stopping test cancels its scoring loop")
    sim:assertHealthy()
  end)
end

-- Steady renders keep row icons and an empty hero card's effects as they are.
for _, client in ipairs({ "cata", "retail" }) do
  t.test(client .. " steady kill-order renders redraw no icons and restart no effects", function()
    local sim = new(client, {})
    local C = sim.ns.Core
    sim:command("bg test"); sim:advance(3)
    local draws = 0
    for i = 1, C.MAX_ROWS do
      local icon = C.rows[i].icon
      local texture, atlas = icon.SetTexture, icon.SetAtlas
      icon.SetTexture = function(...) draws = draws + 1; return texture(...) end
      icon.SetAtlas = function(...) draws = draws + 1; return atlas(...) end
    end
    local sweep, stops = C.hero.sweep, 0
    local stop = sweep.Stop
    sweep.Stop = function(...) stops = stops + 1; return stop(...) end
    for _ = 1, 20 do C.Render() end
    t.equal(draws, 0, "unchanged specs and classes keep their icons")
    C.UpdateHero(nil, false)
    C.UpdateHero(nil, false)
    C.UpdateHero(nil, false)
    t.equal(stops, 1, "an emptied card stops its sweep once")
    sim:command("bg test")
    sim:assertHealthy()
  end)
end

t.test("a full roster keeps unchanged call macros across renders", function()
  local sim = new("retail", {})
  local C = sim.ns.Core
  for i = 1, C.MAX_ROWS do sim:enemy("Player" .. i) end
  sim:join()
  assert(C.rows[C.MAX_ROWS].entry, "all enemy rows are bound")
  local formats, writes, call = 0, 0, C.CallText
  C.CallText = function(...) formats = formats + 1; return call(...) end
  for _, row in ipairs(C.rows) do
    local set = row.SetAttribute
    row.SetAttribute = function(self, key, value)
      if key == "shift-macrotext1" then writes = writes + 1 end
      return set(self, key, value)
    end
  end
  for _ = 1, 20 do C.Render() end
  t.equal(formats, 0, "no formatting on steady renders")
  t.equal(writes, 0, "no secure writes on steady renders")
  local entry = C.rows[2].entry
  entry.carrier, entry.testStacks = true, 3
  C.Render()
  t.equal(formats, 1, "only the changed enemy needs a new message")
  t.equal(writes, 1, "only the changed row gets a new macro")
  assert(C.rows[2]:GetAttribute("shift-macrotext1"):find("3 stacks", 1, true))
  sim:assertHealthy()
end)
