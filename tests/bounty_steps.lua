return function(addon)
  local t = dofile("../../tools/harness.lua")(addon .. " bounty steps")
  local fixture = dofile("tests/bounties/public/fixture.lua")
  local flow = dofile("../../tests/bounty_flow.lua")
  local runtime = dofile("../../tools/wowsim/battleground/runtime.lua")
  local function new(build, name, saved)
    return fixture.new(name or "Poster", { addon = addon, build = build, client = build == 40402 and "cata" or "retail", saved = saved or {},
      runtime = function(client, db, configure)
        return runtime(client, db, function(s, env)
          configure(s, env); dofile("../../tools/wowsim/geometry.lua")(s)
        end)
      end })
  end
  for _, build in ipairs({ 40402, 120100, 16001 }) do
    t.test(build .. ": entering a target hands keyboard focus to the reward without posting", function()
      local s = new(build)
      local B = s.ns.Bounty
      local w = B.Form.Open(nil, "public")
      assert(w.name:HasFocus(), "a new bounty starts with the target")
      w.name:SetText("Enemy-Realm")
      w.name.scripts.OnEnterPressed(w.name)
      t.equal(w.step, 2, "the target was accepted")
      assert(w.gold:HasFocus() and not w.name:HasFocus(), "type gold without clicking another field")
      assert(not B.Public.Own("Enemy") and not B.Public.Publishing(), "Enter never publishes a draft")
      w.gold:SetText("1.2")
      assert(w.killBudget:GetText() == "" and w.goldWarning:GetText() ~= "", "invalid amounts never show a zero budget")
      flow.click(w.amounts[2])
      t.equal(w.gold:GetText(), "50", "a preset sets the per-kill reward")
      flow.click(w.amounts[3])
      t.equal(w.gold:GetText(), "100", "selecting another preset replaces the amount")
      w.gold.scripts.OnTabPressed(w.gold)
      assert(w.note:HasFocus() and not w.gold:HasFocus(), "Tab skips hidden custom fields")
      s.env.IsShiftKeyDown = function() return true end
      w.note.scripts.OnTabPressed(w.note)
      assert(w.gold:HasFocus() and not w.note:HasFocus(), "Shift-Tab reaches the amount again")
      flow.click(w.customizeButton); w.kills:SetText("200")
      w.gold.scripts.OnEnterPressed(w.gold)
      t.equal(w.step, 2, "pasting 200 kills cannot silently accept 20")
      assert(w.kills:HasFocus(), "correct the invalid kill count immediately")
      assert(w.error:GetText() ~= "")
      w.kills:SetText("3")
      assert(w.killBudget:GetText():find("300g", 1, true), "budget reflects every approved kill")
      w.note:SetFocus()
      w.note.scripts.OnEnterPressed(w.note)
      t.equal(w.step, 3, "Enter reaches review")
      assert(not w.note:HasFocus(), "review releases the keyboard")
      w.gold.scripts.OnEnterPressed(w.gold)
      assert(w:IsVisible() and not B.Public.Own("Enemy") and not B.Public.Publishing(), "hidden fields cannot submit")
      flow.click(w.action)
      t.equal(B.Public.Own("Enemy").gold, 100, "explicit confirmation publishes the per-kill amount")
      s:assertHealthy()
    end)

    t.test(build .. ": recent enemies fill exact names and a zero-reward private save stays local", function()
      local s = new(build)
      local B, H = s.ns.Bounty, s.ns.NearbyHistory
      local all, now = H.All(), s.env.time()
      all["Earlier"] = { times = 2, last = now - 80 }
      all["Late-Realm"] = { times = 1, last = now - 60 }
      all["Late"] = { times = 1, last = now - 35 }
      all["Night Shade-Other"] = { class = "ROGUE", times = 2, last = now - 10 }
      all["Old Friend"] = { times = 1, last = now - 25 }
      all["Tracked"] = { times = 0, last = now }
      all["Hidden"] = { muted = true, times = 1, last = now }
      all["Hidden-Realm"] = { times = 1, last = now - 1 }
      all["Poster-Realm"] = { times = 1, last = now }
      all["Bad"] = { times = 1, last = 0/0 }
      all["Broken"] = "old record"
      if build == 16001 then
        all["Poster-Other"] = { times = 2, last = now }
        all["Night Shade-Realm"] = { times = 2, last = now - 11 }
        all["Hidden-Other"] = { times = 2, last = now - 4 }
      end
      all["Reported"] = { times = 0, last = now, report = { by = "Friend" } }
      local w = B.Form.Open()
      t.equal(w.recentCount, 3, "only three recent enemies")
      t.equal(w.recent[1].player, "Night Shade-Other", "newest encounter")
      t.equal(w.recent[2].player, "Old Friend-Realm", "next newest")
      t.equal(w.recent[3].player, "Late-Realm", "aliases collapse")
      assert(w.quick:IsVisible() and not w.quick:IsEnabled(), "empty name disables quick save")
      w.name:SetText("POSTER-realm")
      assert(not w.quick:IsEnabled(), "self is rejected regardless of case")
      local sent, chat = #s.sent, #s.chat
      flow.click(w.recent[1])
      t.equal(B.Form.Name(w), "Night Shade-Other", "exact identity survives the button")
      t.equal(w.name:GetText(), build == 16001 and "Night Shade" or "Night Shade-Other", "Forever hides the internal suffix")
      assert(not next(B.Personal()) and not B.Public.Publishing(), "selecting a player cannot save or publish")
      flow.click(w.quick)
      local saved = B.Personal()[B.Key("Night Shade-Other")]
      assert(saved and saved.gold == 0 and not saved.note and saved.state == "personal")
      assert(not w:IsVisible() and B.Board.tab == "mine" and B.Board.messageTone == "success")
      assert(not B.Public.Publishing() and not next(B.Public.Data().offers))
      t.equal(#s.sent, sent, "no network sends")
      t.equal(#s.chat, chat, "no chat messages")
      s.ns.Core.db.nearbyHistory = false
      w = B.Form.Open()
      t.equal(w.recentCount, 0, "disabled history offers no remembered targets")
      assert(not w.recent[1]:IsVisible() and not w.recent[1].player)
      s:assertHealthy()
    end)

    t.test(build .. ": no quick save can discard a reward, custom terms or a newer listing", function()
      local s = new(build)
      local B = s.ns.Bounty
      local w = B.Form.Open("Enemy")
      flow.click(w.modes.public)
      assert(not w.quick:IsShown(), "never a public shortcut")
      flow.click(w.modes.guild)
      assert(not w.quick:IsShown(), "never an organization shortcut")
      flow.click(w.modes.personal); flow.click(w.action)
      w.gold:SetText("15"); flow.click(w.previous)
      assert(not w.quick:IsShown(), "reward stays in review")
      flow.click(w.action); w.gold:SetText(""); w.note:SetText("Keep this note"); flow.click(w.previous)
      assert(not w.quick:IsShown(), "no shortcut for notes")
      flow.click(w.action); w.note:SetText(""); flow.click(w.customizeButton); w.kills:SetText("3"); flow.click(w.previous)
      assert(not w.quick:IsShown(), "no shortcut for a custom hunt")
      flow.click(w.action); w.kills:SetText("1"); flow.click(w.previous)
      local previous = assert(B.Add("Enemy", 40, "Keep this"))
      flow.click(w.quick)
      t.equal(B.Personal()[B.Key("Enemy")], previous, "new private record survives a stale quick save")
      assert(w:IsVisible() and w.error:GetText() ~= "")
      w:Hide()
      w = B.Form.Open("Enemy")
      assert(not w.quick:IsShown(), "existing listings cannot bypass review")
      flow.click(w.action); w.gold:SetText("45"); flow.click(w.goldDetails)
      previous.gold = 70
      flow.click(B.GoldView.win.done)
      flow.click(w.action); flow.click(w.action)
      assert(w:IsVisible() and w.error:GetText() ~= "", "returning from settings retains the original revision")
      t.equal(previous.gold, 70, "saved amount stays current")
      t.equal(B.Personal()[B.Key("Enemy")], previous, "review cannot overwrite newer terms")
      s:assertHealthy()
    end)

    t.test(build .. ": grouped gold pastes use only the client's own grouping", function()
      local s = new(build)
      local B, T = s.ns.Bounty, s.ns.Bounty.Terms
      s.env.BreakUpLargeNumbers = function(n) return n == 1250 and "1,250" or tostring(n) end
      for _, value in ipairs({ "1,250", " 1250g ", "1,250 G", "1250" }) do t.equal(T.Gold(value), 1250, value) end
      for _, value in ipairs({ "1.250", "1.5g", "1e2", "1,25", "0x10", "9s", "-5", "1 0", "10000000" }) do
        t.equal(T.Gold(value), nil, value)
      end
      t.equal(T.Gold(""), 0, "optional reward")
      t.equal(T.Threshold(""), nil, "a threshold is required")
      t.equal(T.Threshold("999999999g"), 999999999, "upper threshold")
      t.equal(T.Threshold("1000000000"), nil, "over the threshold limit")
      s:command("bounty add 1,250g First Last; By the gate")
      t.equal(B.Personal()[B.Key("First Last")].gold, 1250, "private command with grouped gold")
      s:command("bounty add First Last")
      t.equal(B.Personal()[B.Key("First Last")].note, "By the gate", "no implicit reset via command")
      s.env.BreakUpLargeNumbers = function(n) return n == 1250 and "1 250" or tostring(n) end
      s:command("bounty add 1 250g Other Name")
      t.equal(B.Personal()[B.Key("Other Name")].gold, 1250, "space grouping before a two-part name")
      s:command("bounty shared threshold 1 250g")
      t.equal(s.ns.Core.O("bountyMinGold"), 1250, "space grouping in the command threshold")
      s:command("bounty shared publish on")
      s:command("bounty shared add 1 250g 2H Shared Name")
      t.equal(B.Public.Own("Shared Name").gold, 1250, "grouping in the shared command")
      assert(not B.Public.Post("POSTER-realm", 1, "2h"), "shared publishing rejects self aliases")
      t.equal(B.IsMe("Poster-Other"), build == 16001, "only Forever hides another realm")
      s:assertHealthy()
    end)

    t.test(build .. ": both command lists open the advertised draft without saving", function()
      local s = new(build)
      local B, O = s.ns.Bounty, s.ns.Options
      for _, key in ipairs({ "bounties-commands", "tools" }) do
        s.ns.Hub.Open(key)
        local opened = 0
        for _, row in ipairs(O.byKey[key].commandRows) do
          local command = row.definition.command
          if command == "bounty add" or command == "bounty shared add" then
            s.ns.Hub.Open(key)
            flow.click(row.button)
            local w = B.Form.win
            assert(w and w:IsVisible() and w.step == 1, "go straight to the target")
            t.equal(w.formMode, command == "bounty add" and "personal" or "public", "initial audience")
            assert(not next(B.Personal()) and not B.Public.Publishing())
            opened = opened + 1
            B.Board.win:Hide()
          end
        end
        t.equal(opened, 2, "both add actions in " .. key)
      end
      s:assertHealthy()
    end)

    t.test(build .. ": three visible steps validate before posting and preserve edits", function()
      local s = new(build)
      local B = s.ns.Bounty
      local w = B.Form.Open(nil, "public")
      t.equal(w.step, 1, "target is first")
      assert(w.name:IsVisible() and not w.gold:IsVisible() and not w.review:IsVisible())
      assert(not w.steps[2]:IsEnabled() and not w.steps[3]:IsEnabled(), "cannot skip validation")
      flow.click(w.action)
      assert(w.error:GetText() ~= "" and w.step == 1 and not B.Public.Publishing())
      w.name:SetText("Enemy-Realm"); flow.click(w.action)
      t.equal(w.step, 2, "reward is second")
      assert(w.gold:IsVisible() and not w.name:IsVisible() and not w.kills:IsVisible())
      flow.click(w.action)
      assert(w.error:GetText():find("at least 1g", 1, true) and w.step == 2)
      w.gold:SetText("25"); flow.click(w.customizeButton); w.kills:SetText("3")
      flow.click(w.expiryButtons["2h"]); w.note:SetText("Watch the bridge")
      flow.click(w.action)
      t.equal(w.step, 3, "review is third")
      assert(w.review:IsVisible() and not w.gold:IsVisible() and not w.kills:IsVisible())
      t.equal(w.review.audience:GetText(), "Shared board", "audience is explicit")
      t.equal(w.review.metrics[1].value:GetText(), "3", "kill goal matches the draft")
      t.equal(w.review.metrics[2].value:GetText(), "2 hours", "expiry matches the draft")
      t.equal(w.review.metrics[3].value:GetText(), "75g", "maximum reward includes every kill")
      assert(w.reviewPoster:IsVisible() and w.reviewPoster.title:GetText() == "WANTED", "review uses the actual wanted poster")
      t.equal(w.reviewPoster.reward:GetText(), "25g", "poster shows the draft reward per kill")
      t.equal(w.reviewPoster.note:GetText(), "Watch the bridge", "note is previewed on the poster")
      assert(not B.Public.Own("Enemy") and not B.Public.Publishing(), "review is not a commitment")
      flow.click(w.previous); w.gold:SetText("40"); flow.click(w.action)
      t.equal(w.review.metrics[3].value:GetText(), "120g", "review reflects edits")
      t.equal(w.reviewPoster.reward:GetText(), "40g", "poster also reflects reward edits")
      t.equal(w.action:GetText(), "Enable sharing & publish", "final action explains its opt-in")
      flow.click(w.action)
      local offer = assert(B.Public.Own("Enemy"))
      t.equal(offer.gold, 40, "exact reviewed amount saved")
      t.equal(offer.killsRequired, 3, "exact reviewed goal saved")
      t.equal(fixture.count(B.Public.Data().offers), 1, "one confirmation creates one reward")
      assert(B.Public.Publishing() and not B.Public.Receiving(), "independent receiving preference retained")
      s:assertHealthy()
    end)

    t.test(build .. ": draft posters follow the target without publishing or keeping a stale portrait", function()
      local s = new(build)
      local B = s.ns.Bounty
      s.units.target = { name = "Enemy", realm = "Realm", classID = 4, enemy = true }
      local w = B.Form.Open("Enemy-Realm", "personal")
      local sent = #s.sent
      flow.click(w.action); flow.click(w.action)
      local poster = w.reviewPoster
      t.equal(poster.portrait.texture, "portrait:Enemy-Realm", "preview uses the selected target's portrait")
      t.equal(poster.reward:GetText(), "No gold reward", "tracking-only draft has no invented reward")
      t.equal(w.review.audience:GetText(), "Only me", "private audience is distinct")
      assert(not w.review.metrics[2]:IsVisible(), "private drafts do not display the shared expiry")
      t.equal(w.review.metrics[3].value:GetText(), "0g", "tracking-only draft has no gold commitment")
      flow.click(w.steps[1]); w.name:SetText("Different-Realm")
      flow.click(w.action); w.note:SetText("New note"); flow.click(w.action)
      assert(not poster.portrait:IsShown() and poster.fallback:IsShown(), "changed target clears the previous portrait")
      t.equal(poster.fallback.texture, s.ns.Core.BOUNTY_UNKNOWN, "unknown players get a neutral portrait")
      t.equal(poster.name:GetText(), s.ns.Core.DisplayName("Different-Realm"), "poster follows target edits")
      t.equal(poster.note:GetText(), "New note", "poster follows note edits")
      s:advance(12)
      assert(poster:IsVisible(), "inline draft never expires like a sighting alert")
      assert(next(B.Personal()) == nil and next(B.Public.Data().offers) == nil and not B.Public.Publishing(), "preview creates no bounty")
      t.equal(#s.sent, sent, "review never sends the draft or its portrait")
      s:assertHealthy()
    end)

    t.test(build .. ": step navigation and settings preserve a draft without publishing", function()
      local s = new(build)
      local B = s.ns.Bounty
      local w = B.Form.Open("Enemy", "public")
      flow.click(w.action); w.gold:SetText("50"); w.note:SetText("Keep this draft")
      flow.click(w.goldDetails); flow.click(B.GoldView.win.done)
      t.equal(w.step, 2, "settings return to the reward step")
      t.equal(w.note:GetText(), "Keep this draft", "settings keep the draft")
      flow.click(w.action); flow.click(w.steps[1])
      t.equal(w.step, 1, "completed steps can be revisited")
      flow.click(w.action); t.equal(w.gold:GetText(), "50", "going back keeps the amount")
      flow.click(w.previous); flow.click(w.cancel)
      assert(not B.Public.Publishing() and not B.Public.Own("Enemy") and next(B.Personal()) == nil, "cancel never posts")
      s:assertHealthy()
    end)

    t.test(build .. ": sharing and claiming are visible and ownership controls funding", function()
      local s, hunter = new(build), new(build, "Hunter", { bountyReceive = true })
      local B, H = s.ns.Bounty, hunter.ns.Bounty
      local original = assert(B.Public.Post("Enemy", 100, "2h", "", true))
      local w = B.Details.Open(B.BoardModel.Rows("mine")[1])
      assert(not w.more and not w.cards[1].addGold:IsVisible(), "owner has no More menu or self contribution")
      assert(flow.action(w, "Edit reward"):IsVisible())
      flow.click(flow.action(w, "Share bounty"))
      local share = B.Exchange.shareWin
      assert(share:IsVisible() and share:GetText() == share.bountyURL, "one default sharing format")
      assert(share.instructions:GetText():find("Import bounty", 1, true), "recipient action is explicit")
      assert(H.Public.Merge(B.Public.Copy(original), original.by))
      local row = H.BoardModel.Rows("public")[1]
      w = H.Details.Open(row)
      assert(w.cards[1].addGold:IsVisible(), "another player can fund it")
      flow.click(flow.action(w, "Claim reward"))
      local claim = assert(H.Ledger.ForBounty(row))
      assert(H.Ledger.win:IsVisible(), "claim opens its review status")
      local count = fixture.count(H.Public.Data().claims)
      w = H.Details.Open(row); flow.click(flow.action(w, "View report"))
      t.equal(fixture.count(H.Public.Data().claims), count, "existing claim is opened without duplication")
      t.equal(claim.claimant, H.Me(), "hunter owns the report")
      s:assertHealthy(); hunter:assertHealthy()
    end)

    t.test(build .. ": notes are limited in bytes, so accented text is never cut on save", function()
      local s = new(build)
      local B = s.ns.Bounty
      local limits = {}
      getmetatable(s.env.UIParent).__index.SetMaxBytes = function(f, n) limits[f] = n end
      local w = B.Form.Open("Enemy-Realm", "personal")
      t.equal(limits[w.note], B.NOTE_MAX + 1, "the note box limits bytes, including the terminator")
      local accented = string.rep("é", B.NOTE_MAX / 2)
      w.note:SetText(accented .. "é"); w.gold:SetText("10")
      flow.click(w.action); flow.click(w.action)
      assert(w.error:GetText():find(B.NOTE_MAX .. " bytes", 1, true) and w.step == 2, "an over-long note blocks saving")
      assert(not B.Personal()[B.Key("Enemy-Realm")], "nothing is saved with a cut note")
      w.note:SetText(accented); flow.save(w)
      t.equal(B.Personal()[B.Key("Enemy-Realm")].note, accented, "a note at the limit keeps every letter")
      s:assertHealthy()
    end)

    t.test(build .. ": each step and its actions fit at normal and enlarged text", function()
      local s = new(build)
      local B = s.ns.Bounty
      for _, scale in ipairs({ 1, 1.5 }) do
        s.ns.Core.SetFontScale(scale)
        if s.ns.Hub then s.ns.Options.OpenTool("bountyboard") end
        local w = B.Form.Open("Enemy", "public")
        w.gold:SetText("50")
        w.note:SetText(string.rep("Watch the road. ", 4):sub(1, B.NOTE_MAX)) -- the longest allowed note
        for step = 1, 3 do
          t.equal(w.step, step, "visible step")
          for _, button in ipairs({ w.action, w.previous, w.cancel, unpack(w.steps) }) do
            if button:IsVisible() then assert(button.label:GetStringWidth() + 8 <= button:GetWidth(), "step labels fit") end
          end
          local fields, feedback = s.bounds(w.fields), s.bounds(w.error)
          local progress = s.bounds(w.stepper)
          assert(progress[2] + progress[4] + 16 <= fields[2], "all progress labels clear the form body")
          for index, button in ipairs(w.steps) do
            t.equal(button.state, index < step and "complete" or index == step and "current" or "upcoming", "progress follows the form")
          end
          assert(fields[2] + fields[4] + 2 <= feedback[2], "fields clear validation feedback")
          if step == 3 then
            local poster, summary, body = s.bounds(w.reviewPoster), s.bounds(w.review), s.bounds(w.fields.body)
            assert(poster[1] >= body[1] and poster[1] + poster[3] <= body[1] + body[3] + 0.01, "poster fits the form width")
            assert(poster[2] + poster[4] <= body[2] + body[4] + 0.01, "poster is fully reachable in the scroll body")
            assert(poster[1] + poster[3] <= summary[1] or poster[2] + poster[4] <= summary[2], "summary sits beside or below the poster")
            for _, field in ipairs({ w.reviewPoster.name, w.reviewPoster.note, w.review.audience, w.review.audienceHint,
              w.review.conditions, w.terms }) do
              assert(field:GetHeight() >= field:GetStringHeight(), "review text wraps without clipping")
            end
            local sections = { w.review.hero, w.review.stats, w.review.conditionsLabel, w.review.conditions, w.review.nextLabel, w.terms }
            for i, section in ipairs(sections) do
              local bounds = s.bounds(section)
              assert(bounds[1] >= summary[1] and bounds[1] + bounds[3] <= summary[1] + summary[3] + 0.01, "review sections fit their column")
              assert(bounds[2] + bounds[4] <= summary[2] + summary[4] + 0.01, "review height includes its last section")
              if i > 1 then
                local previous = s.bounds(sections[i - 1])
                assert(previous[2] + previous[4] <= bounds[2], "review sections do not overlap")
              end
            end
            w.fields:Scroll(10000)
            local view = s.bounds(w.fields.view)
            local last = s.bounds(w.reviewPoster)
            assert(last[2] + last[4] <= view[2] + view[4] + 0.01, "the bottom of a long poster remains reachable")
          end
          if step < 3 then flow.click(w.action) end
        end
        w:Hide()
      end
      s:assertHealthy()
    end)
  end
  t.finish()
end
