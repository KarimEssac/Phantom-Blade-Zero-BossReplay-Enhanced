-- Keep only scalar evidence until the health sample. DamageTakenPayload is
-- pooled by the game and its fields are only reliable during the callback.
local M = {}
local INFLICTIONS = '/PBZCombatAsset/Prototypes/GameplayEffects/Inflictions/'
local function statusTag(name)
  return name:find('^Damage%.Cause%.StatusInfliction%.Ignite')
    or name:find('^Damage%.Cause%.StatusInfliction%.Frost')
    or name:find('^Damage%.Cause%.StatusInfliction%.Freeze')
    or name == 'Hitreact.Strength.Income.StatusInfliction.Ignit.Dot'
    or name == 'GameplayEffect.StatusInfliction.Frost.HasAccumulation'
end

-- The attacker's AI also receives Damage.Taken for the player. The target
-- and cause are on OptionalObject, not the outer gameplay event.
function M.taken(tr, payload)
  if not payload or not payload:IsValid() then return end
  local target = payload.TargetActor
  if not target:IsValid() or target:GetAddress() ~= tr.pawnAddr then return end
  local cause = payload.DamageCause.TagName:ToString()
  if statusTag(cause) then tr.statusDamage = true; return end
  local source = payload.DamageSource
  if source and source:IsValid() and source:GetClass():GetFName():ToString() == 'DamageSource_GameplayEffect' then
    local strength = source.HitStrength.TagName:ToString()
    if statusTag(strength) then tr.statusDamage = true; return end
    -- GE_Frost_HasAccumulation has no cause and no impact strength. Let
    -- statusActive confirm frost instead of ignoring all weak energy damage.
    if cause == 'None' and strength == 'Hitreact.Strength.Income.None'
      and source.AttackType.TagName:ToString() == 'Hitreact.AttackType.Energy'
      and source.AttackDirection.TagName:ToString() == 'None' then
      return
    end
  end
  tr.impactDamage = true
end

function M.character(tr, self, amount, damageTags)
  local target = self:get()
  if not target:IsValid() or target:GetAddress() ~= tr.pawnAddr or amount:get() <= 0 then return end
  local status, physical = false, false
  damageTags:get().GameplayTags:ForEach(function(_, entry)
    local name = entry:get().TagName:ToString()
    if statusTag(name) then status = true end
    if name == 'Damage.Attack.Target.PhysicalDamage' then physical = true end
  end)
  if status then tr.statusDamage = true elseif physical then tr.impactDamage = true end
end

-- Self-inflicted ticks need not reach an AI. Frost drains health during
-- accumulation, before the frozen character state appears.
function M.statusActive(p, asc, owned)
  if owned['CharacterState.StatusInfliction.Ignite'] or owned['CharacterState.StatusInfliction.Frost.Effect'] then return true end
  local ok, active = pcall(function()
    if p.AttributeSetBase.Frost_Accumulation.CurrentValue > 0 then return true end
    if asc then
      -- UE4SS passes a Lua-built nested tag array as an empty filter here,
      -- matching every buff. Use the actual effect's native container.
      for _, id in ipairs({ 'GE_Frost_HasAccumulation', 'GE_Ignite' }) do
        local ge = StaticFindObject(INFLICTIONS .. id .. '.Default__' .. id .. '_C')
        if ge and ge:IsValid() then
          local tags = ge.InheritableGameplayEffectTags.CombinedTags
          if #tags.GameplayTags > 0 and #asc:GetActiveEffectsWithAllTags(tags) > 0 then return true end
        end
      end
    end
  end)
  return ok and active == true
end

return M
