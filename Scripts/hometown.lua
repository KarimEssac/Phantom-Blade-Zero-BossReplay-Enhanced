-- Keep the story world and its save location intact. Only the temporary
-- instance and the two replay spawns share this translation.
local Find = require('find')
local M = { level = 'PBZ_WP_ZhuLinGuWu' }
local packageName = '/Game/Maps/B01/' .. M.level
local offsetX = 2000000

function M.place(a, origin)
  if a.lvl ~= M.level then return a end
  if not (origin and origin.lvl and origin.x and origin.y and origin.z) then return nil end
  local copy = {}
  for k, v in pairs(a) do copy[k] = v end
  copy.lvl, copy.x, copy.hometown = origin.lvl, a.x + offsetX, true
  return copy
end

function M.open(tr, pawn)
  if Find.get(nil, tr.homeLevel) then return end
  local loader = StaticFindObject('/Script/Engine.Default__LevelStreamingDynamic')
  assert(Find.valid(loader), 'level instance loader unavailable')
  local out = {}
  local instance = loader:LoadLevelInstance(pawn, packageName,
    { X = offsetX, Y = 0, Z = 0 }, { Pitch = 0, Yaw = 0, Roll = 0 }, out, '', nil, true)
  assert(Find.valid(instance), 'could not stream ' .. packageName)
  tr.homeLevel = Find.keep(instance)
  tr.homeVisible = nil
end

function M.visible(tr)
  local instance = Find.get(nil, tr.homeLevel)
  return instance and instance:IsLevelLoaded() and instance:IsLevelVisible()
end

function M.close(tr)
  local instance = Find.get(nil, tr.homeLevel)
  tr.homeLevel, tr.homeVisible = nil, nil
  if not instance then return end
  pcall(function() instance:SetShouldBeVisible(false) end)
  pcall(function() instance:SetShouldBeLoaded(false) end)
  instance:SetIsRequestingUnloadAndRemoval(true)
end

return M
