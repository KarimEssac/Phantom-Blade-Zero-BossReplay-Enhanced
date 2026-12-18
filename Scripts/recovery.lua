local Find = require('find')
local M = {}

local HUN = '/PBZCombatAsset/ActorData/Players/Hun/'
local REVIVES = {
  { id = 'HeiMoShang',
    ability = HUN .. 'Abilities/HeiMoShang/GA_Hun_HeiMoShang_Reborn.GA_Hun_HeiMoShang_Reborn_C',
    tag = 'Ability.Action.Hun.HeiMoShang.Reborn',
    weapon = 'BP_Weapon_Hun_HeiMoShang_C',
    folder = HUN .. 'Weapon/HeiMoShang/',
    effects = { 'Reborning', 'RebornRecovery', 'RebornLoseHealth', 'RebornPhysicalAmplification' } },
  { id = 'XuKongHuaShan',
    ability = HUN .. 'Abilities/ShachiAbility/XuKongHuaShan/GA_XuKongHuaShan_Reborn.GA_XuKongHuaShan_Reborn_C',
    tag = 'Ability.Action.Hun.XuKongHuaShan.Reborn',
    field = 'CharacterState.AbilityState.XuKongHuaShan.FiledBuff',
    folder = HUN .. 'ShaqiWeapon/XuKongHuaShan/Field/',
    effects = { 'Reborning', 'RebornRecovery' } },
}

local function cooldownClass(revive)
  return Find.class('/Script/PBZCombatAsset.GE_' .. revive.id .. '_RebornCooldown')
end

local function hasCurrentWeapon(pawn, className)
  local ok, found = pcall(function()
    for _, entry in ipairs(pawn:GetCurrentWeapons() or {}) do
      local wrapped, object = pcall(function() return entry:get() end)
      local weapon = wrapped and object or entry
      if Find.valid(weapon) and weapon:GetClass():GetFName():ToString() == className then return true end
    end
  end)
  return ok and found
end

-- The replay HP floor prevents a lethal hit from reaching the native passive. If the
-- passive is armed, give its granted ability the same chance before offering Retry.
function M.tryRevive(pawn, asc, used, readTags)
  if not Find.valid(asc) then return end
  local tags = readTags()
  if tags['CharacterState.Forbid.Resurrect'] then return end
  for _, revive in ipairs(REVIVES) do
    local id = revive.id
    local cooldownTag = 'CharacterState.AbilityState.' .. id .. '.RebornCooldown'
    local eligible = tags['CharacterState.Immortal.' .. id] or (revive.field and tags[revive.field])
      or (revive.weapon and hasCurrentWeapon(pawn, revive.weapon))
    if eligible and not used[id] and not tags[cooldownTag] then
      local ability = Find.class(revive.ability)
      local ok, activated = pcall(function() return ability and asc:TryActivateAbilityByClass(ability, false) end)
      if ok and activated then
        used[id] = true
        if not readTags()[cooldownTag] then
          local cooldown = cooldownClass(revive)
          if cooldown then pcall(function() asc:BP_ApplyGameplayEffectToSelf(cooldown, 1, asc:MakeEffectContext()) end) end
        end
        return id
      end
    end
  end
end

-- Only clear revival effects that were started by BossReplay on this pawn.
function M.clearRevives(asc, used)
  if not (used and Find.valid(asc)) then return end
  for _, revive in ipairs(REVIVES) do
    if used[revive.id] then
      local tags = { GameplayTags = { { TagName = FName(revive.tag) } } }
      pcall(function() asc:K2_CancelAbilities(tags, { GameplayTags = {} }) end)
      local cooldown = cooldownClass(revive)
      if cooldown then pcall(function() asc:RemoveActiveGameplayEffectBySourceEffect(cooldown, nil, -1) end) end
      for _, effect in ipairs(revive.effects) do
        local name = 'GE_' .. revive.id .. '_' .. effect
        local class = Find.class(revive.folder .. name .. '.' .. name .. '_C')
        if class then pcall(function() asc:RemoveActiveGameplayEffectBySourceEffect(class, nil, -1) end) end
      end
    end
  end
end

local function medicineCounts(backpack, id)
  local current, limit, display = {}, {}, {}
  local ok, found = pcall(function()
    return backpack:GetCurrentMedicineNum(id, current, limit, display)
  end)
  if ok and found then return current.CurrentNum, display.DisplayTime end
end

local function refillSlot(backpack, slot, seen, restored, refresh)
  local equipped = backpack:GetMedicineByIndex(slot)
  local name = equipped and equipped:ToString()
  if not name or name == '' or name == 'None' or seen[name] then return end
  local id = FName(name)
  local maximum = backpack:GetMedicineTotalMaxUsage(id)
  assert(type(maximum) == 'number' and maximum > 0, 'no medicine capacity for ' .. name)
  seen[name] = true
  local current, display = medicineCounts(backpack, id)
  if refresh or not restored or (current and current < maximum) or (display and display < maximum) then
    -- Fall back per slot if the restore call failed or left one of the counts short.
    if (not current and not restored) or (current and current < maximum) then backpack:AddMedicineAmount(id, maximum) end
    -- A zero-cost count update copies the actual charges to DisplayTime and notifies the HUD.
    backpack:UseMedicine(id, 0)
    current, display = medicineCounts(backpack, id)
  end
  if (current and current ~= maximum) or (display and display ~= maximum) then
    error(string.format('%s has %s/%d charges and %s/%d displayed after refill',
      name, tostring(current), maximum, tostring(display), maximum), 0)
  end
  if current and display then
    return string.format('slot %d %d/%d charges, display count %d/%d', slot + 1, current, maximum, display, maximum)
  end
  return string.format('slot %d refill requested to %d, counts unavailable', slot + 1, maximum)
end

function M.refillMedicine(refresh)
  local backpack = Find.first('PBZBackPackSubsystem')
  if not backpack then return false, 'backpack unavailable' end
  -- Restore both equipped slots together. The game updates CurrentNum and DisplayTime
  -- before broadcasting RestoreMedicineDelegate, which refreshes the on-screen counters.
  local restored = refresh or pcall(function() backpack:RestoreQuickItems() end)
  local seen, refilled, errors = {}, {}, {}
  for slot = 0, 1 do
    local ok, result = pcall(refillSlot, backpack, slot, seen, restored, refresh)
    if not ok then errors[#errors + 1] = tostring(result)
    elseif result then refilled[#refilled + 1] = result end
  end
  if #errors > 0 then return false, table.concat(errors, ', ') end
  return true, #refilled > 0 and table.concat(refilled, ', ') or nil
end

return M
