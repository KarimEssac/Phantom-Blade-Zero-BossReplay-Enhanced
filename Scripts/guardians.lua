-- Player-side helpers for Yu Cong's split phase. They never enter the
-- enemy partner list, reward sources, or the boss victory calculation.
local Find = require('find')
local M = {}
M.rows = { 'BP_Monster_TieGui', 'BP_Monster_Yuu' }

function M.requested(tr, f)
  return tr and tr.startRow == 'BP_Monster_YuCong_P1' and tr.support == true
    and tr.idx == 3 and tr.total == 3 and f.row == 'BP_Monster_YuCong_Bing'
end

-- Resolve companion variants beside the combat class in the installed game.
-- A regular guardian is usable only after switching it to the player's side.
function M.classRef(k, ref, row)
  local path = k:Conv_SoftClassReferenceToString(ref):ToString()
  local directory = path:match('^(.*/)[^/]+$')
  if directory then
    for _, suffix in ipairs({ '_NPC', '_Ally' }) do
      local name = row .. suffix
      local ok, candidate = pcall(function()
        local pathRef = k:Conv_SoftClassPathToSoftClassRef(k:MakeSoftClassPath(directory .. name .. '.' .. name .. '_C'))
        if Find.valid(k:LoadClassAsset_Blocking(pathRef)) then return pathRef end
      end)
      if ok and candidate then return candidate, true end
    end
  end
  return ref, false
end

-- Use the validated player approach, one ally on either side. Avoid a
-- smoke gate, deep water, or a drop at the edge of the courtyard.
function M.position(tr, target, side, groundZ, gateOnPath)
  local s = tr.startSpot
  local yaw = math.rad(s.yaw)
  for _, offset in ipairs({ 360, 240, 500 }) do
    local x = s.x + 160 * math.cos(yaw) - side * offset * math.sin(yaw)
    local y = s.y + 160 * math.sin(yaw) + side * offset * math.cos(yaw)
    local z, water, depth = groundZ(x, y, s.z)
    if z and math.abs(z - s.z) < 200 and (not water or depth < 120) and not gateOnPath(target, x, y, z) then
      return { x = x, y = y, z = z, yaw = math.deg(math.atan(target.y - y, target.x - x)) }
    end
  end
end

local function faction(actor)
  local component = actor.FactionComponent
  if not Find.valid(component) then component = actor:GetFactionComponent() end
  -- The reflected getter in PBZ spells "current" as "currnet".
  for _, getter in ipairs({ 'GetCurrnetFaction', 'GetFaction' }) do
    local ok, name = pcall(function() return component[getter](component).TagName:ToString() end)
    if ok and name and name ~= '' and name ~= 'None' then return component, name end
  end
  local name = component.FactionTag.TagName:ToString()
  if name and name ~= '' and name ~= 'None' then return component, name end
end

local function alignFaction(ally, player, enemy)
  local _, friendly = faction(player)
  local _, hostile = faction(enemy)
  local component, current = faction(ally)
  if not friendly or not hostile or friendly == hostile or not component then return nil end
  if current ~= friendly then component:SetFaction({ TagName = FName(friendly) }) end
  local _, result = faction(ally)
  return result == friendly
end

local function alignTeam(ally, player, enemy)
  local function id(value)
    if type(value) == 'number' then return value end
    return value.TeamID
  end
  local own = player:BlueprintGetGenericTeamId()
  local friendly, hostile = id(own), id(enemy:BlueprintGetGenericTeamId())
  if not friendly or not hostile or friendly == hostile or friendly == 255 then return false end
  ally:BlueprintSetGenericTeamId(own)
  return id(ally:BlueprintGetGenericTeamId()) == friendly
end

function M.friendly(ally, player, enemy, companion)
  local ok, aligned = pcall(alignFaction, ally, player, enemy)
  local teamOK, sameTeam = pcall(alignTeam, ally, player, enemy)
  if not (teamOK and sameTeam) then
    teamOK, sameTeam = pcall(function() return alignTeam(ally.Controller, player.Controller, enemy.Controller) end)
  end
  local known, attitude = pcall(function() return ally:BlueprintGetTeamAttitudeTowards(player) end)
  if known and attitude == 2 then return false end -- ETeamAttitude::Hostile
  if ok and aligned == false then return false end
  return (ok and aligned) or (teamOK and sameTeam) or (companion == true and known and attitude == 0)
end

return M
