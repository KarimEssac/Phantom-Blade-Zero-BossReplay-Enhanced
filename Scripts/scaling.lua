-- Per-pawn targets. The actor can exist before its attributes are ready,
-- and its initial values can be replaced when an async load completes.
local M = {}
local fields = { hp='Health_Max', poise='Shachi_Max', atk='Attack', satk='ShachiAttack' }
local gauges = { hp='Health', poise='Shachi' }

function M.stats(b)
  local set, values = b.AttributeSetBase, {}
  if not set or not set:IsValid() then return end
  for key,name in pairs(fields) do
    local attr = set[name]
    if not attr or type(attr.CurrentValue) ~= 'number' then return end
    values[key] = attr.CurrentValue
  end
  if values.hp > 0 then return values end
end

local function same(a, b)
  return math.abs(a-b) <= math.max(0.001,math.abs(b)*0.00001)
end

local function change(b, name, value, write)
  if not write(b, name, value) then return false end
  return same(b.AttributeSetBase[name].CurrentValue, value)
end

-- Calculate from the original values, never from the result of a previous
-- pass. A late story sample should change the baseline exactly once.
function M.apply(entry, b, diff, story, tester, write)
  local actual = M.stats(b)
  if not actual then return false end
  if not entry.base and b.AttributeSetBase.Health.CurrentValue <= 0 then return false end
  local factors = {hp=tester or diff.hp or 1, poise=tester and 1 or diff.poise or 1,
    atk=diff.dmg or 1, satk=diff.dmg or 1}
  entry.base = entry.base or actual
  local base = entry.base
  local targets = entry.targets or {}
  entry.targets = targets
  entry.gauges = entry.gauges or {}
  local complete = true
  for key,name in pairs(fields) do
    if base[key] <= 0 then base[key] = actual[key] end
    local raw = base[key]
    if raw > 0 then
      local ref = story and story[key]
      local useStory = ref and ref > 0 and not (tester and key == 'hp')
      local baseline = useStory and math.max(raw*0.3,math.min(ref,raw*50)) or raw
      local goal = baseline*factors[key]
      local before = actual[key]
      local gauge = gauges[key]
      local old = targets[key]
      -- After initialization, ignore ordinary temporary combat modifiers.
      -- Repair a reset to the unscaled stats or a new story baseline.
      local reset = same(before,raw) or same(before,baseline)
      if not same(before,goal) and (not old or not same(old,goal) or reset) then
        local current = gauge and b.AttributeSetBase[gauge].CurrentValue
        local ratio = current and before > 0 and math.min(1,math.max(0,current/before))
        if change(b,name,goal,write) then
          if ratio and ratio > 0 then
            local value = goal*ratio
            -- Reinitializing a damaged pawn can reset both values to
            -- full base HP. Preserve the last observed damage in that case.
            if old and reset and entry.gauges[key] and entry.gauges[key] > 0 then
              value = math.min(value,goal*entry.gauges[key])
            end
            if not change(b,gauge,value,write) then
              local attr = b.AttributeSetBase[gauge]
              attr.BaseValue, attr.CurrentValue = value, value
            end
          end
          targets[key] = goal
        else
          targets[key], complete = nil, false
        end
      elseif same(before,goal) then
        targets[key] = goal
      end
      if gauge and targets[key] and same(b.AttributeSetBase[name].CurrentValue, goal) then
        entry.gauges[key] = math.min(1,math.max(0,b.AttributeSetBase[gauge].CurrentValue/goal))
      end
    elseif factors[key] ~= 1 then
      complete = false
    end
  end
  return complete
end
return M
