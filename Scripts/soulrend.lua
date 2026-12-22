-- Visuals shared by the two summit replays. Never call the NPCs' SwitchFX
-- or the magic door's story events: both have persistent save components.
local Find = require('find')
local M = {}
local LENG, MENG = 'BP_Monster_LengTu', 'BP_Monster_MengHua'
local MAP = 'PBZ_Duanhun_WP'
local LAYERS = '/Game/DataLayers/T01_FirstStage_WP/LD/B11_DuanHunShan/LD_GP_DuanHunYa_'
local DOUBLE = '/HuaShira/Animation/Seqs/ActorForSeqs/'
local ANIM = '/HuaShira/Characters/NPC/Total/Anim/Dialogue/'
local BODY = '/Game/PBZContent/Blueprint/Character/NPC/FlowNpc/BP_NPC_ZhiGaoZhe_01.BP_NPC_ZhiGaoZhe_01_C'
local BLOOM = '/Game/PBZContent/Environments/IP/Poppyflower/Mesh/FlowerEnding/BP_Flower_Broken.BP_Flower_Broken_C'
local ENDING_BLOOM = '/Game/PBZContent/Environments/IP/Poppyflower/Mesh/FlowerEnding/BP_Flower_Broken_SEQ022.BP_Flower_Broken_SEQ022_C'
local DOOR = '/Game/Test/liuzheng/MCHJ/BP_MagicDoor.BP_MagicDoor_C'
local BEAM = '/AkashaEffects/ZuoshangTeleport/NS_ZuoshangTelePort.NS_ZuoshangTelePort'
-- Original NPC spawner transforms in PBZ_Duanhun_WP (cm, yaw in degrees).
local lady = { -191857.8, -117701.6, 64605.7, 18.085 }
local bodies = {
  { -191991.4, -115733.6, 62638.5, -93.84 },
  { -192601.7, -116789.5, 62841.1, 45 },
  { -191585.4, -116032.6, 62727.0, -170 },
  { -192440.8, -115785.7, 62639.9, -40 },
  { -191594.3, -116512.0, 62840.1, 170 },
  { -192036.1, -116966.4, 62914.9, 100.38 },
  { -192665.4, -116087.2, 62688.0, -36.88 },
}

local function log(msg) print('[BossReplay] Soulrend scenery: ' .. msg .. '\n') end

local function asset(path)
  local o = StaticFindObject(path)
  if Find.valid(o) then return o end
  local k = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
  o = k:LoadAsset_Blocking(k:Conv_SoftObjPathToSoftObjRef(k:MakeSoftObjectPath(path)))
  assert(Find.valid(o), 'missing ' .. path)
  return o
end

-- Only the two flower sets and the summit's local post-fight lighting.
-- Keep their previous runtime states separately from combat data layers.
local function layerManager()
  for _, m in ipairs(FindAllOf('DataLayerManager') or {}) do
    if m:GetFullName():find(MAP, 1, true) then return m end
  end
end

local function resolve(manager, key)
  local path = LAYERS .. key
  local layer = manager:GetDataLayerInstanceFromAsset(asset(path .. '.' .. path:match('([^/]+)$')))
  assert(Find.valid(layer), 'missing layer ' .. key)
  return layer
end

local function layers(state, after, handoff)
  local manager = assert(layerManager(), 'no summit layer manager')
  state.manager = Find.keep(manager)
  local order = {'Flower_Intact', 'Flower_Broken', 'NoRedNight'}
  local resolved = {}
  for _, key in ipairs(order) do
    local layer = resolve(manager, key)
    resolved[key] = layer
    if state.layers[key] == nil then state.layers[key] = manager:GetDataLayerInstanceRuntimeState(layer) end
  end
  for _, key in ipairs(order) do
    local layer = resolved[key]
    local current = manager:GetDataLayerInstanceRuntimeState(layer)
    local wanted = ((key == 'Flower_Broken' and not after and not handoff) or (key == 'NoRedNight' and after)) and 2 or 0
    if current ~= wanted then
      assert(manager:SetDataLayerInstanceRuntimeState(layer, wanted, false) ~= false, 'could not switch ' .. key)
    end
  end
end

-- The flower cell is non-spatial. Hide the replay's copy immediately while
-- its layer streams out. Never change collision on an existing story flower.
local function syncBloom(state, p, show)
  if state.layers.Flower_Broken == nil or state.layers.Flower_Broken == 2 then return end
  for _, o in ipairs(Find.actors(BLOOM, p)) do
    local l = o:K2_GetActorLocation()
    if o:GetClass():GetFName():ToString() == 'BP_Flower_Broken_C'
      and (l.X+185743.2)^2 + (l.Y+142377.9)^2 < 300^2 and math.abs(l.Z-76868.1) < 300 then
      state.bloom = Find.keep(o)
      if show then o:SetActorEnableCollision(false) end
      if o.bHidden == show then o:SetActorHiddenInGame(not show) end
    end
  end
end

local function discard(state, key)
  local actor = Find.get(nil, state.created[key])
  state.created[key] = nil
  if actor then
    pcall(function() actor:SetActorHiddenInGame(true) end)
    pcall(function() actor:K2_DestroyActor() end)
  end
end

local function create(state, key, spawn, cls, pos, dz, setup)
  local existing = Find.get(nil, state.created[key])
  if existing then return existing end
  local actor = spawn(cls, pos[1], pos[2], pos[3] + dz, pos[4], function(o)
    o:SetActorEnableCollision(false)
  end)
  state.created[key] = Find.keep(actor)
  local ok, err = pcall(function()
    actor:SetActorEnableCollision(false)
    setup(actor)
  end)
  if not ok then discard(state, key); error(err) end
  return actor
end

local function figure(state, key, spawn, cls, pos, dz, animation)
  if Find.get(nil, state.created[key]) then return end
  local idle = asset(ANIM .. animation .. '.' .. animation)
  create(state, key, spawn, DOUBLE .. cls .. '.' .. cls .. '_C', pos, dz, function(o)
    o.CharacterMovement:DisableMovement()
    o.Mesh:PlayAnimation(idle, true)
  end)
end

local function hide(state, actor)
  if not actor.bHidden then
    state.hidden[Find.keep(actor)] = true
    actor:SetActorHiddenInGame(true)
  end
end

local function coverBody(state, actor, spawn)
  local l = actor:K2_GetActorLocation()
  for i, pos in ipairs(bodies) do
    if (l.X-pos[1])^2 + (l.Y-pos[2])^2 < 200^2 and math.abs(l.Z-pos[3]) < 250 then
      local fx = actor.NS_HuXinMiJing_Energy_002
      if Find.valid(fx) then
        local addr = Find.keep(fx)
        state.threads[addr] = state.threads[addr] or {visible = fx.bVisible, render = fx.bRenderingEnabled}
        if fx.bVisible then fx:SetVisibility(false, false) end
        if fx.bRenderingEnabled == true then fx:SetRenderingEnabled(false) end
      end
      if not actor.IsFxDeactivated then
        -- The cinematic rig's mesh offset is -80, the NPC's is -96.
        figure(state, i, spawn, 'BP_Seq_ZhiGaoZhe01', pos, -16, 'ZhiGaoZhe_deadpose' .. ((i-1)%5+1))
        hide(state, actor)
      end
      return
    end
  end
end

local function beam(state, p, spawn)
  for _, door in ipairs(Find.actors(DOOR, p)) do
    local pos = door:K2_GetActorLocation()
    if (pos.X+191164.4)^2 + (pos.Y+120498.9)^2 < 300^2 and math.abs(pos.Z-63653) < 300 then
      local fx = door.Niagara
      if not door.bHidden and Find.valid(fx) and fx:IsVisible() and fx:IsActive() then
        discard(state, 'beam')
        return
      end
    end
  end
  -- Only the gold light column. The actual portal, trigger and audio stay untouched.
  create(state, 'beam', spawn, '/Script/Niagara.NiagaraActor', {-191164.4,-120498.9,66518,108.856}, 0, function(o)
    o.RootComponent:SetAsset(asset(BEAM), true)
    o.RootComponent:Activate(true)
  end)
end

function M.close(tr)
  local state = tr and tr.soulrend
  if not state then return end
  tr.soulrend = nil
  local flower = Find.get(nil, state.bloom)
  if flower then pcall(function() flower:SetActorHiddenInGame(true) end) end
  local manager = Find.get(nil, state.manager) or layerManager()
  if manager then
    for key, before in pairs(state.layers) do
      local ok, err = pcall(function()
        local d = resolve(manager, key)
        if manager:GetDataLayerInstanceRuntimeState(d) ~= before then
          assert(manager:SetDataLayerInstanceRuntimeState(d, before, false) ~= false, 'restore rejected')
        end
      end)
      if not ok then log('restore ' .. key .. ': ' .. tostring(err)) end
    end
  end
  for key in pairs(state.created) do discard(state, key) end
  for addr in pairs(state.hidden) do
    local o = Find.get(nil, addr)
    if o then pcall(function() o:SetActorHiddenInGame(false) end) end
  end
  for addr, before in pairs(state.threads) do
    local fx = Find.get(nil, addr)
    if fx then
      pcall(function() fx:SetVisibility(before.visible, false) end)
      if before.render == true then pcall(function() fx:SetRenderingEnabled(true) end) end
    end
  end
  log('restored')
end

local active = {settle=true, fight=true, lost=true, won=true, ['rush-next']=true}
-- Seq148 is her rise, not the end of the blossom. Let the shot-specific
-- SEQ022 flower take over its native petal dissolve after Zuo Shang's strike.
-- Latch across the gaps between shots so the static flower can't flash back.
local function endingStage(tr, p)
  if tr.startRow ~= MENG or (tr.phase ~= 'won' and tr.phase ~= 'rush-next') then return false, false end
  local h = tr.cut
  if not h then return not tr.pendingVictory, false end
  if not h.path or not h.path:find('/Seqs022/', 1, true) then return false, false end
  if h.flowerEnd and h.flowerTime and h.flowerTime >= h.flowerEnd then return true, false end
  if not h.flowerHandoff and (not h.flowerStart or (h.flowerTime and h.flowerTime >= h.flowerStart)) then
    for _, flower in ipairs(Find.actors(ENDING_BLOOM, p)) do
      if not flower.bHidden then
        h.flowerHandoff = true
        log('cinematic blossom took over')
        break
      end
    end
  end
  return false, h.flowerHandoff == true
end

function M.update(tr, p, level, t, spawn)
  local row = tr.startRow
  if row ~= LENG and row ~= MENG then return M.close(tr) end
  if not p or level ~= MAP or tr.arenaRow or not active[tr.phase] then return M.close(tr) end
  local l = p:K2_GetActorLocation()
  if (l.X+193300)^2 + (l.Y+112600)^2 > 12000^2 or math.abs(l.Z-62000) > 5000 then return M.close(tr) end
  local after, handoff = endingStage(tr, p)
  local floating = row == LENG and not tr.cut and not tr.pendingIntro and tr.phase ~= 'won' and tr.phase ~= 'rush-next'
  local column = after and not tr.cut and not tr.pendingVictory
  local state = tr.soulrend
  if not state then
    state = {layers={}, created={}, hidden={}, threads={}, warned={}}
    tr.soulrend = state
  end
  if state.after == after and state.handoff == handoff and state.floating == floating and state.column == column
    and state.scene == (tr.cut and tr.cut.path) and t < state.nextCheck then return end
  state.after, state.handoff, state.floating, state.column, state.nextCheck = after, handoff, floating, column, t + 0.5
  local function apply(key, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok and not state.warned[key] then state.warned[key] = true; log(key .. ': ' .. tostring(err)) end
    return ok
  end
  local scene = tr.cut and tr.cut.path
  local layerMode = after and 'post-fight light' or handoff and 'cinematic fade' or 'good-ending blossom'
  if (state.layerMode ~= layerMode or state.scene ~= scene) and apply('layers', layers, state, after, handoff) then
    state.layerMode = layerMode
    log(layerMode)
  end
  state.scene = scene
  apply('blossom', syncBloom, state, p, not (after or handoff))
  for _, actor in ipairs(Find.actors(BODY, p)) do apply('bodies', coverBody, state, actor, spawn) end
  if floating then
    apply('lady', figure, state, 'lady', spawn, 'BP_Seq_MengHua', lady, 4, 'Menghua_preseq146N_idle')
  else discard(state, 'lady') end
  if column then apply('beam', beam, state, p, spawn) else discard(state, 'beam') end
end

return M
