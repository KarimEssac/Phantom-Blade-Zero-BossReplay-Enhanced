-- Seqs024-Goal has its own light, teleport and snow tracks. The replay leaves
-- the live pawn in the duel arena, so its location cannot identify the sky
-- for shots back on Mount Soulrend.
local M = {}
local Find = require('find')
local arenas = require('arenas')
local duel, summit = arenas.BP_Monster_ZuoShang_P2, arenas.BP_Monster_MengHua

local function log(msg)
  print('[BossReplay] Soulrend finale: ' .. msg .. '\n')
end

local function refresh(h, context)
  local utils = Find.get(nil, h.weather)
  if utils and context then
    local ok, err = pcall(function() utils:ForceUpdateUDSCache(context, context) end)
    if not ok then log('sky cache refresh failed: ' .. tostring(err)) end
  end
end

-- Use only enabled, local weather volumes in this world. The map can have
-- overlapping global grading volumes and weather presets for both elevations.
local function coveringVolume(volume, pos)
  if not volume.bEnabled or volume.bUnbound or volume.BlendWeight <= 0 then return end
  local origin, extent = {}, {}
  volume:GetActorBounds(false, origin, extent, false)
  if math.abs(pos.X - origin.X) <= extent.X and math.abs(pos.Y - origin.Y) <= extent.Y
    and math.abs(pos.Z - origin.Z) <= extent.Z then
    return volume.Priority
  end
end

local function weatherAt(context, pos)
  local owners = {}
  for _, volume in ipairs(Find.actors('/Script/Engine.PostProcessVolume', context)) do
    local ok, priority = pcall(coveringVolume, volume, pos)
    if ok and priority then owners[volume:GetAddress()] = priority end
  end
  if not next(owners) then return end
  local best, priority
  for _, preset in ipairs(FindAllOf('WeatherBlendVolume_C') or {}) do
    local owner = preset:GetOuter()
    local score = owner and owner:IsValid() and owners[owner:GetAddress()]
    if score and (not priority or score > priority) then best, priority = preset, score end
  end
  return best
end

function M.start(h, pawn, stream)
  local state = { zone = 'duel' }
  h.summit = state
  local ok, source = pcall(stream)
  if ok then state.source = Find.keep(source)
  else log('summit preload failed: ' .. tostring(source)) end
  refresh(h, pawn)
  local preset = weatherAt(pawn, pawn:K2_GetActorLocation())
  if preset then
    state.original = Find.keep(preset)
    -- Initialize the local base sky before the cinematic takes control.
    -- A skipped transformation may have left its final weather unevaluated.
    preset:Apply()
  end
  log('preload ' .. (state.source and 'started' or 'unavailable') .. ', duel preset ' ..
    (state.original and 'found' or 'unavailable'))
end

local function nearby(pos, arena)
  return math.abs(pos.Z - arena.z) < 100000 and
    (pos.X - arena.x)^2 + (pos.Y - arena.y)^2 < 100000^2
end

function M.tick(h, pc, now)
  local state = h.summit
  if not state or not pc or now < (state.nextCheck or 0) then return end
  state.nextCheck = now + 0.1
  local pos = pc.PlayerCameraManager:GetCameraLocation()
  local zone = nearby(pos, summit) and 'summit' or (nearby(pos, duel) and 'duel')
  if not zone then return end
  if zone ~= state.zone then
    state.zone, state.tries, state.retryAt = zone, 0, now
    log(string.format('camera entered %s at %.0f, %.0f, %.0f', zone, pos.X, pos.Y, pos.Z))
  end
  if not state.retryAt or now < state.retryAt then return end
  -- Retry briefly for streamed volumes. Never write weather every frame:
  -- the cinematic's own animated lighting must be free to change afterwards.
  state.tries = state.tries + 1
  state.retryAt = state.tries < 6 and now + 0.5 or nil
  refresh(h, pc)
  local preset = (zone == 'duel' and Find.get(nil, state.original)) or weatherAt(pc, pos)
  if not preset then
    if not state.retryAt then log('no local weather volume for ' .. zone) end
    return
  end
  preset:Apply()
  state.changed, state.retryAt = zone == 'summit', nil
  log('applied ' .. zone .. ' weather from ' .. preset:GetOuter():GetFName():ToString())
end

function M.finish(h, context)
  local state = h.summit
  if not state then return end
  h.summit = nil
  local source = Find.get('BP_StreamingActor_C', state.source)
  if source then pcall(function() source:K2_DestroyActor() end) end
  refresh(h, context)
  if state.changed and context then
    local previous = Find.get(nil, state.original) or weatherAt(context, { X = duel.x, Y = duel.y, Z = duel.z })
    if previous then previous:Apply() end
  end
  log('finished in ' .. state.zone)
end

return M
