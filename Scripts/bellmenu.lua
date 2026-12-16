-- Adds a "Replay a boss" entry to the game's own bell menu (W_BellMenu_C) and shows the
-- region / boss lists with the same W_DialogueButton_C buttons the bell menu uses.
local M = {}

local Find = require('find')
local function valid(o) return o ~= nil and o:IsValid() end
local live = Find.get -- our buttons and the menu are found again by their remembered path
local BELL_CLASS = '/Game/PBZContent/UI/InGame/Bell/W_BellMenu.W_BellMenu_C'

-- Original bell buttons, in the order BellMenu.js registers them in its button group.
local ORIGINAL = { 'TeleportBtn_BrokenBell', 'TeleportBtn', 'ItemUpgradeButton', 'ShopButton',
  'AbilityCultivation', 'ManualSave', 'JhsyButton', 'CloseBtn' }

local function newState()
  return {
    candidates = {}, wasActive = false,
    listAddrs = {},           -- buttons of the current list page
    actions = {},             -- button address -> function
    entryOf = {},
    mode = 'main', page = 1, regionPage = 1, recPage = 1,
  }
end
local S = newState()

M.labels = nil       -- set by main: { entry=, back=, prev=, next= }
M.catalogue = nil    -- function() -> { regions = {...} }
M.bossEntries = nil  -- function(region) -> list of menu entries
M.onFocus = nil      -- function(entry or nil): boss preview
M.onPick = nil       -- function(startRow, bellMenu)
M.difficultyItem = nil -- function() -> { text=, fn= }: first button of the region list
M.rushItem = nil       -- function(region or nil) -> { text=, fn(bellMenu) } or nil: boss rush entry
M.optionItems = nil    -- function(section) -> list of toggles or submenu entries
M.challengeItems = nil -- function() -> { {text=, fn(bellMenu)} }: daily challenge, random boss, rush
M.recordItems = nil    -- function() -> { {text=, fn(bellMenu)} }: best times, fastest first
M.onOpen = nil       -- function(): the bell menu just opened (labels are refreshed here)
M.busy = nil         -- function() -> true while a replay runs (no menu search then)
M.context = nil      -- function() -> the local player controller

local function bellMenu() return live('W_BellMenu_C', S.menuAddr) end

local function rememberMenu(menu)
  if valid(menu) and not menu:GetFullName():find('Default__', 1, true) then
    S.candidates[Find.keep(menu)] = true
    S.checkAt = nil
  end
end

local watching = pcall(function()
  NotifyOnNewObject(BELL_CLASS, function(menu) pcall(rememberMenu, menu) end)
end)

function M.reset() S = newState() end

local function isActive(menu)
  if not menu then return false end
  local ok, active = pcall(function() return menu:IsActivated() end)
  return ok and active
end

local function activeMenu()
  local t = os.clock()
  if not S.wasActive then
    if t < (S.checkAt or 0) then return end
    S.checkAt = t + 0.35
  end
  local known = bellMenu()
  if isActive(known) then return known end
  if S.menuAddr and not known then
    S.candidates[S.menuAddr] = nil
    S.menuAddr = nil
  end
  for addr in pairs(S.candidates) do
    if addr ~= S.menuAddr or not known then
      local menu = live(nil, addr)
      if not menu then S.candidates[addr] = nil
      elseif isActive(menu) then return menu end
    end
  end

  -- Seed menus that already exist after a load. Older loaders can fall back to the widget query.
  if (S.seeded and watching) or t < (S.searchAt or 0) then return end
  S.searchAt = t + 1
  local cls = Find.class(BELL_CLASS)
  local ctx = cls and M.context and M.context()
  if not valid(ctx) then return end
  S.seeded = true
  for _, menu in ipairs(Find.widgets(cls, ctx)) do
    rememberMenu(menu)
    if isActive(menu) then return menu end
  end
end

local function group(bm)
  local ok, g = pcall(function() return bm:GetButtonGroupByID(FName('BellMenu')) end)
  if ok and valid(g) then return g end
  return nil
end

local function setText(btn, text)
  local t = FText(text)
  pcall(function() btn:SetWidgetText({ ChoiceText = t, ChoiceIndex = 0, Last = false }) end)
  pcall(function() btn:UpdateButtonText(t) end)
end

local function copySlot(from, to)
  pcall(function()
    local s = from.Slot
    to.Slot:SetPadding(s.Padding)
    to.Slot:SetHorizontalAlignment(s.HorizontalAlignment)
    to.Slot:SetVerticalAlignment(s.VerticalAlignment)
  end)
end

local function newButton(bm, text)
  local pc = bm:GetOwningPlayer()
  local WBL = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary')
  local btn = WBL:Create(pc, bm.CloseBtn:GetClass(), pc)
  assert(valid(btn), 'button creation failed')
  setText(btn, text)
  return btn
end

-- Insert `btn` into MainBox just before the Close button.
local function insertBeforeClose(bm, btn)
  local box, close = bm.MainBox, bm.CloseBtn
  box:RemoveChild(close)
  box:AddChildToVerticalBox(btn)
  box:AddChildToVerticalBox(close)
  local ref = valid(bm.ManualSave) and bm.ManualSave or close
  copySlot(ref, btn)
  copySlot(ref, close)
end

-- Group order = on-screen order: the original buttons, with `extra` (our entry) before Close.
local function rebuildGroup(bm, extra)
  local g = group(bm); if not g then return end
  g:RemoveAll()
  for _, n in ipairs(ORIGINAL) do
    if n == 'CloseBtn' and extra then g:AddWidget(extra) end
    local w = bm[n]; if valid(w) then g:AddWidget(w) end
  end
end

-- Controller / keyboard navigation. The game's group navigation stops at a button the mod
-- inserted, so every shown button gets explicit Up / Down links in on-screen order (wrapping).
local NAV_UP, NAV_DOWN = 2, 3
local function hiddenVis(v) return v == 1 or v == 2 end -- Collapsed / Hidden

local function shownButtons(bm)
  local g = group(bm); if not g then return {} end
  local box = bm.MainBox
  local boxAddr = box:GetAddress()
  local list = {}
  local n = 0; pcall(function() n = g:GetButtonCount() end)
  for i = 0, n - 1 do
    local b; pcall(function() b = g:GetButtonBaseAtIndex(i) end)
    if valid(b) then
      local w, shown, idx = b, true, nil
      for _ = 1, 10 do
        local v; pcall(function() v = w:GetVisibility() end)
        if hiddenVis(v) then shown = false break end
        local par; pcall(function() par = w:GetParent() end)
        if not valid(par) then
          -- root of a user widget: continue from the user widget that owns its widget tree
          pcall(function() par = w:GetOuter():GetOuter() end)
          if not valid(par) or par:GetAddress() == w:GetAddress() then break end
          w = par
        elseif par:GetAddress() == boxAddr then
          pcall(function() idx = box:GetChildIndex(w) end)
          break
        else
          w = par
        end
      end
      if shown and idx then list[#list + 1] = { b = b, idx = idx } end
    end
  end
  table.sort(list, function(a, c) return a.idx < c.idx end)
  return list
end

local function navSignature(list)
  local t = {}
  for i, e in ipairs(list) do t[i] = tostring(e.b:GetAddress()) end
  return table.concat(t, ',')
end

-- The game's group puts its own (custom) rules back when it re-initialises the menu.
local RULE_EXPLICIT = 1
local function navIntact(list)
  for _, e in ipairs(list) do
    local ok, rule = pcall(function() return e.b.Navigation.Down.Rule end)
    if ok and rule ~= RULE_EXPLICIT then return false end
  end
  return true
end

local function applyNav(bm)
  local list = shownButtons(bm)
  for i, e in ipairs(list) do
    local up = list[i - 1] or list[#list]
    local dn = list[i + 1] or list[1]
    pcall(function() e.b:SetNavigationRuleExplicit(NAV_UP, up.b) end)
    pcall(function() e.b:SetNavigationRuleExplicit(NAV_DOWN, dn.b) end)
  end
  S.navSig, S.navAt = navSignature(list), os.clock()
  return #list
end

local function inject(bm)
  local entry = live('W_DialogueButton_C', S.entryAddr)
  if not entry or entry:GetParent() == nil or entry:GetParent():GetAddress() ~= bm.MainBox:GetAddress() then
    entry = newButton(bm, M.labels.entry)
    insertBeforeClose(bm, entry)
    S.entryAddr = Find.keep(entry)
  end
  setText(entry, M.labels.entry)
  entry:SetVisibility(0)
  rebuildGroup(bm, entry)
  applyNav(bm)
end

local function clearList(bm)
  for _, a in ipairs(S.listAddrs) do
    local b = live('W_DialogueButton_C', a)
    if b then pcall(function() b:RemoveFromParent() end) end
  end
  S.listAddrs, S.actions, S.entryOf, S.focused = {}, {}, {}, nil
  if S.previewOn and M.onFocus then S.previewOn = false; pcall(M.onFocus, nil) end
  if S.entryAddr then S.actions[S.entryAddr] = function() M.showRegions() end end
end

local function restoreMain(bm)
  clearList(bm)
  if S.hidden and bm then
    local box = bm.MainBox
    for i = 0, box:GetChildrenCount() - 1 do
      local ch = box:GetChildAt(i)
      for _, h in ipairs(S.hidden) do
        if valid(ch) and ch:GetAddress() == h.addr then pcall(function() ch:SetVisibility(h.vis) end) end
      end
    end
  end
  S.hidden = nil
  S.mode = 'main'
  if bm then
    local entry = live('W_DialogueButton_C', S.entryAddr)
    rebuildGroup(bm, entry)
    applyNav(bm)
    if entry then pcall(function() entry:SetFocus() end) end
  end
end

local function hideOriginals(bm)
  if S.hidden then return end
  S.hidden = {}
  local box = bm.MainBox
  for i = 0, box:GetChildrenCount() - 1 do
    local ch = box:GetChildAt(i)
    if valid(ch) then
      S.hidden[#S.hidden + 1] = { addr = ch:GetAddress(), vis = ch:GetVisibility() }
      ch:SetVisibility(1) -- Collapsed
    end
  end
end

-- items: { {text=, fn=} }; focusIndex: button to select (default the first)
local function showList(items, focusIndex)
  local bm = bellMenu(); if not bm then return end
  clearList(bm)
  hideOriginals(bm)
  local g = group(bm); if g then g:RemoveAll() end
  local first, want
  for i, it in ipairs(items) do
    local b = newButton(bm, it.text)
    insertBeforeClose(bm, b)
    b:SetVisibility(0)
    if g then g:AddWidget(b) end
    S.listAddrs[#S.listAddrs + 1] = Find.keep(b)
    S.actions[b:GetAddress()] = it.fn
    S.entryOf[b:GetAddress()] = it.entry
    first = first or b
    if i == focusIndex then want = b end
  end
  applyNav(bm)
  local f = want or first
  if f then pcall(function() f:SetFocus() end) end
end

-- Pages hold at most MAX_BUTTONS buttons (the bell menu has no room for more): the first page
-- makes room for its extra buttons (difficulty, challenges, options / boss rush).
local MAX_BUTTONS = 9
local function pageLayout(n, per, extraFirst)
  per = math.max(1, math.min(per, MAX_BUTTONS - 3))
  local first = math.max(1, math.min(per, MAX_BUTTONS - 2 - extraFirst))
  local pages = 1
  if n > first then pages = 1 + math.ceil((n - first) / per) end
  local function range(page)
    if page == 1 then return 1, math.min(n, first) end
    local a = first + (page - 2) * per + 1
    return a, math.min(n, a + per - 1)
  end
  return pages, range
end

function M.showRegions()
  S.mode = 'regions'
  local cat = M.catalogue()
  local list = {}
  for _, r in ipairs(cat.regions) do
    local n = #M.bossEntries(r)
    if n > 0 then list[#list + 1] = { r = r, n = n } end
  end
  local extra = (M.difficultyItem and 1 or 0) + (M.challengeItems and 1 or 0) + (M.optionItems and 1 or 0)
  local pages, range = pageLayout(#list, M.perPage or 6, extra)
  if S.regionPage > pages then S.regionPage = pages end
  local items = {}
  -- replay difficulty: pressing it switches to the next level and keeps the focus on it
  if S.regionPage == 1 and M.difficultyItem then
    local ok, d = pcall(M.difficultyItem)
    if ok and d then items[1] = { text = d.text, fn = function() pcall(d.fn); M.showRegions() end } end
    if M.challengeItems then items[#items + 1] = { text = M.labels.chal or 'Challenges', fn = function() M.showChallenges() end } end
    if M.optionItems then items[#items + 1] = { text = M.labels.opt or 'Options', fn = function() M.showOptions(1) end } end
  end
  local a, b = range(S.regionPage)
  for i = a, b do
    local e = list[i]
    items[#items + 1] = { text = string.format('%s  (%d)', e.r.name, e.n), fn = function() S.region = e.r; S.page = 1; M.showBosses() end }
  end
  if S.regionPage < pages then items[#items + 1] = { text = string.format(M.labels.next, S.regionPage + 1, pages), fn = function() S.regionPage = S.regionPage + 1; M.showRegions() end } end
  if S.regionPage > 1 then items[#items + 1] = { text = M.labels.prev, fn = function() S.regionPage = S.regionPage - 1; M.showRegions() end } end
  items[#items + 1] = { text = M.labels.back, fn = function() S.regionPage = 1; restoreMain(bellMenu()) end }
  showList(items)
end

function M.showBosses()
  S.mode = 'bosses'
  local r = S.region
  local list = M.bossEntries(r)
  local rush
  if M.rushItem then
    local okR, rr = pcall(M.rushItem, r)
    if okR and rr then rush = rr end
  end
  local pages, range = pageLayout(#list, M.perPage or 6, rush and 1 or 0)
  if S.page > pages then S.page = pages end
  local items = {}
  if S.page == 1 and rush then items[1] = { text = rush.text, fn = function() rush.fn(bellMenu()) end } end
  local a, b = range(S.page)
  for i = a, b do
    local e = list[i]
    local label = e.label
    if M.entryLabel then local ok, l = pcall(M.entryLabel, e); if ok and l then label = l end end
    items[#items + 1] = { text = label, entry = e, fn = function() M.onPick(e.start, bellMenu()) end }
  end
  if S.page < pages then items[#items + 1] = { text = string.format(M.labels.next, S.page + 1, pages), fn = function() S.page = S.page + 1; M.showBosses() end } end
  if S.page > 1 then items[#items + 1] = { text = M.labels.prev, fn = function() S.page = S.page - 1; M.showBosses() end } end
  items[#items + 1] = { text = M.labels.back, fn = function() M.showRegions() end }
  showList(items)
end

function M.showChallenges()
  S.mode = 'challenges'
  local items = {}
  local ok, list = pcall(M.challengeItems)
  for _, c in ipairs(ok and list or {}) do
    items[#items + 1] = { text = c.text, fn = function() c.fn(bellMenu()) end }
  end
  items[#items + 1] = { text = M.labels.back, fn = function() M.showRegions() end }
  showList(items)
end

function M.showRecords(page)
  S.mode = 'records'
  S.recPage = page or S.recPage or 1
  local ok, list = pcall(M.recordItems)
  list = ok and list or {}
  local pages, range = pageLayout(#list, M.perPage or 6, 0)
  if S.recPage > pages then S.recPage = pages end
  local items = {}
  local a, b = range(S.recPage)
  for i = a, b do
    local c = list[i]
    items[#items + 1] = { text = c.text, fn = function() c.fn(bellMenu()) end }
  end
  if S.recPage < pages then items[#items + 1] = { text = string.format(M.labels.next, S.recPage + 1, pages), fn = function() M.showRecords(S.recPage + 1) end } end
  if S.recPage > 1 then items[#items + 1] = { text = M.labels.prev, fn = function() M.showRecords(S.recPage - 1) end } end
  items[#items + 1] = { text = M.labels.back, fn = function() M.showChallenges() end }
  showList(items)
end

-- A paged list of items { text=, fn(bellMenu), entry= } with a Back button (back()). mode
-- 'arenas' shows the preview of the highlighted item's entry, like the boss list.
function M.showPaged(items, back, page, mode)
  S.mode = mode or 'paged'
  local pages, range = pageLayout(#items, M.perPage or 6, 0)
  page = math.max(1, math.min(page or 1, pages))
  local list = {}
  local a, b = range(page)
  for i = a, b do
    local it = items[i]
    if it then list[#list + 1] = { text = it.text, entry = it.entry, fn = function() it.fn(bellMenu()) end } end
  end
  if page < pages then list[#list + 1] = { text = string.format(M.labels.next, page + 1, pages), fn = function() M.showPaged(items, back, page + 1, mode) end } end
  if page > 1 then list[#list + 1] = { text = M.labels.prev, fn = function() M.showPaged(items, back, page - 1, mode) end } end
  list[#list + 1] = { text = M.labels.back, fn = back }
  showList(list)
end

-- Keep Back focused so a second press cannot accept the story risk by accident.
function M.confirmRisk(label, proceed)
  local back = S.mode == 'records' and M.showRecords or M.showBosses
  S.mode = 'confirm'
  showList({
    { text = M.labels.back, fn = back },
    { text = label, fn = function() proceed(bellMenu()) end },
  })
end

-- Stay on a toggle after changing it. Back returns focus to the submenu entry.
function M.showOptions(focusIndex, section, parentIndex)
  S.mode = 'options'
  local items = {}
  local ok, opts = pcall(M.optionItems, section)
  for i, o in ipairs(ok and opts or {}) do
    items[#items + 1] = { text = o.text, fn = function()
      if o.section then M.showOptions(1, o.section, i); return end
      pcall(o.fn)
      M.showOptions(i, section, parentIndex)
    end }
  end
  items[#items + 1] = { text = M.labels.back, fn = function()
    if section then M.showOptions(parentIndex) else M.showRegions() end
  end }
  showList(items, focusIndex)
end

-- Called from the CommonButtonBase:HandleButtonClicked hook (inside ProcessEvent): only record.
function M.onClicked(addr)
  if S.actions[addr] then S.pendingClick = addr; return true end
  return false
end

local function menuClosed()
  if S.previewOn then
    S.focused, S.previewOn = nil, false
    if M.onFocus then pcall(M.onFocus, nil) end
  end
  if not S.wasActive then return end
  S.wasActive = false
  if S.mode ~= 'main' then
    local menu = bellMenu()
    if menu then pcall(restoreMain, menu) end
  end
  S.mode = 'main'
end

function M.tick()
  -- Once the replay starts, stop resolving the closed bell widget on the game thread.
  if M.busy and M.busy() then
    S.pendingClick = nil
    menuClosed()
    return
  end
  -- run a recorded click outside of ProcessEvent
  if S.pendingClick then
    local fn = S.actions[S.pendingClick]; S.pendingClick = nil
    if fn then local ok, e = pcall(fn); if not ok then print('[BossReplay] menu error: ' .. tostring(e) .. '\n') end end
    if M.busy and M.busy() then menuClosed(); return end
  end
  local active = activeMenu()
  if not active then menuClosed(); return end
  -- preview: follow the highlighted boss button (each button's own state; the group's
  -- GetSelectedButtonBase can lock the game while nothing is selected yet)
  if (S.mode == 'bosses' or S.mode == 'arenas') and M.onFocus then
    local cur
    for _, a in ipairs(S.listAddrs) do
      if S.entryOf[a] then
        local b = live('W_DialogueButton_C', a)
        if b then
          local f = false
          pcall(function() f = b:GetSelected() end)
          if not f then pcall(function() f = b:HasKeyboardFocus() end) end
          if not f then pcall(function() f = b:IsHovered() end) end
          if f then cur = a break end
        end
      end
    end
    if cur and cur ~= S.focused then S.focused = cur; S.previewOn = true; pcall(M.onFocus, S.entryOf[cur]) end
  elseif S.previewOn then
    S.focused, S.previewOn = nil, false
    if M.onFocus then pcall(M.onFocus, nil) end
  end

  if not S.wasActive or active:GetAddress() ~= S.menuAddr then
    if active:GetAddress() ~= S.menuAddr then S.entryAddr, S.hidden, S.listAddrs = nil, nil, {} end
    S.menuAddr = Find.keep(active)
    S.mode = 'main'
    if M.onOpen then pcall(M.onOpen) end
    local ok, e = pcall(inject, active)
    if not ok then print('[BossReplay] inject failed: ' .. tostring(e) .. '\n') end
    S.actions = {}
    if S.entryAddr then S.actions[S.entryAddr] = function() M.showRegions() end end
  end
  S.wasActive = true
  if os.clock() - (S.navAt or 0) > 0.25 then
    S.navAt = os.clock()
    local ok, list = pcall(shownButtons, active)
    if ok and (navSignature(list) ~= S.navSig or not navIntact(list)) then pcall(applyNav, active) end
  end
end

return M
