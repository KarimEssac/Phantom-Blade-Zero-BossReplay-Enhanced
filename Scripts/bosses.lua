-- Builds the boss catalogue from the game's own enemy codex table
-- (DT_CodexEnemyDataTable, rows with bIsBoss = true), grouped by region.
local M = {}

-- The quest duel has its own combat class but only the ordinary Iron Mask
-- has a codex row. Keep the two separate for spawning and records.
M.IRONMASK = 'BP_Monster_IronMaskMan_Boss'
local ironmaskNames = {
  en = 'Ironmask Assassin', fr = "Assassin au masque de fer",
  ['zh-Hans'] = '铁面刺客', ['zh-Hant'] = '鐵面刺客',
}

local CODEX = '/Game/PBZContent/DataTable/DT_CodexEnemyDataTable.DT_CodexEnemyDataTable'
local MAPS  = '/Game/PBZContent/DataTable/UI/DT_MapData.DT_MapData'

local function valid(o) return o ~= nil and o:IsValid() end

local textLib
local function locText(flt)
  -- FFlowLocText { Namespace, Key, ValueCache }
  local ok, s = pcall(function() return flt.ValueCache:ToString() end)
  if ok and s and s ~= '' then return s end
  textLib = textLib or StaticFindObject('/Script/Engine.Default__KismetTextLibrary')
  if valid(textLib) then
    local ns, key = '', ''
    pcall(function() ns = flt.Namespace:ToString(); key = flt.Key:ToString() end)
    if key ~= '' then
      local ok2, r = pcall(function()
        local out = {}
        textLib:FindTextInLocalizationTable(ns, key, out, '')
        local t = out.OutText or out[1] or out
        return t:ToString()
      end)
      if ok2 and r and r ~= '' then return r end
      ok2, r = pcall(function() return textLib:TextFromStringTable(FName(ns), key):ToString() end)
      if ok2 and r and r ~= '' and not r:find('<MISSING', 1, true) then return r end
    end
  end
  return nil
end

local function str(v)
  local ok, s = pcall(function() return v:ToString() end)
  return ok and s or ''
end

local function prettyId(rowName)
  return (rowName:gsub('^BP_Monster_', ''):gsub('_', ' '))
end

-- The five pillar encounters share the Bastion, but only the first and last
-- have codex entries. Keep each combat class as its own replay and record.
local masked = 'BP_Monster_MoTian_LongZhu_01'
local full = 'BP_Monster_MoTian'
local trials = {
  { row = masked,                         region = 'XiGu',       area = 'Weeping Creek Valley' },
  -- The middle two combat classes run in reverse numerical order.
  { row = 'BP_Monster_MoTian_LongZhu_03', region = 'FuJiZhiLin', area = 'Crimson Forest' },
  { row = 'BP_Monster_MoTian_LongZhu_02', region = 'MeiGuHu',    area = 'Meigu Lake', before = 'BP_Monster_FengXueDaoKe' },
  { row = 'BP_Monster_MoTian_LongZhu_04', region = 'MeiGuHu',    area = 'Meigu Lake Ice Land' },
  { row = full,                           region = 'XiMeng',     area = 'Mirage Estate' },
}
local iceLabel = { fr = 'glace', ['zh-Hans'] = '冰原', ['zh-Hant'] = '冰原' }

local function groupMoYuan(cat, byRegion, language)
  local first, last = cat.byRow[masked], cat.byRow[full]
  if not (first and last) then return end
  local title = language and language ~= 'en' and last.name or 'Mo Yuan, The Bastion of Mo'
  local group = { id = 'MoYuan', name = title, order = 1000, bosses = {} }
  -- Snapshot the ordinary chapter rosters for All Bosses before adding
  -- the separate Mo Yuan menu. The original codex puts both fights in XiGu.
  local byChapter = {}
  cat.rushRegions = {}
  for _, r in ipairs(cat.regions) do
    for j = #r.bosses, 1, -1 do
      local b = r.bosses[j]
      if b == first or b == last then table.remove(r.bosses, j) end
    end
    local list = { table.unpack(r.bosses) }
    byChapter[r.id] = list
    cat.rushRegions[#cat.rushRegions + 1] = { id = r.id, name = r.name, bosses = list }
  end
  for i, trial in ipairs(trials) do
    local area, chapter = trial.area, byRegion[trial.region]
    if iceLabel[language] and chapter then
      area = chapter.name .. (i == 4 and (' · ' .. iceLabel[language]) or '')
    end
    local name = i == 5 and title or first.name
    local b = { row = trial.row, id = prettyId(trial.row), map = group.id,
      order = i, name = name .. ' · ' .. area }
    group.bosses[i], cat.byRow[b.row] = b, b
    local list = byChapter[trial.region]
    if list then
      local index = #list + 1
      if trial.before then
        for j, other in ipairs(list) do
          if other.row == trial.before then index = j; break end
        end
      end
      table.insert(list, index, b)
    end
  end
  cat.regions[#cat.regions + 1] = group
end

-- Returns { regions = { {id=, name=, order=, bosses={...}} }, byRow = {rowName -> boss} }
function M.build(language)
  local dt = StaticFindObject(CODEX)
  assert(valid(dt), 'Enemy codex table not loaded yet (enter gameplay first)')

  local mapInfo = {}
  local mdt = StaticFindObject(MAPS)
  if valid(mdt) then
    mdt:ForEachRow(function(name, row)
      local id = str(row.MapID); if id == '' then id = tostring(name) end
      mapInfo[id] = { name = locText(row.MapName), order = row.MapOrder or 999 }
    end)
  end

  local regions, byRegion, byRow = {}, {}, {}
  dt:ForEachRow(function(name, row)
    if row.bIsBoss then
      local rowName = tostring(name)
      local mapId = str(row.OwnMapID)
      if mapId == 'ZhuLinGuWu' then return end
      local display = locText(row.EnemyName)
      local hans = str(row.Enemy_CH_Hans_Name)
      local boss = {
        row = rowName,
        map = mapId,
        order = row.DisplayOrder or 0,
        name = display or (hans ~= '' and hans or prettyId(rowName)),
        id = prettyId(rowName),
      }
      byRow[rowName] = boss
      local r = byRegion[mapId]
      if not r then
        local mi = mapInfo[mapId] or {}
        r = { id = mapId, name = mi.name or mapId, order = mi.order or 999, bosses = {} }
        byRegion[mapId] = r
        regions[#regions + 1] = r
      end
      r.bosses[#r.bosses + 1] = boss
    end
  end)
  -- The Blizzard Blademaster has a separate codex map ID. Use the main
  -- lake roster's ID in every language, leaving the actual spawn untouched.
  local blizzard = byRow.BP_Monster_FengXueDaoKe
  local lakeBoss = byRow.BP_Monster_YanQianSui or byRow.BP_Monster_YouLong_Harpoon
  if blizzard and lakeBoss and blizzard.map ~= lakeBoss.map then
    local extra, lake = byRegion[blizzard.map], byRegion[lakeBoss.map]
    for i, boss in ipairs(extra.bosses) do
      if boss == blizzard then table.remove(extra.bosses, i); break end
    end
    if #extra.bosses == 0 then
      byRegion[extra.id] = nil
      for i, r in ipairs(regions) do
        if r == extra then table.remove(regions, i); break end
      end
    end
    local last = 0
    for _, boss in ipairs(lake.bosses) do last = math.max(last, boss.order) end
    blizzard.map, blizzard.order = lake.id, last + 1
    lake.bosses[#lake.bosses + 1] = blizzard
  end
  local mountain = byRegion.DengDingShanDao
  if mountain and not byRow[M.IRONMASK] then
    local kui = byRow.BP_Monster_YanYan_Club
    local boss = {
      row = M.IRONMASK, map = mountain.id, order = kui and kui.order + 0.5 or 999,
      name = ironmaskNames[language] or ironmaskNames.en, id = prettyId(M.IRONMASK),
    }
    byRow[M.IRONMASK] = boss
    mountain.bosses[#mountain.bosses + 1] = boss
  end
  table.sort(regions, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.id < b.id
  end)
  for _, r in ipairs(regions) do
    table.sort(r.bosses, function(a, b) return a.order < b.order end)
  end
  local cat = { regions = regions, byRow = byRow }
  groupMoYuan(cat, byRegion, language)
  return cat
end

-- Fighters that have their own class but no row in the codex.
M.VIRTUAL = {
  [M.IRONMASK] = { path = '/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_IronMaskMan_Boss.BP_Monster_IronMaskMan_Boss_C',
                   like = 'BP_Monster_IronMaskMan' },
  BP_Monster_HookMan = { path = '/PBZCombatAsset/ActorData/Mobs/048_HookMan/BP_Monster_HookMan.BP_Monster_HookMan_C',
                         like = 'BP_Monster_HookMan_P2' },
  BP_Monster_YuCong = { path = '/PBZCombatAsset/ActorData/Mobs/YuCong/BP_Monster_YuCong.BP_Monster_YuCong_C',
                        like = 'BP_Monster_YuCong_P1' },
}
for i = 2, 4 do
  local row = trials[i].row
  M.VIRTUAL[row] = { like = masked, trial = i,
    path = '/PBZCombatAsset/ActorData/Mobs/067_MoTian/' .. row .. '.' .. row .. '_C' }
end

-- Hints and unlocks follow the story slot, even when its class suffix differs.
function M.maskedTrial(row)
  if row == masked then return 1 end
  local v = M.VIRTUAL[row]
  return v and v.trial
end

-- Keep quest actors intact, including when AllowUnmetBosses is enabled.
function M.keepStoryActor(row)
  local v = M.VIRTUAL[row]
  return row == M.IRONMASK or (v ~= nil and v.trial ~= nil)
end

-- Codex row used for names / portraits.
function M.codexRow(rowName)
  local v = M.VIRTUAL[rowName]
  local dt = StaticFindObject(CODEX)
  if not valid(dt) then return nil end
  return dt:FindRow(v and v.like or rowName)
end

-- Fresh soft-class reference from the table each time (never cached across frames).
function M.enemyClassRef(rowName)
  local v = M.VIRTUAL[rowName]
  if v then
    local K = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
    return K:Conv_SoftClassPathToSoftClassRef(K:MakeSoftClassPath(v.path))
  end
  local dt = StaticFindObject(CODEX)
  assert(valid(dt), 'Enemy codex table unavailable')
  local row = dt:FindRow(rowName)
  assert(row, 'Unknown boss row ' .. tostring(rowName))
  return row.EnemyClass
end

function M.nextPhase(cat, rowName, extra)
  local nextRow = extra and extra[rowName]
  if nextRow and (cat.byRow[nextRow] or M.VIRTUAL[nextRow]) then return nextRow end
  local p2 = rowName .. '_P2'
  if cat.byRow[p2] then return p2 end
  return nil
end

return M
