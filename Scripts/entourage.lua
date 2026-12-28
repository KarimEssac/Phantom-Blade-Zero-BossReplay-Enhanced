-- Detached encounters that need ordinary enemies alongside the boss.
-- Keep only scalar handles across ticks. The helpers never become phases.
local Find = require('find')
local M = { xue = 'BP_Monster_XiaoXue', jade = 'BP_Monster_JadeMaskMan' }
local masks = { 'BP_Monster_GoldMaskMan', 'BP_Monster_IronMaskMan' }
local variants = { 'Fuhuai', 'BigKnife', 'Dart', 'Hoe', 'Molotov', 'RongZhuang', 'TwinHoe' }
local passive = 'GA_SummonPassive_XiaoXue_C'
local bars = '/Game/PBZContent/UI/Hud/WB_BossHPBar.WB_BossHPBar_C'
local share = 0.10 -- approximate share of the encounter lost to a full Xue body

function M.spot(a, i, count, ground)
  local angle = math.rad((a.yaw or 0) + (count == 2 and (i == 1 and -105 or 105) or i*360/count + 45))
  local r = count == 2 and 450 or 850
  local x, y = a.x + r*math.cos(angle), a.y + r*math.sin(angle)
  local z = ground(x, y, a.z)
  if not z or math.abs(z-a.z) > 350 then
    x, y = a.x + 250*math.cos(angle), a.y + 250*math.sin(angle)
    z = ground(x, y, a.z) or a.z
  end
  return { x=x, y=y, z=z, yaw=a.yaw }
end

function M.classRef(k, bosses, row)
  if row == masks[1] or row == masks[2] then return bosses.enemyClassRef(row) end
  local path = '/PBZCombatAsset/ActorData/Mobs/025_FemaleThug/' .. row .. '.' .. row .. '_C'
  return k:Conv_SoftClassPathToSoftClassRef(k:MakeSoftClassPath(path))
end

local function replacement(group)
  local used, choices = {}, {}
  for _, member in pairs(group) do used[member.row] = true end
  for _, suffix in ipairs(variants) do
    local row = 'BP_Monster_FemaleThug_' .. suffix .. '_ForXiaoXue'
    if not used[row] then choices[#choices+1] = row end
  end
  return choices[math.random(#choices)]
end

-- The summon ability is instanced per actor. Never dispatch to the story
-- instance or to the class default object. It assigns the green relay effect.
local function ability(f)
  local a = Find.get(passive, f.passive)
  if a then return a end
  for _, obj in ipairs(FindAllOf(passive) or {}) do
    local ok, owned = pcall(function()
      if obj:GetFullName():find('Default__',1,true) then return false end
      local owner = obj:GetAvatarActorFromActorInfo()
      return Find.valid(owner) and owner:GetAddress() == f.bossAddr
    end)
    if ok and owned then f.passive = Find.keep(obj); return obj end
  end
end

local function event(lib, boss, name, count)
  local tag = { TagName=FName('GameplayEvent.'..name) }
  lib:SendGameplayEventToActor(boss, tag, { EventTag=tag, Instigator=boss, Target=boss, EventMagnitude=count })
end

function M.stop(f, lib, boss)
  if f and f.row == M.xue and boss then pcall(event, lib, boss, 'DestroyAllSummons', 0) end
end

-- Native summoning handles the class weights, selection, effects, and cap.
-- If the passive is absent from the detached pawn, use its four slots and
-- seven dedicated variants through the replay's ordinary AI spawners.
function M.update(f, boss, lib, t, group, spawn, prepare, remove, health, dead, log)
  local jade = f.row == M.jade
  local cap = jade and 2 or 4
  if not jade and not f.fallback then
    local a = f.passive and Find.get(passive, f.passive)
    if t >= (f.summonAt or 0) then
      f.summonAt = t + 2
      a = a or ability(f)
      local ok, err = pcall(event, lib, boss, 'SelfSummon', cap)
      if not ok then log('Xue summon: ' .. tostring(err)) end
    end
    local selected = a and a.SelectedActor
    if Find.valid(selected) then
      f.native = true
      local h = health(selected)
      if h and h.health then
        local addr = selected:GetAddress()
        if f.selected == addr then f.relay = math.max(0, f.selectedHp-h.health) end
        f.selected, f.selectedHp = addr, h.health
      end
    end
    if f.native or t - f.wokeAt < 5 then return end
    f.fallback = true
    log('Xue: using detached summons')
  end
  f.slots = f.slots or {}
  for i=1,cap do
    local entry = f.slots[i]
    if not entry then
      local row = jade and masks[i] or replacement(group)
      local ok, member = pcall(spawn, row, i, cap)
      if ok then
        f.slots[i] = member
        group[#group+1] = member
      else
        log('helper spawn failed: ' .. tostring(member))
        f.slots[i] = {retry=t+2}
      end
    elseif entry.retry then
      if t >= entry.retry then f.slots[i] = nil end
    elseif not entry.done then
      local sp = Find.get('BP_AISpawner_C', entry.spawnerAddr)
      local actor = Find.get(entry.cls, entry.bossAddr)
      if not entry.bossAddr and sp and Find.valid(sp.SpawnedAI) then
        actor = sp.SpawnedAI
        entry.bossAddr = Find.keep(actor)
        prepare(actor, entry)
      end
      local lost = entry.bossAddr and (not actor or dead(actor))
      if not jade and entry.bossAddr then
        local h = actor and health(actor)
        local value = lost and 0 or h and h.health
        if value and entry.hp then
          f.sharedDamage = (f.sharedDamage or 0) + math.max(0,entry.hp-value)
        end
        entry.hp = value
      end
      if lost or (not entry.bossAddr and t-entry.startedAt > 8) then
        remove(entry)
        for j,m in ipairs(group) do if m == entry then table.remove(group,j); break end end
        -- Neither mask respawns. Xue's slots refill after a short pause.
        f.slots[i] = jade and lost and {done=true} or {retry=t+1.5}
      end
    end
  end
end

-- Store the aggregate separately from an individual pawn. A fresh body
-- inherits the remaining pool without resetting the fight clock or rewards.
function M.begin(f, boss, health, scale)
  local h = health(boss)
  if not h or not h.max or h.max <= 0 then return end
  f.pool = f.pool or { max=h.max, left=h.max }
  local pool = f.pool
  local budget = math.min(pool.left, pool.max*share)
  scale(boss, budget)
  local scaled = health(boss)
  if not scaled or not scaled.max or scaled.max <= 0 then return end
  f.body = { budget=budget, max=scaled.max, hp=scaled.max }
end

function M.damage(f, h, down)
  local pool, body = f.pool, f.body
  if not pool or not body then return end
  local hp = down and 0 or h and h.health
  if not hp then return end
  local direct = (body.hp-math.max(0,hp)) * body.budget / body.max
  -- Normally the relay already appears in Xue's HP delta. Count the marked
  -- actor directly only if the detached pawn did not take the hit.
  if direct <= 0 and f.relay then direct = direct + f.relay end
  f.relay = nil
  pool.left = math.max(0, math.min(pool.max, pool.left-direct-(f.sharedDamage or 0)))
  body.hp, f.sharedDamage = hp, 0
  if pool.left < 0.001 then pool.left = 0 end
  return pool.left/pool.max
end

-- A registered HUD handle alone does not mean there is a bar on screen.
-- Check the actual widget and its parents, including post-cinematic fades.
local function visible(widget)
  local nested = false
  while Find.valid(widget) do
    if not widget:IsVisible() or widget:GetRenderOpacity() <= 0.01 then return false end
    local parent = widget:GetParent()
    -- The root of a nested bar is a panel, not a viewport user widget.
    if not Find.valid(parent) then return nested or widget:IsInViewport() end
    widget, nested = parent, true
  end
  return false
end

local function nativeBar(f, player, fraction, t)
  if not f.bossAddr then return false end
  local bar = Find.get('WB_BossHPBar_C', f.bar)
  if not bar or not Find.valid(bar.Character) or bar.Character:GetAddress() ~= f.bossAddr then
    f.bar = nil
    if t < (f.barScan or 0) then return false end
    f.barScan = t + 0.5
    for _, widget in ipairs(Find.widgets(bars, player)) do
      if Find.valid(widget.Character) and widget.Character:GetAddress() == f.bossAddr then
        bar, f.bar = widget, Find.keep(widget)
        break
      end
    end
  end
  if not f.bar or not visible(bar) or not bar.hpbar:IsVisible() or bar.hpbar:GetRenderOpacity() <= 0.01 then
    f.bar = nil
    return false
  end
  bar:ForSeq_UpdateHealth(fraction)
  return true
end

function M.display(f, pawn, pc, ui, name, t)
  local pool = f.pool
  local fraction = pool and math.max(0, math.min(1, pool.left/pool.max)) or 1
  local ok, shown = pcall(nativeBar, f, pawn, fraction, t)
  if ok and shown then
    ui.xueBar(nil)
    return 'native'
  end
  local posture = 1
  if f.bossAddr then pcall(function()
    local attr = Find.get(f.cls, f.bossAddr).AttributeSetBase
    local max = attr.Shachi_Max.CurrentValue
    if max > 0 then posture = math.max(0, math.min(1, attr.Shachi.CurrentValue/max)) end
  end) end
  ui.xueBar(pc, name, fraction, posture)
  return 'replay'
end
return M
