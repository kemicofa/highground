local test, new, check = ...
local function equal(a, b, why) return check(a, b, why or "values match") end

local function click(button) button.scripts.OnClick(button) end
local function nav(w, key)
  for _, b in ipairs(w.nav) do if b.section.key == key then return b end end
  error("Missing navigation: " .. key)
end
local function history(router, names, index)
  local entries, cursor = router:History()
  local actual = {}
  for i, entry in ipairs(entries) do actual[i] = entry.name end
  equal(table.concat(actual, ","), names, "history entries")
  equal(cursor, index, "history cursor")
end

for _, client in ipairs({ "cata", "retail", "forever" }) do
local function setup()
  return new(client == "forever" and "retail" or client, {}, function(sim)
    if client == "forever" then sim.env.GetBuildInfo = function() return "1.60.1", "1", "", 16001 end end
    dofile("../../tools/wowsim/geometry.lua")(sim)
  end)
end

test(client .. " hub history follows shortcuts, sidebar clicks, combat and reopen", function()
  local sim = setup()
  local Hub = sim.ns.Hub
  assert(Hub.Open("home"))
  local w, router = Hub.win, Hub.GetRouter()
  assert(not w.back:IsEnabled() and not w.forward:IsEnabled(), "initial history controls disabled")
  click(Hub.home.shortcuts[1])
  equal(router:Current().name, "addons", "Home shortcut uses routing")
  click(nav(w, "macros-settings"))
  sim:setCombat(true)
  click(nav(w, "bounty"))
  history(router, "home,addons,macros-settings,bounty", 4)
  click(w.back)
  equal(Hub.current, "macros-settings", "Back selects previous component in combat")
  equal(sim.ns.Options.byKey["macros-settings"].frame:GetParent(), Hub.content, "previous component mounted")
  assert(nav(w, "macros-settings").selectedMark:IsShown(), "sidebar follows Back")
  assert(w.forward:IsEnabled(), "Forward enabled after Back")
  click(w.back); click(w.forward)
  equal(Hub.current, "macros-settings", "Forward restores component")
  sim:setCombat(false)
  sim:command("config tools")
  history(router, "home,addons,macros-settings,tools", 4)
  assert(not w.forward:IsEnabled(), "new branch retires forward history")
  assert(Hub.Back())
  click(sim.ns.Options.byKey["macros-settings"].openTool)
  equal(sim.ns.Macros.Window.win:GetParent(), sim.env.UIParent, "launcher opens the separate tool")
  assert(not Hub.win:IsVisible(), "configuration is hidden while working")
  assert(Hub.Open())
  history(router, "home,addons,macros-settings,tools", 3)
  equal(sim.ns.Options.byKey["macros-settings"].frame:GetParent(), Hub.content, "reopened page borrowed again")
  for _, scale in ipairs({ 1, 1.5 }) do
    sim.ns.Core.SetFontScale(scale)
    local title, back, forward, close = sim.bounds(w.title), sim.bounds(w.back), sim.bounds(w.forward), sim.bounds(w.close)
    assert(title[1] + title[3] < back[1] and back[1] + back[3] < forward[1]
      and forward[1] + forward[3] < close[1], "history controls fit the shared header")
  end
  assert(router:ClearHistory())
  assert(not w.back:IsEnabled() and not w.forward:IsEnabled(), "history event updates both controls")
  sim:assertHealthy()
end)

test(client .. " closing the hub starts the next visit fresh; dialogs and tools return to it", function()
  local sim = setup()
  local Hub = sim.ns.Hub
  local function expanded()
    local open = {}
    for _, b in ipairs(Hub.win.navGroups) do if b.expanded then open[#open + 1] = b.groupTitle end end
    return table.concat(open, ",")
  end
  sim:command("")
  local w, router, bg = Hub.win, Hub.GetRouter(), sim.ns.Options.featurePages.battlegrounds
  equal(Hub.current, "home", "/hg opens Home")
  click(nav(w, "macros-settings")); click(nav(w, "battlegrounds-settings"))
  bg.scroll:SetVerticalScroll(60)
  local child = sim.ns.Kit.CopyBox(nil, { title = "Detail" })
  child:Open(); click(child.done)
  assert(w:IsShown(), "closing a dialog returns to the hub")
  history(router, "home,macros-settings,battlegrounds-settings", 3)
  click(w.back); click(sim.ns.Options.byKey["macros-settings"].openTool)
  assert(not w:IsShown(), "the tool replaces the hub")
  click(sim.ns.Macros.Window.win.close)
  assert(w:IsShown(), "closing a tool launched from the hub returns to it")
  equal(Hub.current, "macros-settings", "on the same page")
  history(router, "home,macros-settings,battlegrounds-settings", 2)
  sim:runScript(w, "OnHide")
  assert(Hub.Open())
  history(router, "home,macros-settings,battlegrounds-settings", 2)
  local closes = { function() click(w.close) end, function() sim:command("") end,
    function() sim.env.Highground_Hub() end, function() click(Hub.home.start) end }
  for i, close in ipairs(closes) do
    if i == #closes then Hub.Open("home") end
    close()
    assert(not w:IsShown(), "closed")
    sim:command("")
    equal(Hub.current, "home", "reopening starts at Home")
    history(router, "home", 1)
    assert(not w.back:IsEnabled() and not w.forward:IsEnabled(), "a new visit has no Back or Forward")
    equal(expanded(), "", "sidebar groups start collapsed")
    click(nav(w, "battlegrounds-settings"))
    equal(bg.scroll:GetVerticalScroll(), 0, "pages start at the top")
    bg.scroll:SetVerticalScroll(60)
  end
  click(w.close); sim:command("config nearby")
  history(router, "nearby", 1)
  equal(expanded(), "Nearby", "only the requested page's group opens")
  sim:assertHealthy()
end)

test(client .. " guides and panel placement launched from the hub return to the same page", function()
  local sim = setup()
  local Hub, O, S = sim.ns.Hub, sim.ns.Onboarding, sim.ns.Setup
  local C = O.Coach
  local key = "battlegrounds-previews"
  assert(Hub.Open("home")); assert(Hub.Open(key))
  local w, router, page = Hub.win, Hub.GetRouter(), sim.ns.Options.byKey[key]
  local function back(why)
    assert(w:IsShown(), why .. " returns to the hub")
    equal(Hub.current, key, why .. " keeps the page")
    history(router, "home," .. key, 2)
  end
  for _, finish in ipairs({ "finish", "close", "back" }) do
    click(page.arrange)
    assert(S.placement and not w:IsShown(), "placement replaces the hub")
    click(S.layoutBar[finish]); back("placement " .. finish)
    assert(not S.placement)
  end
  click(page.arrange); sim:setCombat(true)
  assert(not S.placement and not w:IsShown(), "combat ends placement without opening the hub")
  sim:setCombat(false); sim:command("")
  back("reopening after combat")
  local sample, chooser
  for _, link in ipairs(page.guides) do
    click(link)
    assert(not w:IsShown(), "the guide replaces the hub")
    if C.running then sample = sample or link else chooser = chooser or link; click(O.win.close) end
    if not C.running then back("closing the guide") else click(C.win.close); back("closing the walkthrough") end
  end
  assert(sample and chooser, "both guide kinds were exercised")
  click(sample); C.win:Hide(); back("Escape")
  click(sample); click(C.win.done)
  equal(Hub.current, "addons", "Guides shows the guide in the hub")
  history(router, "home," .. key .. ",addons", 3)
  assert(router:Back()); equal(Hub.current, key, "Back reaches the launching page")
  click(chooser); click(O.win.later)
  assert(not w:IsShown() and not O.win:IsShown(), "Back to game closes both")
  sim:command(""); history(router, "home", 1)
  assert(Hub.Open(key)); history(router, "home," .. key, 2)
  sim:assertHealthy()
end)

test(client .. " a reload from the hub reopens it on the same page once", function()
  local sim = setup()
  local Hub, reloads = sim.ns.Hub, 0
  sim.env.ReloadUI = function() reloads = reloads + 1 end
  assert(Hub.Reload()); equal(sim.ns.Core.db.hubReopen, nil, "a closed hub stays closed")
  Hub.Open("module-nearby")
  assert(Hub.Reload()); equal(reloads, 2)
  equal(sim.ns.Core.db.hubReopen, "module-nearby", "page kept for the reload")
  local again = new(client == "forever" and "retail" or client, { hubReopen = "module-nearby" }, function(s)
    if client == "forever" then s.env.GetBuildInfo = function() return "1.60.1", "1", "", 16001 end end
  end)
  assert(again.ns.Hub.win:IsShown(), "reopened after the reload")
  equal(again.ns.Hub.current, "module-nearby")
  equal(again.ns.Core.db.hubReopen, nil, "only once")
  sim:assertHealthy(); again:assertHealthy()
end)

test(client .. " a dialog refusing to leave keeps the hub and both histories unchanged", function()
  local sim = setup()
  local Hub, Kit = sim.ns.Hub, sim.ns.Kit
  local dirty = true
  local edit = Kit.Dialog(nil, { title = "Draft", width = 400, height = 300,
    beforeLeave = function() if dirty then return false, "Keep editing" end end })
  Kit.Windows.Show(edit)
  local ok, failure = Hub.Navigate("general")
  equal(ok, false, "the page did not open")
  equal(failure.message, "Keep editing", "the dialog explains the refusal")
  assert(edit:IsVisible() and not Hub.win:IsVisible(), "the draft is still open")
  equal(Kit.Windows.Active(), edit, "the dialog remains active")
  history(Hub.GetRouter(), "", 0)
  equal(Hub.current, nil, "no selection on a failed first visit")
  dirty = false
  assert(Hub.Navigate("general"))
  assert(Hub.win:IsVisible() and not edit:IsVisible(), "retry opens the requested page")
  history(Hub.GetRouter(), "general", 1)
  sim:assertHealthy()
end)

test(client .. " hub passes explicit snapshot restoration through to the page router", function()
  local sim = setup()
  local H = sim.ns.Hub
  local draft = "initial"
  H.RegisterRoute("notes", { frame = function(to)
    draft = to.state.note
    return H.home
  end, capture = function() return { note = draft } end })
  local saved = { name = "notes", state = { note = "initial" } }
  assert(H.Navigate(saved))
  draft = "edited"
  assert(H.Navigate(saved, { restoreState = true }))
  equal(draft, "initial", "explicit restoration wins over a fresh capture")
  assert(H.Back())
  equal(draft, "edited", "Back still restores the departing draft")
  sim:assertHealthy()
end)

test(client .. " a blocked return preserves the old visit and a redirect leaves no pending page", function()
  local sim = setup()
  local H, K = sim.ns.Hub, sim.ns.Kit
  assert(H.Open("general")); assert(H.Navigate("profiles"))
  H.win:Hide()
  local visit = H.visit
  local edit = K.Dialog(nil, { title = "Draft" })
  local other = K.Dialog(nil, { title = "Details" })
  K.Windows.Show(edit)
  local cancel = K.Windows.router:BeforeEach(function(to)
    if to.name == K.Windows.entries[H.win].route then return K.Windows.entries[other].route end
  end)
  local ok, failure = H.Navigate("addons")
  assert(not ok and failure.code == "blocked" and other:IsVisible())
  equal(H.visit, visit, "return was not committed")
  equal(H.current, "profiles", "selection did not change")
  history(H.GetRouter(), "general,profiles", 2)
  cancel()
  assert(H.Navigate("tools"))
  history(H.GetRouter(), "tools", 1)
  equal(H.current, "tools", "a later request only mounts the new page")
  sim:assertHealthy()
end)

test(client .. " registered components receive params and guards protect visible state", function()
  local sim = setup()
  local Hub, frame, dirty, builds = sim.ns.Hub, nil, false, 0
  Hub.RegisterRoute("example.detail", { label = "Example detail", frame = function(to)
    if not frame then
      frame = sim.ns.Kit.Dialog(nil, { title = "DETAIL", width = 400, height = 300 })
      builds = builds + 1
    end
    frame.selected = to.params.id
    return frame
  end, beforeLeave = function() if dirty then return false, "Save the draft" end end })
  Hub.RegisterRoute("old.detail", { redirect = { name = "example.detail", params = { id = 7 } } })
  Hub.RegisterRoute("unavailable", { frame = function() return nil end })
  equal(builds, 0, "registration does not construct the component")
  assert(Hub.Open("home")); assert(Hub.Navigate("old.detail"))
  equal(frame.selected, 7, "redirect passes params to lazy component")
  assert(Hub.Navigate({ name = "example.detail", params = { id = 8 }, state = { tab = "notes" } }))
  equal(builds, 1, "component reused")
  assert(Hub.Back()); equal(frame.selected, 7, "Back restores params on the same component")
  local router = Hub.GetRouter()
  local ok, err = Hub.Navigate("unavailable")
  equal(ok, false, "missing component rejected"); equal(err.code, "blocked", "reason")
  assert(frame:IsVisible(), "missing component preserves existing view")
  dirty = true
  ok, err = Hub.Back()
  equal(ok, false, "unsaved draft blocks Back"); equal(err.message, "Save the draft", "reason returned")
  click(nav(Hub.win, "general"))
  equal(Hub.current, "example.detail", "sidebar cannot bypass the guard")
  assert(Hub.win.sub:GetText():find("EXAMPLE DETAIL", 1, true), "custom label in header")
  history(router, "home,example.detail,example.detail", 2)
  Hub.win:Hide(); assert(Hub.Open())
  equal(frame.selected, 7, "a page that refuses to leave reopens with its draft")
  history(router, "home,example.detail,example.detail", 2)
  dirty = false
  assert(Hub.Forward())
  local location = router:Current()
  local child = sim.ns.Kit.CopyBox(nil, { title = "Edit detail" })
  child:Open(); assert(not Hub.win:IsShown(), "child dialog temporarily replaces the host")
  child:Hide()
  assert(Hub.win:IsShown() and frame:IsVisible(), "child dialog returns to the host")
  equal(frame.selected, 8, "child return restores the same detail")
  equal(router:Current().state.tab, "notes", "child return preserves per-visit state")
  history(router, "home,example.detail,example.detail", 3)
  Hub.win:Hide(); assert(Hub.Navigate(location))
  assert(frame:IsVisible() and Hub.win:IsShown(), "Navigate opens a closed hub on the requested page")
  history(router, "example.detail", 1)
  equal(router:Current().state.tab, "notes", "explicit state is kept")
  Hub.win:Hide(); assert(Hub.Redirect(location))
  assert(frame:IsVisible(), "Redirect also opens a closed hub")
  assert(Hub.Navigate("home"))
  equal(frame:GetParent(), sim.env.UIParent, "leaving returns the borrowed component")
  assert(frame.close:IsShown(), "close button returned")
  sim:assertHealthy()
end)

test(client .. " config and macro histories stay independent and drafts survive reopening", function()
  local sim = setup()
  local Hub, Win = sim.ns.Hub, sim.ns.Macros.Window
  Hub.Open("home"); Hub.Open("macros-settings")
  click(sim.ns.Options.byKey["macros-settings"].openTool)
  local w = Win.win
  Win.SetTab("general"); Win.SetTab("build")
  local panel = sim.ns.Macros.BuildPanel.frame
  panel.name:SetText("Unsaved")
  panel.code:SetPlainText("/say draft")
  click(w.routeBack)
  equal(Win.tab, "general", "tool Back returns within macros")
  equal(Hub.current, "macros-settings", "tool navigation leaves config history alone")
  click(w.routeForward)
  equal(panel.code:GetPlainText(), "/say draft", "tool Forward restores editor draft")
  Hub.Open(); click(Hub.win.back)
  equal(Hub.current, "home", "config Back traverses only configuration")
  equal(Win.tab, "build", "config Back does not navigate the hidden editor")
  click(Hub.win.forward); click(sim.ns.Options.byKey["macros-settings"].openTool)
  equal(panel.code:GetPlainText(), "/say draft", "reopening preserves the draft")
  equal(w:GetParent(), sim.env.UIParent, "editor is never borrowed")
  assert(w.close:IsVisible() and w.routeBack:IsVisible(), "tool owns close and history controls")
  equal(next(sim.macros), nil, "navigation never saves the draft")
  sim:assertHealthy()
end)

test(client .. " failed navigation keeps a closed hub closed and legacy labels still resolve", function()
  local sim = setup()
  local Hub = sim.ns.Hub
  local router = Hub.GetRouter()
  local stop = router:BeforeEach(function() return false, "Not yet" end)
  local ok = Hub.Navigate("macros")
  equal(ok, false, "initial navigation blocked")
  assert(not Hub.win:IsShown(), "blocked navigation does not show an empty window")
  history(router, "", 0)
  stop()
  assert(Hub.Open("Target behavior"))
  equal(Hub.current, "behavior", "page labels still resolve")
  local err
  ok, err = Hub.Navigate("missing")
  equal(ok, false, "strict API rejects unknown routes"); equal(err.code, "unknown_route", "unknown route reason")
  equal(Hub.current, "behavior", "unknown route does not change selection")
  assert(Hub.Open("removed saved page"))
  equal(Hub.current, "home", "legacy unknown section falls back home")
  sim:assertHealthy()
end)

test(client .. " reselecting a guide chapter preserves feature and hub history", function()
  local sim = setup()
  local Hub, guide = sim.ns.Hub, sim.ns.Onboarding
  assert(Hub.Open("home")); assert(Hub.Open("checklist"))
  assert(guide.Go("macros")); assert(guide.Go("bounties"))
  click(Hub.win.back)
  local router = guide.GetRouter()
  local entries, cursor = router:History()
  for _ = 1, 3 do
    assert(guide.Go("macros"))
    local after, index = router:History()
    equal(#after, #entries, "selected chapter does not add visits")
    equal(index, cursor, "selected chapter keeps history position")
    assert(Hub.win.forward:IsEnabled(), "hub can still advance within guide")
  end
  click(Hub.win.forward)
  equal(guide.Current().key, "bounties", "Forward reaches the next chapter")
  history(Hub.GetRouter(), "home,addons", 2)
  sim:assertHealthy()
end)

test(client .. " closing the hub also clears the guide chapters from its history", function()
  local sim = setup()
  local Hub, guide = sim.ns.Hub, sim.ns.Onboarding
  assert(Hub.Open("home")); assert(Hub.Open("addons"))
  assert(guide.Go("macros")); assert(guide.Go("bounties"))
  assert(Hub.win.back:IsEnabled())
  Hub.win:Hide(); assert(Hub.Open("addons"))
  equal(guide.Current().key, "bounties", "the guide reopens at its chapter")
  history(guide.GetRouter(), "bounties", 1)
  history(Hub.GetRouter(), "addons", 1)
  assert(not Hub.win.back:IsEnabled(), "a new visit has no Back")
  assert(guide.Go("macros")); click(Hub.win.back)
  equal(guide.Current().key, "bounties", "Back stays within this visit")
  sim:assertHealthy()
end)

test(client .. " addon settings participate in hub history and guards", function()
  local sim = setup()
  local Hub, bg = sim.ns.Hub, sim.ns.Options.featurePages.battlegrounds
  Hub.Open("home"); Hub.Open("battlegrounds-settings")
  bg.scroll:SetVerticalScroll(60)
  Hub.Open("macros-settings")
  assert(Hub.win.back:IsEnabled())
  click(Hub.win.back)
  equal(Hub.current, "battlegrounds-settings")
  equal(bg.scroll:GetVerticalScroll(), 60, "Back restores page scroll")
  for _, box in ipairs(sim.ns.Options.featureBoxes) do
    if box.page == bg then assert(box:IsVisible(), "Back keeps every feature control available") end
  end
  local router = Hub.GetRouter()
  local stop = router:BeforeEach(function() return false end)
  Hub.Navigate("nearby")
  equal(Hub.current, "battlegrounds-settings", "blocked navigation retains selection")
  stop(); click(Hub.win.forward)
  equal(Hub.current, "macros-settings", "Forward restores addon page")
  sim:assertHealthy()
end)
end
