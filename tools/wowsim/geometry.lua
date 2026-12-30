-- Optional layout measurements for UI regressions and local previews.
-- Resolves native frame anchors; font metrics are approximate (no game
-- renderer). Install in the simulator's configure callback, before load.
return function(sim)
  local env = sim.env
  local methods = getmetatable(env.UIParent).__index
  local function wrap(name, flag)
    local original = methods[name]
    methods[name] = function(f, ...) f[flag] = true; return original(f, ...) end
  end
  wrap("SetWidth", "widthSet"); wrap("SetHeight", "heightSet")
  local size = methods.SetSize
  methods.SetSize = function(f, w, h) f.widthSet, f.heightSet = true, true; return size(f, w, h) end
  local clear = methods.ClearAllPoints
  methods.ClearAllPoints = function(f) f.allPoints = nil; clear(f) end
  for _, pair in ipairs({ { "SetJustifyH", "justifyH" }, { "SetJustifyV", "justifyV" },
    { "SetWordWrap", "wordWrap" }, { "SetMultiLine", "multiLine" } }) do
    methods[pair[1]] = function(f, value) f[pair[2]] = value end
  end
  local texture = methods.CreateTexture
  methods.CreateTexture = function(f, name, layer, _, sub)
    local t = texture(f, name); t.layer, t.subLayer = layer, sub; return t
  end
  local function plain(f)
    return (f.text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("||", "|")
  end
  local function charWidth(f)
    local face = f.font and f.font[1] or ""
    return (f.font and f.font[2] or 12) * ((face:find("FRIZQT") or face:find("Rye%-Regular")) and 0.8 or face:find("Mono") and 0.61 or 0.49)
  end
  -- Characters, not bytes: Cyrillic letters take two UTF-8 bytes and CJK
  -- three, but each is drawn as one glyph. Continuation bytes are 0x80-0xBF.
  local function length(line)
    if not line:find("[\128-\255]") then return #line end
    local _, continuation = line:gsub("[\128-\191]", "")
    return #line - continuation
  end
  local function textWidth(f)
    local longest = 0
    for line in (plain(f) .. "\n"):gmatch("(.-)\n") do longest = math.max(longest, length(line)) end
    return longest * charWidth(f)
  end
  local function textHeight(f, width)
    local n = 0
    for line in (plain(f) .. "\n"):gmatch("(.-)\n") do
      n = n + ((f.wordWrap or f.multiLine) and math.max(1, math.ceil(length(line) * charWidth(f) / math.max(1, width))) or 1)
    end
    return n * (f.font and f.font[2] or 12) * 1.2
  end
  local fractions = { TOPLEFT = { 0, 0 }, TOP = { 0.5, 0 }, TOPRIGHT = { 1, 0 },
    LEFT = { 0, 0.5 }, CENTER = { 0.5, 0.5 }, RIGHT = { 1, 0.5 },
    BOTTOMLEFT = { 0, 1 }, BOTTOM = { 0.5, 1 }, BOTTOMRIGHT = { 1, 1 } }
  local function scale(f)
    if type(f) ~= "table" or f == env.UIParent then return 1 end
    return (f.scale or 1) * scale(f.parent)
  end
  -- One measurement resolves each frame once: anchor chains with two points
  -- per row otherwise recompute shared ancestors exponentially. Results that
  -- passed through an anchor cycle's placeholder are not reused.
  local resolving, memo, depth, cycles = {}, {}, 0, 0
  local compute
  local function bounds(f)
    if not f or type(f) ~= "table" then return { 0, 0, 0, 0 } end
    local known = memo[f]
    if known then return known end
    if resolving[f] then cycles = cycles + 1; return { 0, 0, f.width or 0, f.height or 0 } end
    local before = cycles
    resolving[f], depth = true, depth + 1
    local ok, result = pcall(compute, f)
    resolving[f], depth = nil, depth - 1
    if depth == 0 then
      for key in pairs(memo) do memo[key] = nil end
      cycles = 0
    elseif ok and cycles == before then
      memo[f] = result
    end
    if not ok then error(result, 0) end
    return result
  end
  function compute(f)
    if f.allPoints then return bounds(f.allPoints) end
    local factor = scale(f)
    local w, h = f.widthSet and f.width or 0, f.heightSet and f.height or 0
    if f.kind == "FontString" then
      if not f.widthSet then w = textWidth(f) end
      if not f.heightSet then h = textHeight(f, w) end
    end
    w, h = w * factor, h * factor
    local points, last = {}, {}
    for _, a in ipairs(f.points) do last[a[1]] = a end
    for _, a in ipairs(f.points) do
      if last[a[1]] == a then
      local point, relative, rp, dx, dy = unpack(a)
      if type(relative) == "number" or relative == nil then
        dx, dy, relative, rp = relative or 0, rp or 0, f.parent, point
      elseif type(rp) == "number" or rp == nil then
        dx, dy, rp = rp or 0, dx or 0, point
      end
      if type(relative) == "string" then relative = env[relative] end
      local r = bounds(relative)
      local frac, rfrac = fractions[point], fractions[rp]
      points[#points + 1] = { frac[1], frac[2], r[1] + r[3] * rfrac[1] + (dx or 0) * factor,
        r[2] + r[4] * rfrac[2] - (dy or 0) * factor }
      end
    end
    for i, a in ipairs(points) do
      for j = i + 1, #points do
        local b = points[j]
        if math.abs(a[1] - b[1]) == 1 then w = math.abs(a[3] - b[3]) end
        if math.abs(a[2] - b[2]) == 1 then h = math.abs(a[4] - b[4]) end
      end
    end
    if f.kind == "FontString" and not f.heightSet then h = textHeight(f, w / factor) * factor end
    if f.multiLine then h = math.max(h, textHeight(f, w / factor) * factor) end
    local parent = #points == 0 and bounds(f.parent) or nil
    local x, y = parent and parent[1] or 0, parent and parent[2] or 0
    if points[1] then x, y = points[1][3] - w * points[1][1], points[1][4] - h * points[1][2] end
    if f.parent and f.parent.scrollChild == f then y = y - (f.parent.verticalScroll or 0) * factor end
    return { x, y, w, h }
  end
  sim.bounds = bounds
  -- Measures many frames against one unchanged layout, resolving shared
  -- anchors once. fn must not change layout.
  function sim.measureAll(fn)
    depth = depth + 1
    local ok, err = pcall(fn)
    depth = depth - 1
    for key in pairs(memo) do memo[key] = nil end
    cycles = 0
    if not ok then error(err, 0) end
  end
  sim.geometryScale = scale
  methods.GetEffectiveScale = function(f) return scale(f) * (env.UIParent.scale or 1) end
  methods.GetWidth = function(f) return bounds(f)[3] / scale(f) end
  methods.GetHeight = function(f) return bounds(f)[4] / scale(f) end
  methods.GetCenter = function(f)
    local b = bounds(f)
    return (b[1] + b[3] / 2) / scale(f), (env.UIParent:GetHeight() - b[2] - b[4] / 2) / scale(f)
  end
  -- The client measures a single-line string as drawn: cut to its width.
  methods.GetStringWidth = function(f)
    if f.secretText then return { secret = true } end
    local width = textWidth(f)
    if f.wordWrap == false and not f.multiLine then width = math.min(width, f:GetWidth()) end
    return width
  end
  methods.GetUnboundedStringWidth = function(f) return f.secretText and { secret = true } or textWidth(f) end
  methods.GetStringHeight = function(f) return textHeight(f, f:GetWidth()) end
  env.UIParent:SetSize(1280, 820)
end
