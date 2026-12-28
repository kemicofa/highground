local _, ns = ...
local Macros = ns.Macros

---------------------------------------------------------------------------
-- Macros.Merge(base, mine, theirs): three-way merge of macro lines. base is
-- what the builder made last, mine the text now (hand edits), theirs what
-- the builder makes now. A stretch only one side changed takes that side.
-- Where both changed it, the builder's lines win (the newest choice) and
-- lines typed by hand there follow them. Pure: no game calls.
---------------------------------------------------------------------------
local function Lines(s)
  local t = {}
  for l in (s .. "\n"):gmatch("(.-)\n") do t[#t + 1] = l end
  if t[#t] == "" and #t > 1 then t[#t] = nil end
  return t
end

-- Very large, unsavable drafts can contain thousands of lines. Use
-- successive exact matches there so pasting text cannot cause a quadratic
-- allocation on the next keystroke. Repeated lines consume one slot each.
local function Positions(b)
  local positions = {}
  for j, line in ipairs(b) do
    local list = positions[line]
    if not list then list = { next = 1 }; positions[line] = list end
    list[#list + 1] = j
  end
  return positions
end

local function OrderedMatch(a, b)
  local map, positions, last = {}, Positions(b), 0
  for i, line in ipairs(a) do
    local list = positions[line]
    if list then
      local n = list.next
      while list[n] and list[n] <= last do n = n + 1 end
      list.next = n + 1
      if list[n] then last, map[i] = list[n], list[n] end
    end
  end
  return map
end

-- Longest common subsequence: { [index in a] = index in b }.
local function Match(a, b)
  if #a * #b > 65536 then return OrderedMatch(a, b) end
  local L = {}
  for i = #a + 1, 1, -1 do
    L[i] = {}
    for j = #b + 1, 1, -1 do
      if i > #a or j > #b then L[i][j] = 0
      elseif a[i] == b[j] then L[i][j] = L[i + 1][j + 1] + 1
      else L[i][j] = math.max(L[i + 1][j], L[i][j + 1]) end
    end
  end
  local map, i, j = {}, 1, 1
  while i <= #a and j <= #b do
    if a[i] == b[j] then map[i] = j; i = i + 1; j = j + 1
    elseif L[i + 1][j] >= L[i][j + 1] then i = i + 1
    else j = j + 1 end
  end
  return map
end

local function Same(x, y)
  if #x ~= #y then return false end
  for i = 1, #x do if x[i] ~= y[i] then return false end end
  return true
end

-- If only the order changed, move single-line hand edits with their
-- original actions. Equal names keep their relative occurrence order.
local function Reordered(b, m, t)
  if #b ~= #m or #b ~= #t then return end
  local source, out = Positions(b), {}
  for i, line in ipairs(t) do
    local list = source[line]
    if not list or not list[list.next] then return end
    out[i] = m[list[list.next]]
    list.next = list.next + 1
  end
  return table.concat(out, "\n")
end

-- A change replaces [first, after) in the original. Keeping the two
-- sets of edits separate lets a change to the very next line stand on
-- its own, even when there is no unchanged line in between.
local function Edits(base, side, changes)
  local map, from, start = Match(base, side), 1, 1
  map[#base + 1] = #side + 1
  for i = 1, #base + 1 do
    if map[i] then
      if from < i or start < map[i] then
        changes[#changes + 1] = { first = from, after = i, side = side, start = start, stop = map[i] - 1 }
      end
      from, start = i + 1, map[i] + 1
    end
  end
end

local function Append(out, lines, first, last)
  for i = first, last do out[#out + 1] = lines[i] end
end

local function Region(base, side, changes, i, j, first, after)
  local out = {}
  for n = i, j do
    local e = changes[n]
    if e.side == side then
      Append(out, base, first, e.first - 1)
      Append(out, side, e.start, e.stop)
      first = e.after
    end
  end
  Append(out, base, first, after - 1)
  return out
end

function Macros.Merge(base, mine, theirs, appended)
  -- Replace a whole generated block in place. In particular, if its only
  -- line changes there is no shared line for a three-way merge to anchor to.
  if mine == base or mine == theirs then return theirs end
  if base ~= "" and base ~= theirs then
    local at = appended and mine:sub(-#base - 1) == "\n" .. base and #mine - #base + 1
      or ("\n" .. mine .. "\n"):find("\n" .. base .. "\n", 1, true)
    if at then
      local before, after = mine:sub(1, at - 1), mine:sub(at + #base)
      if theirs == "" then
        if after ~= "" then after = after:sub(2) else before = before:sub(1, -2) end
      end
      return before .. theirs .. after
    end
  end
  local B, M, T = Lines(base), Lines(mine), Lines(theirs)
  local moved = Reordered(B, M, T)
  if moved then return moved end
  local changes, out = {}, {}
  Edits(B, M, changes); Edits(B, T, changes)
  table.sort(changes, function(x, y)
    if x.first ~= y.first then return x.first < y.first end
    return x.after < y.after
  end)
  local i, from = 1, 1
  while i <= #changes do
    local change = changes[i]
    local first, after, j = change.first, change.after, i
    Append(out, B, from, first - 1)
    while changes[j + 1] do
      local nextEdit = changes[j + 1]
      if nextEdit.first >= after and not (first == after and nextEdit.first == first and nextEdit.after == first) then break end
      j, after = j + 1, math.max(after, nextEdit.after)
    end
    if i == j then
      Append(out, change.side, change.start, change.stop)
    else
      local m = Region(B, M, changes, i, j, first, after)
      local t = Region(B, T, changes, i, j, first, after)
      Append(out, t, 1, #t)
      if not Same(m, t) then
        local old, new = {}, {}
        for n = first, after - 1 do old[B[n]] = (old[B[n]] or 0) + 1 end
        for _, l in ipairs(t) do new[l] = (new[l] or 0) + 1 end
        for _, l in ipairs(m) do
          if (old[l] or 0) <= 0 and (new[l] or 0) <= 0 then out[#out + 1] = l end
          old[l], new[l] = (old[l] or 0) - 1, (new[l] or 0) - 1
        end
      end
    end
    i, from = j + 1, after
  end
  Append(out, B, from, #B)
  return table.concat(out, "\n")
end
