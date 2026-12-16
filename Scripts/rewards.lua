-- Rewards granted by story defeat scripts are listed separately from combat loot.
-- Only their inventory grants are replayed. The story scripts also control quests and saves.
local Find = require('find')
local M = {}

local STORY_REWARDS = {
  BP_Monster_AHua_GuiTouDao = { main = 'GuiTouBlade', props = { 'I_01001' } },
  BP_Monster_ChangHong_P2 = { phantom = 'ThunderSpear' },
  BP_Monster_Danghui = { phantom = 'CaoOuSiXian', props = { 'I_05001' } },
  BP_Monster_DuYanBoss = { phantom = 'DuYanGong', props = { 'TU_06005' } },
  BP_Monster_FemaleVessel_YuDing = { main = 'RenOuYanYueDao', props = { 'K_07001' } },
  BP_Monster_FemaleVessel_YuZan = { phantom = 'CuiXinPiPa', props = { 'I_05004' } },
  BP_Monster_FengXueDaoKe = { main = 'BaiYing' },
  BP_Monster_GuiChai_Red_P2 = { phantom = 'HuoLiuXing' },
  BP_Monster_GuWanYue = { phantom = 'TanLang', props = { 'TU_05001', 'ShaqiHexin' } },
  BP_Monster_HookMan_P2 = { phantom = 'ShachiHook' },
  BP_Monster_HuaQianXIao = { main = 'ChiZheCanJian' },
  BP_Monster_HuaShan_Blue = { phantom = 'JianKeZhaoJiLing', props = { 'K_03004' } },
  BP_Monster_HuaShan_JianOu = { main = 'BaiShanShuangJian', loot = 'Zhengdaodaying.AC_HeavyAttackDamage' },
  BP_Monster_HuoDaoDuiZhang = { props = { 'TU_150012' } },
  BP_Monster_JadeMaskMan = { main = 'JadeDualChakram' },
  BP_Monster_LeiDang_P2 = { phantom = 'TigerCannon' },
  BP_Monster_LionDancer_P2 = { props = { 'I_06004' } },
  BP_Monster_LuanShi = { phantom = 'TieGongZhuQuanTao' },
  BP_Monster_MBossVariants = { phantom = 'XueDiZi' },
  BP_Monster_Maddoctor_Elite = { props = { 'K_05009', 'R_06031' } },
  BP_Monster_MengHua = { main = 'FangHuaXieShan', props = { 'TU_18011', 'TU_14001' } },
  BP_Monster_MuXiaoKui_P2 = { main = 'LuanYing', props = { 'K_05002' } },
  BP_Monster_PengMeng_Axe = { phantom = 'BrutalAxe', props = { 'R_01002' } },
  BP_Monster_PowerMan_P2 = { main = 'Jigsaw' },
  BP_Monster_QiShu_Du = { props = { 'K_08001' } },
  BP_Monster_QiShu_Huo = { props = { 'K_05003' } },
  BP_Monster_QiShu_Lei = { props = { 'K_12001' } },
  BP_Monster_Scavenger = { props = { 'TU_10001', 'K_12002' } },
  BP_Monster_WanJun_JinGua = { phantom = 'JinGua' },
  BP_Monster_WuLengShuang = { main = 'SlitheringSword', props = { 'Item_Piece_001' } },
  BP_Monster_XiaoXue = { props = { 'R_03007' } },
  BP_Monster_YanQianSui = { props = { 'TU_07002', 'I_08002' } },
  BP_Monster_YingMei_RedShadowBoneBlade = { loot = 'XiMeng.001.AC_EvadePhantom' },
  BP_Monster_YouLong_Harpoon = { phantom = 'YouLongCha', loot = 'MeiGuHu.TU_10003' },
  BP_Monster_YouLong_SecondBrother = { phantom = 'YouLongTou' },
  BP_Monster_YuCong = { main = 'CiGuHunDun' },
  BP_Monster_YuCong_FirstTime = { loot = 'Xigu.001.I_01010' },
  BP_Monster_Zhuobi = { phantom = 'ZhuoBiDun' },
  BP_Monster_ZuoShang_P2 = { main = 'ZiMingJian', props = { 'I_17001', 'TU_18008' } },
}

function M.levelOf(boss)
  local ok, level = pcall(function() return boss.AttributeSetBase.Level.CurrentValue end)
  return ok and type(level) == 'number' and math.max(1, math.floor(level)) or 1
end

local function tableAsset(name)
  local path = '/Game/PBZContent/DataTable/' .. name .. '.' .. name
  local dt = StaticFindObject(path)
  if not Find.valid(dt) then
    local ok, asset = pcall(function()
      local K = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
      return K:LoadAsset_Blocking(K:Conv_SoftObjPathToSoftObjRef(K:MakeSoftObjectPath(path)))
    end)
    dt = ok and asset or nil
  end
  if Find.valid(dt) then return dt end
end

local function add(list, id, count, unique)
  if id and id ~= 'None' and id ~= '' and count > 0 then
    list[id] = unique and math.max(list[id] or 0, count) or (list[id] or 0) + count
  end
end

local function roll(entries, collect)
  if not entries then return end
  entries:ForEach(function(_, entry)
    local data = entry:get()
    if math.random() < (data.Probability or 1) then collect(data) end
  end)
end

local function collectLoot(loot, row, enemyLevel, scripted)
  if not row then return end
  local best, level = nil, -1
  row.EntryDatas:ForEach(function(_, entry)
    local e = entry:get()
    if e.EnemyLevel <= enemyLevel and e.EnemyLevel > level then best, level = e, e.EnemyLevel end
  end)
  if not best then return end
  roll(best.LootItems, function(e)
    local lo, hi = e.MinAmount, e.MaxAmount
    add(loot.props, e.ItemID:ToString(), hi > lo and math.random(lo, hi) or lo, scripted)
  end)
  roll(best.Weapons, function(e)
    add(e.IsMainWeapon and loot.main or loot.phantom, e.WeaponID:ToString(), 1, true)
  end)
  roll(best.Medicines, function(e) add(loot.medicines, e.MedicineID:ToString(), 1, true) end)
  roll(best.Accessories, function(e) add(loot.accessories, e.AccessoryID:ToString(), 1, true) end)
end

local function collectStory(loot, row, levelRow, level)
  local entry = STORY_REWARDS[row]
  if not entry then return end
  add(loot.main, entry.main, 1, true)
  add(loot.phantom, entry.phantom, 1, true)
  for _, id in ipairs(entry.props or {}) do add(loot.props, id, 1, true) end
  if entry.loot then collectLoot(loot, levelRow(entry.loot), level, true) end
end

-- A source is a plain Lua snapshot of a defeated replay actor. No UObject is retained.
function M.grant(sources, finalRow, findCombatRow, log)
  if not next(sources) then return end
  local backpack = Find.first('PBZBackPackSubsystem')
  if not Find.valid(backpack) then log('item drops unavailable: backpack not loaded'); return end
  local loot = { main = {}, phantom = {}, props = {}, medicines = {}, accessories = {} }
  local combat = tableAsset('DT_CombatLootDataTable')
  if not combat then log('combat item drops unavailable: loot table not loaded') end
  local levelTable
  local function levelRow(id)
    levelTable = levelTable or tableAsset('DT_LevelLootDataTable')
    return levelTable and levelTable:FindRow(id)
  end
  for row, source in pairs(sources) do
    local ok, err = pcall(function()
      if combat then collectLoot(loot, findCombatRow(source.cls), source.level) end
    end)
    if not ok then log('combat item drops for ' .. row .. ': ' .. tostring(err)) end
  end
  for row, source in pairs(sources) do
    local ok, err = pcall(collectStory, loot, row, levelRow, source.level)
    if not ok then log('scripted item drops for ' .. row .. ': ' .. tostring(err)) end
  end
  -- These branches pay for defeating the entire group, never for killing a single member.
  if finalRow == 'BP_Monster_YuCong_Bing' and sources.BP_Monster_YuCong_Bing
    and sources.BP_Monster_YuCong_HunDun and sources.BP_Monster_YuCong_WuLi then
    add(loot.main, 'CiGuHunDun', 1, true) -- Freezing Chaos, including phase practice
    add(loot.props, 'TU_150022', 1, true) -- Chaos Iron Fragment II
  elseif finalRow == 'BP_Monster_Yuu' and sources.BP_Monster_Yuu and sources.BP_Monster_TieGui then
    add(loot.main, 'LuanYing', 1, true)
    add(loot.main, 'YuuBlade', 1, true)
    add(loot.props, 'K_05002', 1, true)
    add(loot.props, 'TU_02002', 1, true)
  end

  local function weapon(id, normal)
    if backpack:HasWeapon(id, normal) then return false end
    backpack:AddWeaponItem(id, normal, false, false, false)
  end
  local operations = {
    main = function(id) return weapon(id, true) end,
    phantom = function(id) return weapon(id, false) end,
    props = function(id, count) backpack:AddPropsToBackPack(count, id, false) end,
    medicines = function(id) backpack:PushMedicineToInventory(id, false, false) end,
    accessories = function(id) backpack:PushAccessoryToInventory(id, false) end,
  }
  local granted = {}
  for _, kind in ipairs({ 'main', 'phantom', 'props', 'medicines', 'accessories' }) do
    for name, count in pairs(loot[kind]) do
      local id = FName(name)
      if id:ToString() ~= 'None' then
        local ok, result = pcall(operations[kind], id, count)
        if not ok then log('item drop ' .. name .. ': ' .. tostring(result))
        elseif result ~= false then granted[#granted + 1] = name end
      else
        log('item drop ID is unavailable: ' .. name)
      end
    end
  end
  if #granted > 0 then log('replay item drops: ' .. table.concat(granted, ', ')) end
end

return M
