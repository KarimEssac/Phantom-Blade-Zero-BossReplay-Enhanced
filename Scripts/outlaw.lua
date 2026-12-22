-- Jing Ye's mounted opening belongs to his arena spawner. Use only its
-- rider setup on the detached replay spawner, never its save or story ID.
local Find = require('find')
local M = { row = 'BP_Monster_JingYe', horse = 'BP_Monster_Horse_JingYe_C' }

function M.source(pawn)
  if not pawn then return end
  local system = Find.first('SGameAIWorldSubsystem')
  if system then
    local ok, sp = pcall(function()
      local source = system:GetSpawner(FName('JingYe'))
      if Find.valid(source) and source.SpawnerID:ToString() == 'JingYe' then return source end
    end)
    if ok and sp then return sp end
  end
  for _, sp in ipairs(Find.actors('/SGameAI/Tools/Spawner/BP_AISpawner.BP_AISpawner_C', pawn)) do
    local ok, id = pcall(function() return sp.SpawnerID:ToString() end)
    if ok and id == 'JingYe' then return sp end
  end
end

local function riding(name)
  local n = name:lower():gsub('override', '')
  if n:find('dismount') or n:find('unmount') or n:find('offhorse') or n:find('death')
    or n:find('phase%.?p?[23]') or n:find('dead') or n:find('fall') then return false end
  return n:find('horse') or n:find('ride') or n:find('riding') or n:find('mounted')
    or n:find('%f[%a]mount%f[%A]') or n:find('vehicle') or n:find('qima') or n:find('shangma')
    or n:find('骑马') or n:find('坐骑') or n:find('骑乘')
end

local function copyTags(source, target, observed, opening)
  local tags, seen = {}, {}
  local function add(name)
    if seen[name] or name == 'None' then return end
    seen[name] = true
    tags[#tags + 1] = { TagName = FName(name) }
  end
  local function collect(container, filter)
    local ok, entries = pcall(function() return container.GameplayTags end)
    local list = ok and entries or container
    list:ForEach(function(_, ref)
      local name = ref:get().TagName:ToString()
      if filter then observed[#observed + 1] = name end
      if filter and (not riding(name) or name:find('^Narrative%.') or name:find('^Quest%.') or name:find('^dhy%.')) then return end
      if filter then opening.tags[name] = true end
      add(name)
    end)
    return not (ok and entries)
  end
  local direct = collect(target.DefaultGameplayTags, false)
  local before = #tags
  if source then collect(source.DefaultGameplayTags, true) end
  for name in pairs(opening.tags) do add(name) end
  if #tags > before then target.DefaultGameplayTags = direct and tags or { GameplayTags = tags } end
  return #tags - before
end

local function copyScripts(source, target, replay, observed, opening)
  local scripts, seen = {}, {}
  local aiScript = StaticFindObject('/Script/SGameAI.AIScript')
  if not Find.valid(aiScript) then return 0 end
  local function collect(container, clone)
    local ok, nested = pcall(function() return container.InstancedAIScripts end)
    local list = ok and nested or container
    list:ForEach(function(_, ref)
      local script = ref:get()
      if not Find.valid(script) then return end
      local class = script:GetClass()
      local name = class:GetFName():ToString()
      if clone then
        observed[#observed + 1] = name
        if seen[name] or not riding(name) or not script:IsA(aiScript) then return end
        if not opening.templates[name] then opening.order[#opening.order + 1] = name end
        opening.templates[name] = Find.keep(script)
        return
      end
      seen[name] = true
      scripts[#scripts + 1] = script
    end)
    return not (ok and nested)
  end
  local direct = collect(target.ExtraScripts, false)
  local before = #scripts
  if source then collect(source.ExtraScripts, true) end
  -- A retry can outlive the original spawner's streaming cell. Resolve only
  -- still-live templates and give each retry a new script owned by its spawner.
  for _, name in ipairs(opening.order) do
    local template = not seen[name] and Find.get(nil, opening.templates[name])
    if template and template:IsA(aiScript) then
      local class = template:GetClass()
      if class:GetFName():ToString() == name then
        local copy = StaticConstructObject(class, replay, FName('None'), 0, 0, true, false, template)
        if Find.valid(copy) then scripts[#scripts + 1] = copy end
      end
    end
  end
  if #scripts > before then target.ExtraScripts = direct and scripts or { InstancedAIScripts = scripts } end
  return #scripts - before
end

function M.configure(replay, pawn, tr, log)
  local sp = M.source(pawn)
  if not sp and not tr.outlawOpening then log('Jing Ye: native spawner unavailable'); return end
  local source, target = sp and sp.SpawnInfo, replay.SpawnInfo
  tr.outlawOpening = tr.outlawOpening or { tags = {}, templates = {}, order = {} }
  local observed = {}
  local tagsOK, tags = pcall(copyTags, source, target, observed, tr.outlawOpening)
  local scriptsOK, scripts = pcall(copyScripts, source, target, replay, observed, tr.outlawOpening)
  log('Jing Ye opening: rider tags ' .. tostring(tagsOK and tags or 'unavailable')
    .. ', rider scripts ' .. tostring(scriptsOK and scripts or 'unavailable'))
  if #observed > 0 then log('Jing Ye spawner: ' .. table.concat(observed, ', ')) end
  if not tagsOK then log('Jing Ye tags: ' .. tostring(tags)) end
  if not scriptsOK then log('Jing Ye scripts: ' .. tostring(scripts)) end
end

-- An uninitialized second actor can report zeros while the arena streams.
-- Reject it before it can replace a good profile or shrink an active boss.
function M.validStats(v, base)
  for _, k in ipairs({ 'hp', 'poise', 'atk', 'satk' }) do
    if not v[k] or v[k] <= 0 or (base and base[k] and v[k] <= base[k] * 0.5) then return false end
  end
  return true
end

function M.fill(f, boss, healthOf, setHealth, scaleBoss)
  if not f or f.row ~= M.row or not f.dormant or f.diedEvent or f.deadAt
    or not boss or boss:GetAddress() ~= f.bossAddr then return end
  local h = healthOf(boss)
  if not h or not h.max or h.max <= 0 or h.health <= 0 then return end
  -- An async pawn can exist with zeroed attributes. Apply difficulty once
  -- the values are populated, and fill to the resulting maximum.
  if not f.openingScaled then
    f.openingScaled = true
    pcall(scaleBoss, boss)
    h = healthOf(boss) or h
  end
  if h.health < h.max then setHealth(boss, h.max) end
  f.hp0 = h.max
  f.openingFilled = true
end

function M.report(boss, healthOf, ownedTags, log)
  local h, state = healthOf(boss), {}
  for name in pairs(ownedTags(boss)) do
    if riding(name) or name:lower():find('jingye') then state[#state + 1] = name end
  end
  pcall(function()
    local parent = boss:GetAttachParentActor()
    if Find.valid(parent) then state[#state + 1] = parent:GetClass():GetFName():ToString() end
  end)
  log(string.format('Jing Ye engaged: HP %s/%s, rider state %s', tostring(h and h.health),
    tostring(h and h.max), #state > 0 and table.concat(state, ', ') or 'not exposed'))
end

-- Related actors can share the rider's class. Arena sweeps must not treat
-- a rider or mount attached to the replay pawn as a separate story boss.
function M.linked(o, boss)
  if not boss then return false end
  local function attached(a, b)
    local parent = a:GetAttachParentActor()
    return Find.valid(parent) and parent:GetAddress() == b:GetAddress()
  end
  local ok, yes = pcall(attached, o, boss)
  if ok and yes then return true end
  ok, yes = pcall(function()
    local owner = o:GetOwner()
    return Find.valid(owner) and owner:GetAddress() == boss:GetAddress()
  end)
  if ok and yes then return true end
  ok, yes = pcall(function()
    local instigator = o.Instigator
    return Find.valid(instigator) and instigator:GetAddress() == boss:GetAddress()
  end)
  if ok and yes then return true end
  ok, yes = pcall(attached, boss, o)
  return ok and yes
end

local function restore(horse, state)
  horse:SetActorHiddenInGame(false)
  horse:SetActorEnableCollision(state.collision)
end

function M.restoreHorses(tr)
  for addr, state in pairs(tr.hiddenHorses or {}) do
    local horse = Find.get(M.horse, addr)
    if horse then pcall(restore, horse, state) end
  end
  tr.hiddenHorses = nil
end

-- The rider's attach parent identifies the active mount even when two
-- horses overlap. Leave both alone until seating has finished.
function M.checkHorse(tr, boss, horse, log)
  if not boss then return end
  local mount = boss:GetAttachParentActor()
  if not Find.valid(mount) or mount:GetClass():GetFName():ToString() ~= M.horse then return end
  local addr = horse:GetAddress()
  local hidden = tr.hiddenHorses and tr.hiddenHorses[addr]
  if addr == mount:GetAddress() then
    if hidden then
      restore(horse, hidden)
      tr.hiddenHorses[addr] = nil
    end
    return
  end
  if not hidden then
    if horse.bHidden then return end
    local collision = true
    pcall(function() collision = horse:GetActorEnableCollision() ~= false end)
    tr.hiddenHorses = tr.hiddenHorses or {}
    tr.hiddenHorses[Find.keep(horse)] = { collision = collision }
    log('Jing Ye: hid an idle duplicate horse')
  end
  -- Never despawn through a story spawner or kill the extra horse.
  horse:SetActorHiddenInGame(true)
  horse:SetActorEnableCollision(false)
end

return M
