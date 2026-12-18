-- Per-attempt encounter choices. A nil choice (e.g. a rush) leaves story checks alone.
local M = {}
local Find = require('find')
local LAKE = 'dhy.结局条件.湖心秘密'
local CHIEF = 'BP_Monster_HuaShan_Blue'
local SWORD = 'BP_Monster_HuaShan_JianOu'
local EMEI = '/PBZCombatAsset/ActorData/Mobs/034_EMei/'
M.redRow = 'BP_Monster_EMei_Sword_JianZhen'

-- Leng Tu is one pawn for the whole fight. His OnInitTags passive can
-- activate a saved wave even on a fresh replay spawner. Change only the
-- pawn's active phase before StartAI, leaving his story UnlockTags alone.
local LENG = 'CharacterState.AbilityState.LengTu.'
function M.prepareLengTu(f, boss, pal, ownedTags, log)
  if f.row ~= 'BP_Monster_LengTu' or not f.dormant or f.bossAddr ~= boss:GetAddress() then return end
  local tags = ownedTags(boss)
  if not tags['CharacterType.LengTu'] then return end
  local resumed = {}
  for i = 2, 4 do
    local phase = LENG .. 'Phase.P' .. i
    if tags[phase] then
      pal:RemoveLooseGameplayTag(boss, { TagName = FName(phase) }, false)
      resumed[#resumed + 1] = 'P' .. i
    end
  end
  for _, key in ipairs({ 'Phase.P1', 'FirstTimeSummon' }) do
    if not tags[LENG .. key] then
      pal:AddLooseGameplayTag(boss, { TagName = FName(LENG .. key) }, false)
    end
  end
  if #resumed > 0 then log('Leng Tu: starting at P1 instead of ' .. table.concat(resumed, ', ')) end
end

-- The two passives and Leng Tu's execution timelines read the same story flag.
-- Only answer the single-flag combat checks. Never add a quest tag to the save.
function M.install(S, log)
  local function answer(param, plural)
    local tr, f = S.trip, S.fight
    if not tr or tr.support == nil or tr.phase ~= 'fight' or tr.cut or S.mapBusy
      or not f or not f.bossAddr or f.deadAt or f.diedEvent or tr.startRow ~= f.row then return end
    if f.row ~= 'BP_Monster_MengHua' and f.row ~= 'BP_Monster_LengTu' then return end
    local tag = param:get()
    if plural then
      if f.row ~= 'BP_Monster_MengHua' or #tag.GameplayTags ~= 1 then return end
      tag = tag.GameplayTags[1]
    end
    if tag.TagName:ToString() ~= LAKE then return end
    if not f.assistanceChecked then
      f.assistanceChecked = true
      log(f.row .. ' assistance ' .. (tr.support and 'enabled' or 'disabled'))
    end
    return tr.support
  end
  for _, name in ipairs({ 'HasTagWithOutSource', 'HasTagsWithOutSource' }) do
    local ok, err = pcall(RegisterHook, '/Script/ProjectPBZ.EventPipelineManager:' .. name, function(_, param)
      local read, value = pcall(answer, param, name == 'HasTagsWithOutSource')
      if read and value ~= nil then return value end
    end)
    if not ok then log('Assistance check unavailable: ' .. tostring(err)) end
  end
end

-- The phase-two critical art sends this event in both difficulty branches.
-- Queue it for the next game tick, outside the AI's own event dispatch.
function M.onSummon(tr, f, ai)
  if tr.support and tr.startRow == CHIEF and f.row == SWORD and not f.mates
    and not f.dormant and not f.deadAt and not f.diedEvent and ai.Pawn:GetAddress() == f.bossAddr then
    f.mateRows = { M.redRow }
  end
end

function M.redSpawn(k, arena)
  -- JianZhenNvJianKe, relative to Jianou_Seq077 so it also works in a chosen arena.
  local path = EMEI .. M.redRow .. '.' .. M.redRow .. '_C'
  return { x = arena.x + 165, y = arena.y + 111, z = arena.z, yaw = arena.yaw },
    k:Conv_SoftClassPathToSoftClassRef(k:MakeSoftClassPath(path))
end

-- The story spawner grants this effect while Red plays her own ShowUp ability.
function M.redEntrance(k, asc)
  if not Find.valid(asc) then return end
  local path = EMEI .. 'Ability/Sword/Abilities/Top/GE_EMei_JianZhen_UnSelectable.GE_EMei_JianZhen_UnSelectable_C'
  local effect = k:LoadClassAsset_Blocking(k:Conv_SoftClassPathToSoftClassRef(k:MakeSoftClassPath(path)))
  if not Find.valid(effect) then return end
  asc:BP_ApplyGameplayEffectToSelf(effect, 1, asc:MakeEffectContext())
  -- A skipped/aborted entrance must not leave her permanently untargetable.
  local addr, cls = Find.keep(asc), Find.keep(effect)
  ExecuteInGameThreadWithDelay(5000, function()
    local a, e = Find.get(nil, addr), Find.get(nil, cls)
    if a and e then pcall(function() a:RemoveActiveGameplayEffectBySourceEffect(e, nil, -1) end) end
  end)
end

return M
