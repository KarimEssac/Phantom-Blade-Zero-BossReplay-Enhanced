-- Per-attempt encounter choices. A nil choice leaves story checks alone.
local M = {}
local Find = require('find')
local LAKE = 'dhy.结局条件.湖心秘密'
local CHIEF = 'BP_Monster_HuaShan_Blue'
local SWORD = 'BP_Monster_HuaShan_JianOu'
local EMEI = '/PBZCombatAsset/ActorData/Mobs/034_EMei/'
M.redRow = 'BP_Monster_EMei_Sword_JianZhen'

function M.hasChoice(row)
  return row == CHIEF or row == 'BP_Monster_LengTu' or row == 'BP_Monster_MengHua'
    or row == 'BP_Monster_YuCong_P1'
end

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

-- Some of the assistance NPCs can miss their exit in a detached replay.
-- Assign each new actor to the summoning wave in which it actually appears.
-- The other three helpers already leave on their own.
local helpers = {
  BP_Monster_HuaShan_Blue_NPC_C = 'Chief Disciple',
  BP_Monster_EMei_Sword_NPC_C = 'Red',
  BP_Monster_LionDancer_P2_NPC_C = 'Lion Dancer',
}
local waves = { Scavenger=1, GuiChai=2, YuBi=3, FemaleDolls=4, LeiDang=5 }

function M.lengSummon(tr, f, name)
  local index = waves[name]
  if not index or tr.startRow ~= 'BP_Monster_LengTu' or f.row ~= tr.startRow
    or tr.support == false or f.deadAt or f.diedEvent then return end
  local last = f.lengWave
  if last and index <= last.index then return end
  -- The hook runs inside AI event dispatch. Only record the transition here.
  f.lengWave = { index=index, name=name, members=last and last.members or {} }
end

-- Use the existing arena scan. Only scalar identities survive the scan, so
-- an actor address reused after a despawn cannot inherit another NPC's exit.
function M.observeLeng(scan, tr, o, cn, dead)
  local helper = helpers[cn]
  if not helper and not cn:match('^BP_Monster_.+_LengTu_C$') and not cn:match('Doll_.*_Stand_C$') then return end
  local addr = o:GetAddress()
  if tr.preChars and tr.preChars[addr] then return end
  local key = o:GetFullName()
  if key:find('_UAID_', 1, true) then return end
  local wave = scan.wave
  local member = wave.members[key]
  if not member or member.addr ~= addr then
    local pos, a = o:K2_GetActorLocation(), tr.arena
    local r = math.max(8000, (tr.wallR or 0) + 300)
    if math.abs(pos.Z-a.z) > 4000 or (pos.X-a.x)^2 + (pos.Y-a.y)^2 > r^2 then return end
    member = { addr=addr, index=wave.index }
    wave.members[key] = member
  end
  if helper then
    scan[#scan+1] = { actor=o, member=member, name=helper }
  elseif member.index == wave.index and not dead(o, true) then
    scan.alive = true
  end
end

function M.finishLengScan(scan, dismiss, log)
  local wave = scan.wave
  -- Require a live puppet first. The gap before the first spawn is not
  -- the end of the wave. A second clear scan allows staggered spawns.
  if scan.alive then
    wave.seen, wave.clear = true, 0
  elseif wave.seen then
    wave.clear = wave.clear + 1
  end
  for _, entry in ipairs(scan) do
    local m = entry.member
    if m.index < wave.index or (wave.clear or 0) >= 2 then
      if not m.dismissed then
        dismiss(entry.actor)
        m.dismissed = true
        log('Leng Tu: dismissed ' .. entry.name .. ' after wave ' .. m.index)
      end
    end
  end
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

-- A failed ability-system read looks like an empty tag list. For Seven-Stars
-- phase two, confirm this fallback with HP before retiring either combatant.
-- The phase row stays SWORD when Red takes over as the last boss.
function M.clearedOnDeath(entry, actor, healthOf)
  if not entry.hadTags then return false end
  if entry.row ~= SWORD and entry.row ~= M.redRow then return true end
  local h = healthOf(actor)
  return h and h.health <= 0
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
