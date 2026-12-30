local _, ns = ...
local Core, Kit, T = ns.Core, ns.Kit, ns.Theme
local A = {}
ns.Bounty.WantedArt = A

-- Only the middle stretches vertically. The nail, torn ends and corners
-- keep their proportions even on a long contract or a short contribution.
local function Paper(w, top, bottom)
  local t = w:CreateTexture(nil, "BACKGROUND")
  t:SetTexture(Core.BOUNTY_PAPER)
  t:SetTexCoord(0, 1, top, bottom)
  return t
end

function A.Build(w)
  -- A readable backing while a newly installed texture awaits a restart.
  w.backing = T.Fill(w, "BACKGROUND", "posterPaper", nil, -1)
  w.paperTop, w.paperBottom = Paper(w, 0, 0.1), Paper(w, 0.9, 1)
  w.paper = Paper(w, 0.1, 0.9)
  w.paper:SetPoint("TOPLEFT", w.paperTop, "BOTTOMLEFT")
  w.paper:SetPoint("BOTTOMRIGHT", w.paperBottom, "TOPRIGHT")
  w.statusRules = { T.Fill(w, "ARTWORK", "posterEdge"), T.Fill(w, "ARTWORK", "posterEdge") }
  w.rewardRules = { T.Fill(w, "ARTWORK", "posterEdge"), T.Fill(w, "ARTWORK", "posterEdge") }

  local well = CreateFrame("Frame", nil, w)
  w.portraitWell = well
  well:EnableMouse(false)
  local shade = well:CreateTexture(nil, "BACKGROUND")
  shade:SetTexture(Core.CIRCLE); shade:SetAllPoints(); T.Tint(shade, "posterWell")
  w.portrait = well:CreateTexture(nil, "ARTWORK"); w.portrait:SetAllPoints()
  w.fallback = well:CreateTexture(nil, "ARTWORK")
  w.seal = well:CreateTexture(nil, "OVERLAY")
  w.seal:SetTexture(Core.BOUNTY_SEAL)
  if well.CreateMaskTexture and w.portrait.AddMaskTexture and w.portrait.RemoveMaskTexture then
    local mask = well:CreateMaskTexture()
    mask:SetTexture(Core.CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints()
    w.portraitMask = mask
    w.portrait:AddMaskTexture(mask)
  end
end

function A.Sheet(w, width)
  w:SetWidth(width)
  local edge = math.ceil(width * 0.10)
  if edge ~= w.paperTop:GetHeight() then
    local offset = math.ceil(edge / 2)
    w.backing:ClearAllPoints()
    w.backing:SetPoint("TOPLEFT", offset, -offset)
    w.backing:SetPoint("BOTTOMRIGHT", -offset, offset)
  end
  Kit.Place(w.paperTop, "TOP", w, "TOP", 0, 0, width, edge)
  Kit.Place(w.paperBottom, "BOTTOM", w, "BOTTOM", 0, 0, width, edge)
  local inset = math.ceil(width * 0.07) + 8
  local margin = math.ceil(edge * 0.60) + 7
  if w.progress then
    w.progressWidth = width - 2 * inset
    Kit.Place(w.progress, "BOTTOMLEFT", w, "BOTTOMLEFT", inset, margin - 4)
  end
  return inset, margin, width - inset * 2
end

-- The engraved opening spans a third of the original 9:4 print. Leave
-- the live portrait just under the rim, with the wax above its lower edge.
function A.Likeness(w, x, y, width)
  local height = math.ceil(width * 4 / 9)
  local size = math.ceil(width * 0.36)
  Kit.Place(w.portraitWell, "TOPLEFT", w, "TOPLEFT", x + (width - size) / 2, -y - (height - size) / 2, size, size)
  Kit.Place(w.seal, "CENTER", w.portraitWell, "CENTER", 0, 0, width, height)
  local icon = math.floor(size * 0.70)
  Kit.Place(w.fallback, "CENTER", w.portraitWell, "CENTER", 0, 0, icon, icon)
  w.portraitWell:Show()
  return y + height
end

local function Width(fs)
  return fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
end

-- Measure the translated heading in the player's chosen face. Use a
-- small set of font sizes so recycling board cards cannot grow the cache.
local headings = { "posterHeadline", "posterTitle", "posterCardTitle", "posterShortTitle", "posterSmallTitle" }
local amounts = { "posterReward", "posterShortTitle", "posterSmallTitle" }
local function Fit(fs, span, roles, first)
  local available = (span - 4) * fs.wbSize / math.max(1, Width(fs))
  for i = first, #roles do
    local role = roles[i]
    local _, size = T.Font(role)
    if size <= available or i == #roles then
      if fs.wbRole ~= role then T.SetRole(fs, role) end
      return
    end
  end
end

function A.Heading(w, span, tight)
  Fit(w.title, span, headings, tight and (w.captureStatus and 4 or 3) or 1)
end

function A.Reward(w, span, tight)
  if not w.goldReward then T.SetRole(w.reward, "cardTitle"); return end
  if w.reward.wbFace ~= "rye" then T.SetRole(w.reward, "posterReward") end
  Fit(w.reward, span, amounts, (w.thumbnail or tight) and 2 or 1)
end

function A.Rules(lines, text, span)
  local gap = math.ceil(Width(text) / 2) + 9
  local length = math.min(56, math.floor(span / 2) - gap)
  for i, line in ipairs(lines) do
    local show = text:IsShown() and length >= 12
    line:SetShown(show)
    if show then Kit.Place(line, i == 1 and "RIGHT" or "LEFT", text, "CENTER", i == 1 and -gap or gap, 0, length, 1) end
  end
end
