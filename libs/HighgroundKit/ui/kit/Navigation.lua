local _, ns = ...
local Kit = ns.Kit

-- Hub and embedded tools share history labels and sizing. Header layout
-- reserves the controls' current widths, including translated labels.
function Kit.HistoryButtons(parent, goBack, goForward)
  local function Button(key, minimum, onClick)
    local button = Kit.Button(parent, ns.Locale:Get(key), minimum, ns.Theme.Size("control"), { onClick = onClick })
    return ns.Localization.Bind(button, key)
  end
  local back = Button("highground.coachview.back.b52b36", 80, goBack)
  local forward = Button("highground.routes.forward.ba4e72", 100, goForward)
  local function Fit()
    Kit.FitButton(back, 80, 16)
    Kit.FitButton(forward, 100, 16)
  end
  Fit()
  Kit.OnLocale(parent, Fit)
  ns.Core.OnFontScaleChange(Fit, true)
  ns.Theme.OnChange(Fit)
  return back, forward
end

-- A feature exposes its page router through the frame it lends to a host.
-- Header navigation remains separate from feature actions and slot counts.
function Kit.AttachNavigation(frame, router)
  if frame.navigation == router then return end
  assert(not frame.navigation, "A window already has a page router")
  frame.navigation = router
  local back, forward = Kit.HistoryButtons(frame.header, function() router:Back() end, function() router:Forward() end)
  frame.routeBack, frame.routeForward = back, forward
  Kit.Tooltip(back, function() return { ns.Locale:Get("highground.coachview.back.b52b36"), ns.Locale:Get("shared.navigation.return_to_the_previous_page_in_this.b94a62") } end)
  Kit.Tooltip(forward, function() return { ns.Locale:Get("highground.routes.forward.ba4e72"), ns.Locale:Get("shared.navigation.revisit_the_next_page_in_this_tool.f715d9") } end)
  frame.header:SetNavigation({ back, forward })
  local function Refresh()
    back:SetEnabled(router:CanGo(-1)); forward:SetEnabled(router:CanGo(1))
    if ns.Hub and ns.Hub.UpdateHistory then ns.Hub.UpdateHistory() end
  end
  router:On("history", Refresh)
  Refresh()
end
