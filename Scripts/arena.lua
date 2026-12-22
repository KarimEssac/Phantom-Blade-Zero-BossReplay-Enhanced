-- Arena helpers: an invisible ring of walls around the fight, and clearing every other enemy
-- so only the replay boss (and what it summons) is there.
local M = {}

local Find = require('find')
local function valid(o) return o ~= nil and o:IsValid() end
local live = Find.get

local walls = {} -- addresses of StaticMeshActors we spawned

-- The game's NPCs ignore a plain destroy. Removal goes through the NPC's own spawner
-- (Despawn: no death, nothing recorded, the spawner stays alive and spawns it again next time),
-- and only for the mod's own replay bosses falls back to Vanish().
-- Returns how it was removed.
local removing = {} -- address -> { t = time of the request, how = method }
local frozen = {}   -- address -> class name, story actors made inert (given back at the end)

-- The spawner that owns an NPC (OwnerSpawnActor, or the spawner whose SpawnedAI it is). The
-- spawners' SpawnedAI are indexed once for a few seconds, not searched again for every NPC.
local spIndex, spIndexAt = nil, -10
local function spawnerIndex(context, maxAge)
  local t = os.clock()
  if spIndex and t - spIndexAt < (maxAge or 5) then return spIndex end
  spIndex, spIndexAt = {}, t
  for _, s in ipairs(Find.actors('/Script/SGameAI.AISpawner', context)) do -- every subclass in this world
    pcall(function() local ai = s.SpawnedAI; if ai ~= nil and ai:IsValid() then spIndex[ai:GetAddress()] = { 'AISpawner', Find.keep(s) } end end)
  end
  -- story-character spawners (NPCSpawner): bosses that are also story characters
  for _, s in ipairs(Find.actors('/Script/ProjectPBZ.NPCSpawner', context)) do
    pcall(function() local a = s:GetSpawnedNPCActor(); if a ~= nil and a:IsValid() then spIndex[a:GetAddress()] = { 'NPCSpawner', Find.keep(s) } end end)
  end
  return spIndex
end

local function spawnerOf(o, addr)
  local sp
  pcall(function() local s = o.OwnerSpawnActor; if s and s:IsValid() then sp = s end end)
  if sp then return sp end
  local e = spawnerIndex(o)[addr] or spawnerIndex(o, 1)[addr] -- a fresh NPC: look again (at most once a second)
  return e and live(e[1], e[2]) or nil
end

-- The AI component of a character (on its controller).
local AI_CLASS = '/SGameAI/BP_SGameAIComponent.BP_SGameAIComponent_C'
local function aiOf(o)
  local c
  pcall(function() local x = o.Controller:GetComponentByClass(Find.class(AI_CLASS)); if valid(x) then c = x end end)
  return c
end

-- A wave helper can share its summoner with the puppets. Retire only the
-- helper, never its owner or spawner, and do not generate a kill.
function M.dismissHelper(o)
  if not valid(o) then return end
  local ai = aiOf(o)
  if ai then pcall(function() ai:StopAI() end) end
  pcall(function() o:SetActorEnableCollision(false) end)
  pcall(function() o:SetActorHiddenInGame(true) end)
  local ok, result = pcall(function() return o:Vanish() end)
  if not ok or result == false then
    pcall(function() o.CustomTimeDilation = 0.0 end)
  end
end

-- The story can wake a second Leng Tu after the intro. Do not despawn
-- his story spawner, even when the player has already met him.
function M.holdLengTu(o)
  if not valid(o) then return end
  local addr = o:GetAddress()
  local r = removing[addr]
  if r and r.how ~= 'kept' then return end
  local ai = aiOf(o)
  if not r then
    r = { how = 'kept', hidden = o.bHidden == true, collision = true, dilation = o.CustomTimeDilation or 1 }
    pcall(function() r.collision = o:GetActorEnableCollision() end)
    frozen[Find.keep(o)] = 'BP_Monster_LengTu_C'
    removing[addr] = r
    print('[BossReplay] Suspended a second Leng Tu for this replay\n')
  end
  if ai and r.resume == nil then
    r.resume = true
    pcall(function() r.resume = ai.bAIStarted ~= false end)
  end
  if ai then
    pcall(function()
      if not r.stopped or ai.bAIStarted == true then ai:StopAI(); r.stopped = true end
    end)
  end
  pcall(function() o:SetActorHiddenInGame(true) end)
  pcall(function() o:SetActorEnableCollision(false) end)
  pcall(function() o.CustomTimeDilation = 0.0 end)
end

-- keep = true: only hidden and frozen, never despawned (a story boss you have not reached yet: its
-- spawner's despawn can be saved and the story then never spawns it again)
function M.removeActor(o, allowVanish, keep)
  if not valid(o) then return nil end
  local addr = o:GetAddress()
  local t = os.clock()
  local r = removing[addr]
  if r and r.how == 'kept' then return 'pending' end
  if keep and not r then
    pcall(function() o:SetActorHiddenInGame(true) end)
    pcall(function() o:SetActorEnableCollision(false) end)
    local ai = aiOf(o); if ai then pcall(function() ai:StopAI() end) end
    pcall(function() o.CustomTimeDilation = 0.0 end)
    frozen[Find.keep(o)] = o:GetClass():GetFName():ToString()
    removing[addr] = { t = t, how = 'kept' }
    return 'kept'
  end
  -- one request per actor; a despawn that did not take is retried after a while, and a frozen
  -- actor gets its spawner looked up again (a fresh spawn is linked to it a moment later)
  if r and r.how == 'vanish' then return 'pending' end
  if r and r.how == 'despawn' and t - r.t < 15 then return 'pending' end
  if r and r.how == 'frozen' then
    if t - r.t < 2 or (r.tries or 0) >= 5 then return 'pending' end
    r.tries, r.t = (r.tries or 0) + 1, t
    local sp = spawnerOf(o, addr)
    if sp and pcall(function() sp:Despawn() end) then
      frozen[addr] = nil
      removing[addr] = { t = t, how = 'despawn' }
      return 'despawn'
    end
    return 'pending'
  end
  pcall(function() o:SetActorHiddenInGame(true) end)
  pcall(function() o:SetActorEnableCollision(false) end)
  local how
  local sp = spawnerOf(o, addr)
  if sp and pcall(function() sp:Despawn() end) then how = 'despawn' end
  if not how and allowVanish and pcall(function() o:Vanish() end) then how = 'vanish' end
  if not how then
    -- no spawner: make it inert (AI off, frozen in time) instead of killing it
    local ai = aiOf(o); if ai then pcall(function() ai:StopAI() end) end
    pcall(function() o.CustomTimeDilation = 0.0 end)
    frozen[Find.keep(o)] = o:GetClass():GetFName():ToString()
    how = 'frozen'
  end
  removing[addr] = { t = t, how = how }
  return how
end

-- Give back story actors that had to be frozen (the replay is over).
function M.releaseFrozen()
  local n = 0
  for addr, cls in pairs(frozen) do
    local o = live(cls, addr)
    if o then
      local r = removing[addr] or {}
      pcall(function() o.CustomTimeDilation = r.dilation or 1.0 end)
      pcall(function() o:SetActorEnableCollision(r.collision ~= false) end)
      pcall(function() o:SetActorHiddenInGame(r.hidden == true) end)
      local ai = aiOf(o); if ai and r.resume ~= false then pcall(function() ai:StartAI() end) end
      n = n + 1
    end
  end
  frozen, removing = {}, {}
  return n
end

function M.resetRemovals() removing, frozen, spIndex = {}, {}, nil end

----------------------------------------------------------------------------- data layers
-- Some arenas live in a World Partition data layer that only the story switches on (their floor
-- never streams otherwise). During a replay the layers of the boss's own spawner cell are
-- activated, and put back to their previous state before leaving (and before any save).
local layerPrev = {} -- data layer instance address -> previous runtime state
local mirrorwoodBefore
local flowerVisibility = {}
local function layerManager(scope)
  for _, m in ipairs(FindAllOf('DataLayerManager') or {}) do
    local name = m:GetFullName()
    if not name:find('Default__', 1, true) and (not scope or name:find(scope, 1, true)) then return m end
  end
end

local function setLayerState(manager, layer, state)
  local previous = manager:GetDataLayerInstanceRuntimeState(layer)
  if previous == state then return false end
  local addr = Find.keep(layer)
  if layerPrev[addr] == nil then layerPrev[addr] = previous end
  assert(manager:SetDataLayerInstanceRuntimeState(layer, state, false) ~= false, 'data layer state change failed')
  return true
end

function M.activateLayers(cellName, scope)
  if not cellName then return 0 end
  local m = layerManager(scope); if not m then return 0 end
  local names = {}
  for _, c in ipairs(FindAllOf('WorldPartitionRuntimeLevelStreamingCell') or {}) do
    local ok, n = pcall(function() return c:GetFName():ToString() end)
    if ok and n == cellName and (not scope or c:GetFullName():find(scope, 1, true)) then
      pcall(function() c.DataLayers.DataLayers:ForEach(function(_, e) names[#names + 1] = e:get():ToString() end) end)
      break
    end
  end
  local n = 0
  M.lastActivated = {}
  for _, name in ipairs(names) do
    pcall(function()
      local d = m:GetDataLayerInstanceFromName(FName(name))
      if not valid(d) then return end
      local short = name
      pcall(function() short = d:GetDataLayerShortName():ToString() end)
      -- graphics-setting layers (NvRtx: the RTX lighting content, off unless RTX is on) are not
      -- story layers: switching them on loaded a whole content layer at every trip and slowed the
      -- arena's streaming down (Jian Ou, Wu Lengshuang did not load in time)
      local lower = short:lower()
      if lower:find('rtx', 1, true) or lower:find('dlss', 1, true) then return end
      -- A temporary instance is removed wholesale. Never restore its layers
      -- through the persistent world's manager.
      local changed
      if scope then
        changed = m:GetDataLayerInstanceRuntimeState(d) ~= 2 and m:SetDataLayerInstanceRuntimeState(d, 2, false) ~= false
      else
        changed = setLayerState(m, d, 2)
      end
      if changed then -- 2 = Activated
        n = n + 1
        M.lastActivated[#M.lastActivated + 1] = short
      end
    end)
  end
  return n
end

function M.restoreLayers()
  for addr, visible in pairs(flowerVisibility) do
    pcall(function()
      local component = live(nil, addr)
      if component then component:SetVisibility(visible, false) end
    end)
  end
  flowerVisibility = {}
  local m = layerManager()
  local n = 0
  if m then
    for addr, st in pairs(layerPrev) do
      pcall(function()
        local d = live(nil, addr)
        if valid(d) then m:SetDataLayerInstanceRuntimeState(d, st, false); n = n + 1 end
      end)
    end
  end
  local sky = mirrorwoodBefore
  layerPrev, mirrorwoodBefore = {}, nil
  return n, sky
end

function M.layersChanged() return next(layerPrev) ~= nil end
function M.forgetLayers() layerPrev, mirrorwoodBefore, flowerVisibility = {}, nil, {} end -- the world they belonged to is gone

local function loadObj(path)
  local o = StaticFindObject(path)
  if valid(o) then return o end
  local K = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
  local ok, r = pcall(function() return K:LoadAsset_Blocking(K:Conv_SoftObjPathToSoftObjRef(K:MakeSoftObjectPath(path))) end)
  if ok and valid(r) then return r end
  return nil
end

-- The story controls four persistent flowers independently of seasonal weather.
-- Dahua4 carries Bai Chilian's materials and Stage002 particles. Mirror the
-- blueprint's UpdateFlowerActivate visuals without writing its saved Active flag.
local SKY_FLOWER = '/Game/PBZContent/Environments/IP/Poppyflower/Mesh/PP2Flowers/BP_SkyFlower_Stage01.BP_SkyFlower_Stage01_C'
local FLOWER_PARTS = { 'SM_Poppyflowr00', 'SM_Poppyflowr01', 'SM_Poppyflowr02', 'SM_Poppyflowr03',
  'SM_Poppyflowr04', 'SM_Poppyflowr05', 'NS_PoppyFlowers' }

function M.setMirrorwoodFlowers(showBai, context)
  local count = 0
  for _, flower in ipairs(Find.actors(SKY_FLOWER, context)) do
    local id = flower.NPCName:ToString()
    if id:match('^Dahua[1-4]$') then
      local show = showBai and id == 'Dahua4'
      for _, key in ipairs(FLOWER_PARTS) do
        local part = flower[key]
        if valid(part) then
          local addr = Find.keep(part)
          if flowerVisibility[addr] == nil then flowerVisibility[addr] = part.bVisible end
          if part.bVisible ~= show then part:SetVisibility(show, false) end
        end
      end
      count = count + 1
    end
  end
  return count
end

-- Mirrorwood has seasonal terrain and a separate post-process layer for Bai Chilian's second phase.
function M.setMirrorwoodSeason(sky)
  if not sky then return false end
  local manager, applied = nil, {}
  local ok, changed = pcall(function()
    manager = assert(layerManager(), 'data layer manager unavailable')
    local base = '/Game/DataLayers/T01_FirstStage_WP/LA/A03_0_FuJiZhiLin_'
    local summer = assert(loadObj(base .. 'Summer.A03_0_FuJiZhiLin_Summer'), 'summer layer asset unavailable')
    local winter = assert(loadObj(base .. 'Winter.A03_0_FuJiZhiLin_Winter'), 'winter layer asset unavailable')
    local phaseTwo = assert(loadObj('/Game/DataLayers/T01_FirstStage_WP/LD/FuJiZhiLin/BaiChiLianP2_Post.BaiChiLianP2_Post'),
      'Bai Chilian phase-two layer asset unavailable')
    summer = manager:GetDataLayerInstanceFromAsset(summer)
    winter = manager:GetDataLayerInstanceFromAsset(winter)
    phaseTwo = manager:GetDataLayerInstanceFromAsset(phaseTwo)
    assert(valid(summer) and valid(winter) and valid(phaseTwo), 'Mirrorwood layers unavailable in this world')
    if not mirrorwoodBefore then
      local oldSummer = layerPrev[Find.keep(summer)] or manager:GetDataLayerInstanceRuntimeState(summer)
      local oldWinter = layerPrev[Find.keep(winter)] or manager:GetDataLayerInstanceRuntimeState(winter)
      local oldPost = layerPrev[Find.keep(phaseTwo)] or manager:GetDataLayerInstanceRuntimeState(phaseTwo)
      if oldSummer == 2 and oldWinter ~= 2 then mirrorwoodBefore = oldPost == 2 and 'BaiChilian' or 'Summer'
      elseif oldWinter == 2 and oldSummer ~= 2 then mirrorwoodBefore = 'Winter' end
    end
    local frozen = sky == 'Winter'
    for _, setting in ipairs({ { frozen and winter or summer, 2 }, { frozen and summer or winter, 0 },
      { phaseTwo, sky == 'BaiChilian' and 2 or 0 } }) do
      local layer, state = setting[1], setting[2]
      local previous = manager:GetDataLayerInstanceRuntimeState(layer)
      if previous ~= state then
        setLayerState(manager, layer, state)
        applied[#applied + 1] = { layer, previous }
      end
    end
    return #applied > 0
  end)
  if not ok then
    for i = #applied, 1, -1 do pcall(setLayerState, manager, applied[i][1], applied[i][2]) end
    print('[BossReplay] Could not set Mirrorwood to ' .. sky .. ': ' .. tostring(changed) .. '\n')
    return false
  end
  return changed
end

-- The profiles share a blendable class. Their owning post-process volumes distinguish them.
local MIRRORWOOD_WEATHER_OWNERS = {
  Summer = 'PostProcessVolume_UAID_74563C70CE08D33D02',
  Winter = 'PostProcessVolume_UAID_60CF848217CA45D102',
  BaiChilian = 'PostProcessVolume_UAID_E89C25A7550554D602',
}

function M.applyMirrorwoodWeather(sky, context)
  local ownerName = MIRRORWOOD_WEATHER_OWNERS[sky]
  if not ownerName or not valid(context) then return false end
  local ok, applied, detail = pcall(function()
    local ownerAddr
    for _, volume in ipairs(Find.actors('/Script/Engine.PostProcessVolume', context)) do
      if volume:GetFName():ToString():find(ownerName, 1, true) == 1 then
        ownerAddr = volume:GetAddress()
        break
      end
    end
    if not ownerAddr then return false, 'seasonal post-process volume is not streamed' end
    for _, preset in ipairs(FindAllOf('WeatherBlendVolume_C') or {}) do
      local owner = preset:GetOuter()
      if valid(owner) and owner:GetAddress() == ownerAddr then
        preset:Apply()
        return true
      end
    end
    return false, 'the post-process volume has no loaded weather blendable'
  end)
  if not ok then return false, applied end
  return applied, detail
end

-- The final battle's story flow activates the shattered pavilion at the start of the
-- transformation scene. Preload that layer during phase one without making it visible.
function M.setFinalPavilion(row, arenaRow)
  local broken = row == 'BP_Monster_ZuoShang_P2'
  if arenaRow or (not broken and row ~= 'BP_Monster_ZuoShang_Ending') then return end
  local manager, first, previous, changed
  local ok, err = pcall(function()
    manager = assert(layerManager(), 'data layer manager unavailable')
    local base = '/Game/DataLayers/T01_FirstStage_WP/LD/B11_DuanHunShan/LD_GP_DuanHunYa_House'
    local intactAsset = assert(loadObj(base .. 'Beforebreak.LD_GP_DuanHunYa_HouseBeforebreak'), 'intact pavilion asset unavailable')
    local brokenAsset = assert(loadObj(base .. 'Afterbreak.LD_GP_DuanHunYa_HouseAfterbreak'), 'shattered pavilion asset unavailable')
    local intact = manager:GetDataLayerInstanceFromAsset(intactAsset)
    local shattered = manager:GetDataLayerInstanceFromAsset(brokenAsset)
    assert(valid(intact) and valid(shattered), 'pavilion layers unavailable in this world')
    first = broken and shattered or intact
    previous = manager:GetDataLayerInstanceRuntimeState(first)
    local activeChanged = setLayerState(manager, first, 2)
    local otherChanged = setLayerState(manager, broken and intact or shattered, broken and 0 or 1)
    changed = activeChanged or otherChanged
  end)
  if not ok then
    if previous ~= nil then pcall(setLayerState, manager, first, previous) end
    print('[BossReplay] Could not set the final pavilion layers: ' .. tostring(err) .. '\n')
  end
  return ok, changed
end

-- Ring of `segments` hidden, collision-only cube walls of radius r (cm) around (cx, cy), floor z.
function M.buildWalls(world, cx, cy, z, r, segments, height)
  M.removeWalls()
  local GS = StaticFindObject('/Script/Engine.Default__GameplayStatics')
  local cls = StaticFindObject('/Script/Engine.StaticMeshActor')
  local cube = loadObj('/Engine/BasicShapes/Cube.Cube')
  if not (valid(GS) and valid(cls) and valid(cube)) then return 0 end
  segments, height = segments or 24, height or 6000
  local seg = 2 * math.pi * r / segments * 1.08 -- small overlap, no gaps
  local n = 0
  for i = 0, segments - 1 do
    local ang = (i + 0.5) * 2 * math.pi / segments
    local x, y = cx + math.cos(ang) * r, cy + math.sin(ang) * r
    local yaw = math.deg(ang) + 90
    local h = math.rad(yaw) / 2
    local t = { Translation = { X = x, Y = y, Z = z + height * 0.25 }, Rotation = { X = 0, Y = 0, Z = math.sin(h), W = math.cos(h) },
                Scale3D = { X = seg / 100, Y = 0.6, Z = height / 100 } }
    local ok = pcall(function()
      local a = GS:BeginDeferredActorSpawnFromClass(world, cls, t, 1, nil, 0)
      GS:FinishSpawningActor(a, t, 0)
      local c = a.StaticMeshComponent
      c:SetMobility(2)                       -- Movable, so the mesh can be set at runtime
      c:SetStaticMesh(cube)
      c:SetHiddenInGame(true, false)
      c:SetCastShadow(false)
      c:SetCollisionProfileName(FName('BlockAll'), true)
      c:SetCollisionResponseToChannel(3, 0)  -- ECC_Visibility: ignore (targeting, traces)
      c:SetCollisionResponseToChannel(4, 0)  -- ECC_Camera: ignore (no camera bumping)
      a:SetActorScale3D(t.Scale3D)
      walls[#walls + 1] = Find.keep(a)
    end)
    if ok then n = n + 1 end
  end
  return n
end

-- Keep the gate search independent of the safety ring. Increasing the ring must not
-- close gates in the next encounter. Only reopen doors this replay actually closed.
local fogDoors = {} -- addresses of the gates we closed
local gateBounds = {} -- numeric snapshots, including gates already closed by the story
function M.closeFogDoors(cx, cy, z, r)
  M.openFogDoors()
  local n, info = 0, {}
  for _, d in ipairs(FindAllOf('BP_FogDoor_C') or {}) do
    pcall(function()
      local l = d:K2_GetActorLocation()
      local dist = math.sqrt((l.X - cx) ^ 2 + (l.Y - cy) ^ 2)
      if dist > r or math.abs(l.Z - z) > 3000 then return end
      local addr = Find.keep(d)
      if not d.bDesiredState then
        d['Close By Mob Script'](d)
        fogDoors[#fogDoors + 1] = addr
        n = n + 1
        info[#info + 1] = string.format('%.0fm', dist / 100)
      end
      -- Reserve space at the pivot if the gate has no queryable collision.
      gateBounds[#gateBounds + 1] = { addr = addr, x = l.X, y = l.Y, z = l.Z, hx = 150, hy = 150, hz = 400 }
    end)
  end
  return n, table.concat(info, ' ')
end

-- Measure after the close animation has had time to enable collision.
function M.measureFogDoors(cx, cy)
  local farthest = 0
  for _, b in ipairs(gateBounds) do
    pcall(function()
      local d = live('BP_FogDoor_C', b.addr)
      if not d then return end
      local o, e = {}, {}
      d:GetActorBounds(true, o, e, false)
      if e.Z > 0 and (e.X > 0 or e.Y > 0) then
        b.x, b.y, b.z, b.hx, b.hy, b.hz = o.X, o.Y, o.Z, e.X, e.Y, e.Z
      end
    end)
    local dx, dy = math.abs(b.x - cx) + b.hx, math.abs(b.y - cy) + b.hy
    farthest = math.max(farthest, math.sqrt(dx^2 + dy^2))
  end
  return farthest
end

-- Segment vs gate box, expanded for the player's capsule. A diagonal door's
-- axis-aligned box can include the boss itself. Leave those to the pawn traces.
function M.gateOnPath(a, x, y, z)
  local dx, dy = x - a.x, y - a.y
  for _, b in ipairs(gateBounds) do
    local hx, hy = b.hx + 80, b.hy + 80
    local bx, by = b.x - a.x, b.y - a.y
    if math.abs(z + 95 - b.z) <= b.hz + 95 and (math.abs(bx) > hx or math.abs(by) > hy)
      and math.abs(bx - dx / 2) <= hx + math.abs(dx) / 2
      and math.abs(by - dy / 2) <= hy + math.abs(dy) / 2
      and math.abs(bx * dy - by * dx) <= hx * math.abs(dy) + hy * math.abs(dx) then
      return true
    end
  end
  return false
end

function M.openFogDoors()
  for _, k in ipairs(fogDoors) do
    local d = live('BP_FogDoor_C', k)
    if d then pcall(function() d:OpenByMobScript() end) end
  end
  fogDoors, gateBounds = {}, {}
end

-- A new world: the walls (and gates) went with the old one.
function M.forgetWalls() walls, fogDoors, gateBounds = {}, {}, {} end

function M.removeWalls()
  for _, addr in ipairs(walls) do
    local a = live('StaticMeshActor', addr)
    if a then pcall(function() a:K2_DestroyActor() end) end
  end
  walls = {}
end

return M
