-- Use the playable classes. NormalHun and SequenceHun select appearance
-- components for cinematics and do not change the age of a playable pawn.
local M = {}
local adult = '/Game/RenewalContent/Actors/Players/BP_Renewal_Hun.BP_Renewal_Hun_C'
local young = 'BP_Renewal_Hun_Young_C'

function M.restore(pawn, manager, loadClass)
  if not manager or pawn:GetClass():GetFName():ToString() ~= young then return end
  local cls = loadClass(adult)
  if not cls or not cls:IsValid() then return end
  local actor = manager:SwitchRole(pawn, cls)
  if not actor or not actor:IsValid() or actor:GetClass():GetAddress() ~= cls:GetAddress() then return end
  manager:SetCurrentPlayerClass(cls)
  return actor
end

-- A replay's intermediate transfers are not visits. The player's original
-- bell takes precedence over any checkpoint touched by arena streaming.
function M.destination(manager, origin, target)
  if not manager then return end
  local function check(id)
    if not id or id == '' or id == 'None' or not manager:IsBellActivated(FName(id)) then return end
    local o = target(id)
    if not o or not o.lvl or o.lvl == 'None' then return end
    o.bell = id
    if origin then o.crossed, o.returnPath = origin.crossed, origin.returnPath end
    return o
  end
  local o = check(origin and origin.bell) or check(manager.RecentlyInteractedBellID:ToString())
  if o then return o end
  -- The last interaction can be a temporarily disabled or broken bell.
  local latest, times = nil, {}
  pcall(function()
    manager.RecentlyInteractedAtByMap:ForEach(function(k,v)
      times[k:get():ToString()] = tonumber(v:get())
    end)
    manager.RecentlyInteractedBellIDByMap:ForEach(function(k,v)
      local at = times[k:get():ToString()]
      if at and (not latest or at > latest) then
        local candidate = check(v:get():ToString())
        if candidate then o, latest = candidate, at end
      end
    end)
  end)
  return o or check(manager.SaveBellID:ToString())
end

function M.reader()
  local function key(n) return {KeyName=FName(n)} end
  local left,right,k,l,n = key('LeftAlt'),key('RightAlt'),key('K'),key('L'),key('N')
  local armed = false
  return function(pc)
    if not pc then armed = false; return end
    if not (pc:IsInputKeyDown(left) or pc:IsInputKeyDown(right)) or not pc:IsInputKeyDown(k) then
      armed = true
      return
    end
    local bell, restore = pc:IsInputKeyDown(l), pc:IsInputKeyDown(n)
    local fire = armed and bell ~= restore
    armed = not (bell or restore)
    if fire then return bell and 'bell' or 'restore' end
  end
end
return M
