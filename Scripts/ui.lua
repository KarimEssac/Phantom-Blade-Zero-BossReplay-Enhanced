-- Small on-screen status line (top-left) built from plain UMG widgets, using the game's font.
local M = {}

local Find = require('find')
local function valid(o) return o ~= nil and o:IsValid() end
local function cls(path) local c = StaticFindObject(path); assert(valid(c), 'Missing class ' .. path); return c end

local st = { addr = nil, textAddr = nil, hideAt = nil }

local fontAddr
local function findFont()
  local f = fontAddr and Find.get('Font', fontAddr)
  if f then return f end
  local best, bestScore = nil, -1
  for _, f in ipairs(FindAllOf('Font') or {}) do
    local n = f:GetFullName()
    if not n:find('Default__', 1, true) and n:find('/Game/', 1, true) then
      local l = n:lower(); local s = 1
      if l:find('regular') then s = s + 2 end
      if l:find('ui/fonts', 1, true) then s = s + 1 end
      if s > bestScore then best, bestScore = f, s end
    end
  end
  if best then fontAddr = Find.keep(best) end
  return best
end

-- Our widgets are found again by their remembered path (find.lua), never by searching every
-- widget of the game.
local live = Find.get

local function ensure(pc)
  local w = live('UserWidget', st.addr)
  local tb = live('TextBlock', st.textAddr)
  if w and tb then return w, tb end
  local WBL = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary')
  w = WBL:Create(pc, cls('/Script/UMG.UserWidget'), pc)
  local tree = w.WidgetTree
  if not valid(tree) then
    tree = StaticConstructObject(cls('/Script/UMG.WidgetTree'), w, FName('WidgetTree'), 0, 0, false, false, nil)
    w.WidgetTree = tree
  end
  local canvas = StaticConstructObject(cls('/Script/UMG.CanvasPanel'), tree, FName('None'), 0, 0, false, false, nil)
  local border = StaticConstructObject(cls('/Script/UMG.Border'), tree, FName('None'), 0, 0, false, false, nil)
  tb = StaticConstructObject(cls('/Script/UMG.TextBlock'), tree, FName('None'), 0, 0, false, false, nil)
  tree.RootWidget = canvas
  border:SetBrushColor({ R = 0, G = 0, B = 0, A = 0.6 })
  border:SetPadding({ Left = 24, Top = 10, Right = 24, Bottom = 10 })
  local slot = canvas:AddChildToCanvas(border)
  pcall(function() slot:SetAutoSize(true); slot:SetPosition({ X = 80, Y = 80 }) end)
  border:SetContent(tb)
  pcall(function()
    local font = tb.Font
    local fo = findFont(); if fo then font.FontObject = fo end
    font.Size = 22
    tb:SetFont(font)
  end)
  w:AddToViewport(900)
  w:SetVisibility(3) -- HitTestInvisible: never steals input
  st.addr, st.textAddr = Find.keep(w), Find.keep(tb)
  return w, tb
end

function M.show(pc, text, seconds)
  local ok, w, tb = pcall(ensure, pc)
  if not ok or not tb then return end
  tb:SetText(FText(text))
  w:SetVisibility(3)
  st.hideAt = os.clock() + (seconds or 5)
end

-- Is a toast on screen? / take it off now.
function M.visible() return st.hideAt ~= nil end
function M.hide() if st.hideAt then st.hideAt = os.clock() end end

function M.tick()
  if st.hideAt and os.clock() >= st.hideAt then
    st.hideAt = nil
    local w = live('UserWidget', st.addr)
    if w then w:SetVisibility(1) end
  end
end

----------------------------------------------------------------------------- boss preview
local pv = { addr = nil, img = nil, title = nil, sub = nil, key = nil }

local function makeText(tree, size)
  local tb = StaticConstructObject(cls('/Script/UMG.TextBlock'), tree, FName('None'), 0, 0, false, false, nil)
  pcall(function()
    local font = tb.Font
    local fo = findFont(); if fo then font.FontObject = fo end
    font.Size = size
    tb:SetFont(font)
  end)
  return tb
end

-- A separate, non-interactive panel so combat hints never replace the
-- timer, introductory toast or skip prompt. Keep only its address across ticks.
local lessonAddr, lessonLines
function M.lesson(pc, lines, flashes)
  if not lessonAddr and not lines then return end
  if lines and lines == lessonLines then return end
  local old = live('UserWidget', lessonAddr)
  lessonAddr, lessonLines = nil, nil
  if old then old:RemoveFromParent() end
  if not (pc and lines) then return end
  local w = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary'):Create(pc, cls('/Script/UMG.UserWidget'), pc)
  local tree = w.WidgetTree
  if not valid(tree) then
    tree = StaticConstructObject(cls('/Script/UMG.WidgetTree'), w, FName('WidgetTree'), 0, 0, false, false, nil)
    w.WidgetTree = tree
  end
  local function widget(name)
    return StaticConstructObject(cls('/Script/UMG.' .. name), tree, FName('None'), 0, 0, false, false, nil)
  end
  local canvas, border, box = widget('CanvasPanel'), widget('Border'), widget('VerticalBox')
  tree.RootWidget = canvas
  local slot = canvas:AddChildToCanvas(border)
  slot:SetAnchors({ Minimum = { X = 1, Y = 0.15 }, Maximum = { X = 1, Y = 0.15 } })
  slot:SetAlignment({ X = 1, Y = 0 })
  slot:SetPosition({ X = -48, Y = 0 })
  slot:SetAutoSize(true)
  border:SetBrushColor({ R = 0, G = 0, B = 0, A = 0.52 })
  border:SetPadding({ Left = 16, Top = 10, Right = 16, Bottom = 10 })
  border:SetContent(box)
  for i, line in ipairs(lines) do
    local tb = makeText(tree, 18)
    tb:SetText(FText(line))
    if flashes then
      local color = i == 1 and { R = 0.38, G = 0.72, B = 1, A = 1 } or { R = 1, G = 0.32, B = 0.30, A = 1 }
      tb:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 })
    end
    box:AddChildToVerticalBox(tb)
  end
  w:SetVisibility(3)
  w:AddToViewport(840)
  lessonAddr, lessonLines = Find.keep(w), lines
end

local function ensurePreview(pc)
  local w = live('UserWidget', pv.addr)
  if w and live('Image', pv.img) and live('TextBlock', pv.title) and live('TextBlock', pv.sub) then return w end
  local WBL = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary')
  w = WBL:Create(pc, cls('/Script/UMG.UserWidget'), pc)
  local tree = w.WidgetTree
  if not valid(tree) then
    tree = StaticConstructObject(cls('/Script/UMG.WidgetTree'), w, FName('WidgetTree'), 0, 0, false, false, nil)
    w.WidgetTree = tree
  end
  local canvas = StaticConstructObject(cls('/Script/UMG.CanvasPanel'), tree, FName('None'), 0, 0, false, false, nil)
  local border = StaticConstructObject(cls('/Script/UMG.Border'), tree, FName('None'), 0, 0, false, false, nil)
  local vbox   = StaticConstructObject(cls('/Script/UMG.VerticalBox'), tree, FName('None'), 0, 0, false, false, nil)
  local size   = StaticConstructObject(cls('/Script/UMG.SizeBox'), tree, FName('None'), 0, 0, false, false, nil)
  local scale  = StaticConstructObject(cls('/Script/UMG.ScaleBox'), tree, FName('None'), 0, 0, false, false, nil)
  local img    = StaticConstructObject(cls('/Script/UMG.Image'), tree, FName('None'), 0, 0, false, false, nil)
  local title, sub = makeText(tree, 26), makeText(tree, 18)
  tree.RootWidget = canvas
  border:SetBrushColor({ R = 0, G = 0, B = 0, A = 0.55 })
  border:SetPadding({ Left = 18, Top = 14, Right = 18, Bottom = 14 })
  local slot = canvas:AddChildToCanvas(border)
  pcall(function() slot:SetAutoSize(true); slot:SetPosition({ X = 90, Y = 110 }) end)
  border:SetContent(vbox)
  size:SetWidthOverride(420); size:SetHeightOverride(520)
  pcall(function() scale:SetStretch(2) end) -- ScaleToFit
  scale:SetContent(img)
  size:SetContent(scale)
  vbox:AddChildToVerticalBox(size)
  vbox:AddChildToVerticalBox(title)
  vbox:AddChildToVerticalBox(sub)
  pcall(function() sub:SetColorAndOpacity({ SpecifiedColor = { R = 0.8, G = 0.72, B = 0.55, A = 1 }, ColorUseRule = 0 }) end)
  w:AddToViewport(800)
  w:SetVisibility(3)
  pv.addr, pv.img, pv.title, pv.sub = Find.keep(w), Find.keep(img), Find.keep(title), Find.keep(sub)
  return w
end

-- tex: soft texture reference (from the codex row) or nil
function M.preview(pc, key, tex, title, subtitle)
  local ok, w = pcall(ensurePreview, pc)
  if not ok or not w then return end
  w:SetVisibility(3)
  if pv.key == key then return end
  pv.key = key
  local img = live('Image', pv.img)
  if img then
    if tex then
      img:SetVisibility(3)
      pcall(function() img:SetBrushFromSoftTexture(tex, true) end)
    else img:SetVisibility(2) end
  end
  local t = live('TextBlock', pv.title); if t then t:SetText(FText(title or '')) end
  local s = live('TextBlock', pv.sub); if s then s:SetText(FText(subtitle or '')) end
end

function M.hidePreview()
  pv.key = nil
  local w = live('UserWidget', pv.addr)
  if w then w:SetVisibility(1) end
end

----------------------------------------------------------------------------- blackout
-- Full-screen black overlay used during travel. Widgets die with the world on a level load,
-- so "on" re-creates it when needed; "off" is free when it is already off.
local bo = { addr = nil, on = false }

local function ensureBlackout(pc)
  local w = live('UserWidget', bo.addr)
  if w then return w end
  local WBL = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary')
  w = WBL:Create(pc, cls('/Script/UMG.UserWidget'), pc)
  local tree = w.WidgetTree
  if not valid(tree) then
    tree = StaticConstructObject(cls('/Script/UMG.WidgetTree'), w, FName('WidgetTree'), 0, 0, false, false, nil)
    w.WidgetTree = tree
  end
  local canvas = StaticConstructObject(cls('/Script/UMG.CanvasPanel'), tree, FName('None'), 0, 0, false, false, nil)
  local img = StaticConstructObject(cls('/Script/UMG.Image'), tree, FName('None'), 0, 0, false, false, nil)
  tree.RootWidget = canvas
  img:SetColorAndOpacity({ R = 0, G = 0, B = 0, A = 1 })
  local slot = canvas:AddChildToCanvas(img)
  pcall(function()
    slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
    slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
  end)
  w:AddToViewport(5000)
  bo.addr = Find.keep(w)
  return w
end

function M.blackout(pc, on)
  if not on then
    if not bo.on then return end
    bo.on = false
    local w = live('UserWidget', bo.addr)
    if w then w:SetVisibility(1) end
    return
  end
  local ok, w = pcall(ensureBlackout, pc)
  if ok and w then
    w:SetVisibility(3) -- HitTestInvisible: never takes input
    bo.on = true
  end
end

----------------------------------------------------------------------------- fight timer
-- Top-centre clock. Updated several times a second, so the widget is kept (it lives in the
-- viewport, which holds it) and dropped on every level load (M.reset).
local tm = { w = nil, tb = nil, text = nil }

local function ensureTimer(pc)
  if valid(tm.w) and valid(tm.tb) then return tm.w, tm.tb end
  local WBL = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary')
  local w = WBL:Create(pc, cls('/Script/UMG.UserWidget'), pc)
  local tree = w.WidgetTree
  if not valid(tree) then
    tree = StaticConstructObject(cls('/Script/UMG.WidgetTree'), w, FName('WidgetTree'), 0, 0, false, false, nil)
    w.WidgetTree = tree
  end
  local canvas = StaticConstructObject(cls('/Script/UMG.CanvasPanel'), tree, FName('None'), 0, 0, false, false, nil)
  local border = StaticConstructObject(cls('/Script/UMG.Border'), tree, FName('None'), 0, 0, false, false, nil)
  local tb = makeText(tree, 24)
  tree.RootWidget = canvas
  border:SetBrushColor({ R = 0, G = 0, B = 0, A = 0.45 })
  border:SetPadding({ Left = 18, Top = 6, Right = 18, Bottom = 6 })
  local slot = canvas:AddChildToCanvas(border)
  pcall(function()
    slot:SetAnchors({ Minimum = { X = 0.5, Y = 0 }, Maximum = { X = 0.5, Y = 0 } })
    slot:SetAlignment({ X = 0.5, Y = 0 })
    slot:SetAutoSize(true)
    slot:SetPosition({ X = 0, Y = 24 })
  end)
  border:SetContent(tb)
  pcall(function() tb:SetColorAndOpacity({ SpecifiedColor = { R = 0.95, G = 0.88, B = 0.7, A = 1 }, ColorUseRule = 0 }) end)
  w:AddToViewport(850)
  w:SetVisibility(3)
  tm.w, tm.tb, tm.text = w, tb, nil
  return w, tb
end

-- text = nil hides the timer.
function M.timer(pc, text)
  if not text then
    if valid(tm.w) then pcall(function() tm.w:SetVisibility(1) end) end
    tm.text = nil
    return
  end
  local ok, w, tb = pcall(ensureTimer, pc)
  if not ok or not tb then return end
  if tm.text ~= text then pcall(function() tb:SetText(FText(text)) end); tm.text = text end
  pcall(function() w:SetVisibility(3) end)
end

-- Xue's shared gauge must outlive each individual pawn. Use the same
-- viewport and font as the fight timer, with a separate lifetime below it.
local xue
local function makeXueBar(pc, name, basic)
  local w = cls('/Script/UMG.Default__WidgetBlueprintLibrary'):Create(pc, cls('/Script/UMG.UserWidget'), pc)
  local tree = w.WidgetTree
  if not valid(tree) then
    tree = StaticConstructObject(cls('/Script/UMG.WidgetTree'), w, FName('WidgetTree'), 0, 0, false, false, nil)
    w.WidgetTree = tree
  end
  local function widget(kind)
    return StaticConstructObject(cls('/Script/UMG.' .. kind), tree, FName('None'), 0, 0, false, false, nil)
  end
  local canvas = widget('CanvasPanel')
  tree.RootWidget = canvas
  local function place(child, x, y, width, height)
    local slot = canvas:AddChildToCanvas(child)
    slot:SetAnchors({Minimum={X=0.5,Y=0},Maximum={X=0.5,Y=0}})
    slot:SetOffsets({Left=x,Top=y,Right=width,Bottom=height})
    return slot
  end
  if not basic then
    local bp = cls('/Game/PBZContent/UI/Hud/WB_BossHPBar.WB_BossHPBar_C')
    local bar = cls('/Script/UMG.Default__WidgetBlueprintLibrary'):Create(pc, bp, pc)
    -- The sequence API accepts an explicit name and both percentages
    -- without binding the widget to the lifetime of a single character.
    place(bar,-400,78,800,99)
    bar:SetVisibility(3)
    w:SetVisibility(3)
    w:AddToViewport(830)
    return {w=w,bar=bar}
  end
  local function strip(x,y,width,height,color)
    local image = widget('Image')
    image:SetColorAndOpacity(color)
    return place(image,x,y,width,height)
  end
  local dark = {R=0.018,G=0.01,B=0.009,A=0.92}
  local edge = {R=0.53,G=0.37,B=0.19,A=0.95}
  local label = makeText(tree,21)
  label:SetText(FText(name))
  pcall(function()
    label:SetColorAndOpacity({SpecifiedColor={R=1,G=0.93,B=0.79,A=1},ColorUseRule=0})
    label:SetShadowOffset({X=1,Y=2})
    label:SetShadowColorAndOpacity({R=0,G=0,B=0,A=1})
  end)
  local slot = place(label,0,80,0,0)
  slot:SetAlignment({X=0.5,Y=0})
  slot:SetAutoSize(true)
  strip(-342,115,684,16,edge)
  strip(-341,116,682,14,dark)
  local hp = strip(-340,117,680,12,{R=0.58,G=0.037,B=0.025,A=1})
  strip(-341,134,682,7,dark)
  local posture = strip(-340,135,680,5,{R=0.98,G=0.65,B=0.23,A=1})
  w:SetVisibility(3)
  w:AddToViewport(830)
  return {w=w,hp=hp,posture=posture}
end

function M.xueBar(pc, name, fraction, posture)
  if not pc then
    local old = xue
    xue = nil
    if old and valid(old.w) then old.w:RemoveFromParent() end
    return
  end
  if not xue or not valid(xue.w) or not xue.w:IsInViewport() then
    local ok, view = pcall(makeXueBar, pc, name)
    xue = ok and view or makeXueBar(pc, name, true)
  end
  if xue.bar then
    local ok = pcall(function()
      if not xue.named then
        xue.bar:ForSeq_SetNameText(FText(name))
        xue.named = true
      end
      xue.bar:ForSeq_UpdateHealth(fraction)
      xue.bar:ForSeq_UpdateShachi(posture)
      assert(xue.bar:IsVisible() and xue.bar.hpbar:IsVisible())
    end)
    if ok then return end
    xue.w:RemoveFromParent()
    xue = makeXueBar(pc, name, true)
  end
  xue.hp:SetOffsets({Left=-340,Top=117,Right=680*fraction,Bottom=12})
  xue.posture:SetOffsets({Left=-340,Top=135,Right=680*posture,Bottom=5})
end

function M.reset()
  xue = nil
  lessonAddr, lessonLines = nil, nil
  tm.w, tm.tb, tm.text = nil, nil, nil
  st.addr, st.textAddr, st.hideAt = nil, nil, nil
  pv.addr, pv.img, pv.title, pv.sub, pv.key = nil, nil, nil, nil, nil
  bo.addr = nil -- the widget died with the old world; "on" state is kept so it is re-created
end

return M
