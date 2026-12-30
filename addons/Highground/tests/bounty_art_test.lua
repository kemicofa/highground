-- Real poster surfaces, including the short-screen two- and three-action alerts.
local t = dofile("../../tools/harness.lua")("wanted poster art")
local runtime = dofile("../../tools/wowsim/battleground/runtime.lua")

local function new(masks)
  return runtime("retail", {}, function(s, env)
    dofile("../../tools/wowsim/geometry.lua")(s)
    if masks then
      local methods = getmetatable(env.UIParent).__index
      methods.CreateMaskTexture = methods.CreateTexture
      methods.AddMaskTexture = function(texture, mask)
        assert(not texture.mask, "a borrowed face must not stack masks")
        texture.mask = mask
      end
      methods.RemoveMaskTexture = function(texture, mask)
        assert(texture.mask == mask, "only the owning frame may detach its mask")
        texture.mask = nil
      end
    end
  end)
end

local function checkArt(s, w)
  local Core = s.ns.Core
  local paper, top, bottom = s.bounds(w.paper), s.bounds(w.paperTop), s.bounds(w.paperBottom)
  t.equal(w.paper.texture, Core.BOUNTY_PAPER)
  t.close(top[2] + top[4], paper[2], "sheet meets the nail")
  t.close(paper[2] + paper[4], bottom[2], "sheet meets the torn edge")
  if not w.portraitWell:IsShown() then return end
  local seal, face = s.bounds(w.seal), s.bounds(w.portraitWell)
  local status, name = s.bounds(w.status), s.bounds(w.name)
  t.equal(w.seal.texture, Core.BOUNTY_SEAL)
  assert(w.seal:IsVisible() and seal[3] > 2 * face[3] and seal[4] > face[4], "both wings surround the portrait")
  t.close(seal[1] + seal[3] / 2, face[1] + face[3] / 2, "portrait centered horizontally")
  t.close(seal[2] + seal[4] / 2, face[2] + face[4] / 2, "portrait centered vertically")
  assert(status[2] + status[4] <= seal[2] and seal[2] + seal[4] <= name[2], "print clears both text blocks")
  assert(seal[1] > paper[1] and seal[1] + seal[3] < paper[1] + paper[3], "wingtips stay on paper")
end

t.test("the paper and crest follow the target without rebuilding on refresh", function()
  local s = new(true)
  local B = s.ns.Bounty
  local w = B.Poster.Build(true)
  local original = w.portrait
  s.units.target = { name = "Enemy", realm = "Realm", enemy = true, classID = 4 }
  B.Portraits.Capture("Enemy-Realm", "target", true)
  s.units.target = nil
  B.Wanted.Fill(w, { name = "Enemy-Realm", gold = 500 }, { preview = true })
  w:Show()
  assert(w.title.wbFace == "rye" and w.title.wbSize >= 40 and w.reward.wbFace == "rye", "display type for heading and gold")
  assert(w.borrowedPortrait and w.portrait.mask == w.portraitMask and w.portraitMask, "cached face is masked in this frame")
  local borrowed = w.portrait
  checkArt(s, w)
  local writes, count = 0, #s.frames
  for _, region in ipairs({ w.paperTop, w.paper, w.paperBottom, w.seal, w.portraitWell }) do
    for _, key in ipairs({ "SetTexture", "SetPoint", "SetSize" }) do
      local set = region[key]
      region[key] = function(...) writes = writes + 1; return set(...) end
    end
  end
  for i = 1, 25 do B.Wanted.Layout(w) end
  t.equal(#s.frames, count, "no new regions")
  t.equal(writes, 0, "unchanged artwork needs no texture, size or anchor writes")
  B.Wanted.Fill(w, { name = "Different-Realm", gold = 0 }, { preview = true })
  assert(not borrowed.mask and not borrowed:IsShown() and w.portrait == original and original.mask == w.portraitMask)
  assert(w.fallback:IsVisible() and not w.portrait:IsShown() and w.reward:GetText() == "No gold reward")
  checkArt(s, w)
  s:assertHealthy()
end)

t.test("every catalog keeps oversized text, long realm names and capture controls on a short screen", function()
  local s = new()
  local B = s.ns.Bounty
  s.env.UIParent:SetSize(1024, 600)
  s.ns.Core.SetFontScale(1.5)
  for _, def in ipairs(s.ns.LocaleDefinitions) do
    s.ns.Localization.SetPreference(def.key)
    for _, key in ipairs({ "poster", "match", "kill" }) do
      s:command("bounty test " .. key)
      local w = key == "poster" and B.Poster.previewWin or key == "match" and B.Matches.previewWin or B.Proof.previewWin
      if key == "kill" then
        B.Preview.bounty.name = "Twelvenamesss-ARealmWithAVeryLongName"
        B.Preview.bounty.gold = B.MAX_GOLD
        B.Preview.Capture("failed")
        assert(w.captureStatus:IsVisible() and w.retry:IsVisible())
      else
        t.equal(w.title:GetText(), s.ns.Locale:Get("shared.marks.wanted.a5eefe"))
      end
      assert(w:GetHeight() <= 552 and w:GetWidth() <= 976, def.key .. " " .. key .. " fits")
      assert(w.title:GetHeight() >= w.title:GetStringHeight() and w.name:GetHeight() >= w.name:GetStringHeight())
      checkArt(s, w)
      for _, field in ipairs({ "details", "secondaryAction", "retry" }) do
        local button = w[field]
        if button and button:IsVisible() then
          assert(button.label:GetStringHeight() <= button:GetHeight() and button.label:GetWidth() <= button:GetWidth())
        end
      end
      s:command("bounty test stop")
      assert(not w:IsVisible() and not B.Preview.state)
    end
  end
  s:assertHealthy()
end)
t.finish()
