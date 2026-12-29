local _, ns = ...
local Macros = ns.Macros
local Ranks, Host = Macros.Ranks, Macros.Host

-- Parse the rank only at the end of one action. Leave other qualifiers
-- such as "(Phase 2)" in the name. The last two returns bound the digits.
function Ranks.Parse(action)
  local name = Host.Trim(action):gsub("^!%s*", "")
  local start, word, first, digits, after = action:match("()%(([^%d%(%)]+)()(%d+)()%s*%)%s*$")
  if not first then return name end
  word = Host.Trim(word):lower()
  if word ~= "rank" and word ~= (RANK or "Rank"):lower() then return name end
  local spell = Host.Trim(action:sub(1, start - 1)):gsub("^!%s*", "")
  if spell == "" or tonumber(digits) < 1 then return name end
  return spell, tonumber(digits), first, after
end

-- Keep all original bytes except the rank digits. Parsing the command
-- first prevents rewriting chat, slash arguments, comments and scripts.
-- The same traversal also collects tracked spell names on macro changes.
function Ranks.Rewrite(body, to)
  if not body:find("%d%s*%)") then return body, 0 end
  local count, cmd = 0
  local function replace(action)
    local name, rank, first, after = Ranks.Parse(action)
    if not rank then return end
    local nextRank = to(name, rank)
    if not nextRank or nextRank == rank then return end
    count = count + 1
    return action:sub(1, first - 1) .. nextRank .. action:sub(after)
  end
  local function clause(text)
    -- Skip all leading condition groups before looking for step commas.
    local i = text:match("^%s*()")
    while text:sub(i, i) == "[" do
      i = text:match("^%[[^%[%]]*%]%s*()", i)
      if not i then return end
    end
    if text:find("[%[%]]", i) then return end
    if cmd == "castsequence" then i = text:match("^reset=%S+%s+()", i) or i end
    local actions = text:sub(i)
    if cmd == "castsequence" or cmd == "castrandom" or cmd == "userandom" then
      return text:sub(1, i - 1) .. actions:gsub("[^,]+", replace)
    end
    local changed = replace(actions)
    if changed then return text:sub(1, i - 1) .. changed end
  end
  local out = body:gsub("[^\r\n]+", function(line)
    local prefix, word, args = line:match("^(%s*([/#]%S+)%s+)(.+)$")
    if not word then return end
    word = word:lower()
    if word == "#showtooltip" or word == "#show" then
      cmd = word
    elseif word:sub(1, 1) == "/" then
      cmd = Macros.Compiler.ActionVerb(word:sub(2))
    else
      return
    end
    if cmd and not args:find("%[[^%]]*;") then return prefix .. args:gsub("[^;]+", clause) end
  end)
  return out, count
end
