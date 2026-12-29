-- TOC and external XML dependencies. Keep the fixture paths and load order
-- in tests/test_manifests.py in sync with scripts/manifests.py. The Python
-- validator checks the complete XML. Here we only need load tags and pins.
return function(Runtime, compile)

local function read(file)
  local source = file:read("*a")
  file:close()
  return source
end

local function manifest(toc)
  local file = io.open(toc, "rb")
  if not file then return end
  local info = { dir = toc:match("^(.*/)") or "", entries = {}, metadata = {}, seen = {} }
  for line in read(file):gsub("^\239\187\191", ""):gmatch("[^\r\n]+") do
    line = line:match("^%s*(.-)%s*$")
    if line:sub(1, 1) == "#" then
      local key, value = line:match("^##%s*([%w_%-]+)%s*:%s*(.-)%s*$")
      if key then info.metadata[key] = value end
    elseif line ~= "" then
      info.entries[#info.entries + 1] = line
    end
  end
  local bindings = toc:match("%.toc$") and io.open(info.dir .. "Bindings.xml", "rb")
  if bindings then
    bindings:close()
    info.entries[#info.entries + 1] = "Bindings.xml"
  end
  return info
end

local function pathOf(relative)
  local name = relative:gsub("\\", "/")
  assert(not name:find("^/") and not name:find(":") and not ("/" .. name .. "/"):find("/../", 1, true),
    "Package path escapes the addon: " .. relative)
  if name:find("//", 1, true) or name:find("^%./") or name:find("/%./") then
    local parts = {}
    for part in name:gmatch("[^/]+") do if part ~= "." then parts[#parts + 1] = part end end
    name = table.concat(parts, "/")
  end
  assert(name ~= "" and name ~= ".", "Manifest entry is empty")
  return name
end

local entities = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }
local function fileAttribute(xml, start)
  -- A different attribute can itself contain 'file=' or '>'.
  while true do
    local _, last, key, _, value = xml:find([[^%s+([%w_:%.-]+)%s*=%s*(["'])(.-)%2]], start)
    if not last then return end
    if key == "file" then return (value:gsub("&(%a+);", entities)) end
    start = last + 1
  end
end

local function loadFile(sim, info, name)
  assert(not info.seen[name], "Duplicate or cyclic load of " .. name)
  info.seen[name] = true
  if info.addon == sim.addon then sim.loaded[#sim.loaded + 1] = name end
  local path = info.dir .. name
  if name:match("%.lua$") then
    setfenv(compile(path), sim.env)(info.addon, info.ns)
    return
  end
  assert(name:match("%.xml$"), "Unsupported manifest entry: " .. name)
  local xml = read(assert(io.open(path, "rb"))):gsub("<!%-%-.-%-%->", ""):gsub("<!%[CDATA%[.-%]%]>", "")
  local dir = name:match("^(.*/)") or ""
  for tag, start in xml:gmatch("<([%w_:%.-]+)()") do
    local kind = tag:match("([^:]+)$")
    if kind == "Script" or kind == "Include" then
      local file = fileAttribute(xml, start)
      if file or kind == "Include" then
        local relative = pathOf((file or ""):match("^%s*(.-)%s*$"))
        assert(relative:match(kind == "Script" and "%.lua$" or "%.xml$"), "Invalid " .. kind .. " dependency: " .. relative)
        if info == sim.primary then sim:load(dir .. relative) else loadFile(sim, info, dir .. relative) end
      end
    end
  end
  for frame, attributes, body in xml:gmatch('<Frame%s+name="([^"]+)"(.-)>(.-)</Frame>') do
    sim.templates[frame] = { mixin = assert(attributes:match('mixin="([^"]+)"')), body = body }
  end
end

-- Fixtures hook individual primary files, including those reached through XML.
function Runtime:load(name)
  local info = self.primary or { addon = self.addon, ns = self.ns, dir = self.addonDir or "", seen = {} }
  loadFile(self, info, pathOf(name))
end

function Runtime:loadManifest(toc)
  local info = assert(manifest(toc), "Missing manifest: " .. toc)
  self.primary, self.metadata, self.addonDir = info, info.metadata, info.dir
  info.addon, info.ns = self.addon, self.ns
  for _, name in ipairs(info.entries) do self:load(name) end
  self.primary = nil
end

local function loadSibling(sim, info)
  for _, name in ipairs(info.entries) do loadFile(sim, info, pathOf(name)) end
  -- Apply both types of SavedVariables after files run and before ADDON_LOADED.
  for key, names in pairs(info.metadata) do
    local field = key:lower()
    if field == "savedvariables" or field == "savedvariablespercharacter" then
      for global in names:gmatch("[%w_]+") do
        local value = sim.addonSaved and sim.addonSaved[global]
        if value ~= nil then sim.env[global] = value end
      end
    end
  end
end

-- Load each sibling once in its own namespace. A fixture failure must never
-- make a later retry report success without running the remaining files.
function Runtime:loadAddOn(name)
  if name == self.addon or self.addons[name] then return true end
  if self.disabledAddons and self.disabledAddons[name] then return false, "DISABLED" end
  if type(name) ~= "string" or name == "" or name == "." or name == ".." or name:find("[/\\:]")
    or self.missingAddons and self.missingAddons[name] then return false, "MISSING" end
  self.loading = self.loading or {}
  assert(not self.loading[name], "Recursive addon load: " .. name)
  local base = (self.addonDir or "") .. "../" .. name .. "/" .. name
  local info = self.client == "cata" and manifest(base .. "_Cata.toc") or manifest(base .. ".toc")
  if not info then return false, "MISSING" end
  self.addonMetadata = self.addonMetadata or {}
  self.addonMetadata[name] = info.metadata
  self.loading[name], info.addon, info.ns = true, name, {}
  local ok, err = pcall(loadSibling, self, info)
  self.loading[name] = nil
  if not ok then self.addonMetadata[name] = nil; error(err, 0) end
  self.addons[name] = info.ns
  self:event("ADDON_LOADED", name)
  return true
end

end
