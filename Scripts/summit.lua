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

local function weatherAt(context, pos, exclude)
  local owners = {}
  for _, volume in ipairs(Find.actors('/Script/Engine.PostProcessVolume', context)) do
    local ok, priority = pcall(coveringVolume, volume, pos)
    if ok and priority then owners[volume:GetAddress()] = priority end
  end
  if not next(owners) then return end
  local best, priority
  for _, preset in ipairs(FindAllOf('WeatherBlendVolume_C') or {}) do
    local owner = preset:GetOuter()
    local score = owner and owner:IsValid() and preset:GetAddress() ~= exclude and owners[owner:GetAddress()]
    if score and (not priority or score > priority) then best, priority = preset, score end
  end
  return best
end

-- The weather system can keep the red duel palette even when the camera
-- moves back to the real mountain. Limit corrections to sky and haze, leaving
-- the character lights, exposure, snow and grading tracks alone.
local SKY = '/Weather/UltraDynamicSky/Blueprints/Ultra_Dynamic_Sky.Ultra_Dynamic_Sky_C'
local skyColors = {
  'Base Sky Color (Night)', 'Base Sky Color (Dawn/Dusk)', 'Base Sky Color (Day)',
  'Rayleigh Scattering Color (Night)', 'Rayleigh Scattering Color (Dawn/Dusk)',
  'Night Sky Glow Color', 'Sky Glow Fog Color', 'All Fog Colors Multiplier',
  'Ambient Fog Color', 'Directional Base Fog Color', 'Fog Inscattering Color Base',
  'HeightFog Directional Inscattering Color',
}
local fogColors = {
  FogInscatteringLuminance = 'SetFogInscatteringColor',
  DirectionalInscatteringLuminance = 'SetDirectionalInscatteringColor',
  InscatteringTextureTint = 'SetInscatteringTextureTint',
  VolumetricFogEmissive = 'SetVolumetricFogEmissive',
  SkyAtmosphereAmbientContributionColorScale = 'SetSkyAtmosphereAmbientContributionColorScale',
}
local atmosphereColors = {
  SkyLuminanceFactor = 'SetSkyLuminanceFactor',
  SkyAndAerialPerspectiveLuminanceFactor = 'SetSkyAndAerialPerspectiveLuminanceFactor',
  RayleighScattering = 'SetRayleighScattering',
  MieScattering = 'SetMieScattering',
}

local function writeColor(obj, key, setter, color)
  if setter then obj[setter](obj, color) else obj[key] = color end
end

local function correctColor(state, obj, key, setter)
  local c = obj[key]
  if not c or type(c.R) ~= 'number' then return end
  local r, g, b = c.R, c.G, c.B
  if r <= 0.001 or r < g * 1.2 or r < b * 1.1 then return end
  -- Blue-gray haze in linear space. Scale with the shot's brightness rather
  -- than imposing the same exposure on the horizon and the night sky.
  local y = 0.2126 * r + 0.7152 * g + 0.0722 * b
  local cool = { R = 0.42 * y, G = 0.71 * y, B = 1.12 * y, A = c.A }
  local saved = { R = r, G = g, B = b, A = c.A }
  local id = Find.keep(obj)
  if not id then return end
  writeColor(obj, key, setter, cool)
  state.colors[id] = state.colors[id] or {}
  state.colors[id][key] = { before = saved, applied = cool, setter = setter }
  return true
end

local function restoreColors(state)
  for addr, fields in pairs(state.colors) do
    local obj = Find.get(nil, addr)
    if obj then
      for key, field in pairs(fields) do
        pcall(function()
          -- If Sequencer already restored this field, leave its value intact.
          local c, v = obj[key], field.applied
          if math.abs(c.R - v.R) + math.abs(c.G - v.G) + math.abs(c.B - v.B) < 0.0001 then
            writeColor(obj, key, field.setter, field.before)
          end
        end)
      end
    end
  end
  state.colors = {}
end

local function coolSummit(h, pc, now)
  local state = h.summit
  if now < (state.colorAt or 0) then return end
  state.colorAt = now + 0.25
  -- Some shots use standalone fog or atmosphere actors instead of UDS components.
  -- Keep only addresses between ticks, and rescan infrequently for streamed actors.
  if now >= (state.scanAt or 0) then
    state.scanAt, state.components, state.sky = now + 2, {}, nil
    for _, actor in ipairs(Find.actors(SKY, pc)) do
      if not actor.bHidden then state.sky = Find.keep(actor); break end
    end
    local function collect(class, colors)
      for _, actor in ipairs(Find.actors(class, pc)) do
        pcall(function()
          local root = actor.RootComponent
          if not actor.bHidden and Find.valid(root) and root:IsVisible() then
            state.components[Find.keep(root)] = colors
          end
        end)
      end
    end
    collect('/Script/Engine.ExponentialHeightFog', fogColors)
    collect('/Script/Engine.SkyAtmosphere', atmosphereColors)
  end
  local sky = Find.get(nil, state.sky)
  local changed = 0
  local function correct(obj, key, setter)
    local ok, applied = pcall(correctColor, state, obj, key, setter)
    if ok and applied then changed = changed + 1 end
  end
  local function adjust(component, colors)
    if not Find.valid(component) then return end
    for key, setter in pairs(colors) do correct(component, key, setter) end
  end
  if sky then
    for _, key in ipairs(skyColors) do correct(sky, key) end
    if changed > 0 then refresh(h, pc) end
    pcall(function() adjust(sky['Height Fog Component'], fogColors) end)
    pcall(function() adjust(sky.HeightFog, fogColors) end)
    pcall(function() adjust(sky.SkyAtmosphere, atmosphereColors) end)
  end
  for addr, colors in pairs(state.components) do adjust(Find.get(nil, addr), colors) end
  if changed > 0 and not state.reported then
    state.reported = true
    log('corrected red summit sky and fog (' .. changed .. ' color fields)')
  end
end

function M.start(h, pawn, stream)
  local state = { zone = 'duel', colors = {} }
  h.summit = state
  local ok, source = pcall(stream)
  if ok then state.source = Find.keep(source)
  else log('summit preload failed: ' .. tostring(source)) end
  refresh(h, pawn)
  local preset = weatherAt(pawn, pawn:K2_GetActorLocation())
  -- Remember the duel for cleanup without forcing its red sky into the finale.
  if preset then state.original = Find.keep(preset) end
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
  if zone == 'summit' then state.sawSummit = true end
  -- Standalone playback can leave the cinematic doubles at the duel elevation
  -- after the last prompt. Use the summit preset for this ending as well.
  local finishedDuel = h.finalePrompts and h.finaleIndex and h.finaleIndex > #h.finalePrompts
  if finishedDuel and not state.sawSummit then zone = 'summit' end
  if not zone then return end
  if zone ~= state.zone then
    if zone == 'duel' then restoreColors(state) end
    state.zone, state.tries, state.retryAt = zone, 0, now
    state.colorAt, state.scanAt = nil, nil
    log(string.format('camera entered %s at %.0f, %.0f, %.0f', zone, pos.X, pos.Y, pos.Z))
  end
  if state.retryAt and now >= state.retryAt then
    state.tries = state.tries + 1
    state.retryAt = state.tries < 6 and now + 0.5 or nil
    local preset
    if zone == 'summit' then
      -- High and wide shots can fall outside the volume covering the ground.
      -- Never select the red duel preset a second time in an overlapping volume.
      if nearby(pos, summit) then preset = weatherAt(pc, pos, state.original) end
      preset = preset or weatherAt(pc, { X = summit.x, Y = summit.y, Z = summit.z }, state.original)
    else
      preset = Find.get(nil, state.original) or weatherAt(pc, pos)
    end
    if preset then
      preset:Apply()
      state.changed, state.retryAt = zone == 'summit', nil
      log('applied ' .. zone .. ' weather from ' .. preset:GetOuter():GetFName():ToString())
    elseif not state.retryAt then
      log('no local weather volume for ' .. zone)
    end
    refresh(h, pc)
  end
  if zone == 'summit' then coolSummit(h, pc, now) end
end

function M.finish(h, context)
  local state = h.summit
  if not state then return end
  h.summit = nil
  local source = Find.get('BP_StreamingActor_C', state.source)
  if source then pcall(function() source:K2_DestroyActor() end) end
  restoreColors(state)
  if state.changed and context then
    local previous = Find.get(nil, state.original) or weatherAt(context, { X = duel.x, Y = duel.y, Z = duel.z })
    if previous then previous:Apply() end
  end
  refresh(h, context)
  log('finished in ' .. state.zone .. (state.reported and ', sky correction used' or ', no red override detected'))
end

return M
