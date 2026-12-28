-- BossReplay for Phantom Blade Zero (UE4SS Lua)
-- Bell menu -> "Replay a boss" -> region -> boss: travel to the boss's real arena and fight a
-- detached copy as often as you like. The copy is spawned through a fresh BP_AISpawner (no
-- spawner ID, death tags, story flow or save component); story triggers around the arena are
-- switched off, saves are vetoed and Dust is restored, so your playthrough is untouched.
local C        = require('config')
local Bosses   = require('bosses')
local Arenas   = require('arenas')
local UI       = require('ui')
local Bell     = require('bellmenu')
local Cut      = require('cutscene')
local Dialog   = require('dialog')
local Arena    = require('arena')
local Records  = require('records')
local Find     = require('find')
-- Each boss's own music (recorded in its own arena): class -> { event=, state=, off= } asset paths.
local okMusic, MusicData = pcall(require, 'music')
if not okMusic or type(MusicData) ~= 'table' then MusicData = {} end

local VERSION = '4.3.7'
local YUCONG_PHASES = { 'BP_Monster_YuCong_P1', 'BP_Monster_YuCong', 'BP_Monster_YuCong_Bing' }

local function log(m) print('[BossReplay] ' .. tostring(m) .. '\n') end
-- (developer step trace: only when the dev harness sets _G.BR_TRACE)
local function trace(m) if rawget(_G, 'BR_TRACE') then print('[BossReplay] [trace] ' .. tostring(m) .. '\n') end end
local function valid(o) return o ~= nil and o:IsValid() end
local function now() return os.clock() end

----------------------------------------------------------------------------- engine helpers
local GS, K, PBZ, ASL
local function libs()
  if not valid(GS) then GS = StaticFindObject('/Script/Engine.Default__GameplayStatics') end
  if not valid(K) then K = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary') end
  if not valid(PBZ) then PBZ = StaticFindObject('/Script/ProjectPBZ.Default__PBZBlueprintFunctionLibrary') end
  if not valid(ASL) then ASL = StaticFindObject('/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary') end
end

-- Objects are never kept across frames: they are looked up again by address (find.lua: by their
-- remembered path, never by walking every object of the game).
local live = Find.get

local function isTemplate(o) return o:GetFullName():find('Default__', 1, true) ~= nil end

-- The local player controller, remembered (one search after each level load).
local pcAddr, pcScanAt
local function controller()
  local pc = pcAddr and live(nil, pcAddr)
  if pc then
    local okL, lp = pcall(function() return pc.Player end)
    if okL and valid(lp) then return pc end
  end
  pcAddr = nil
  local t = now()
  if pcScanAt and t < pcScanAt then return end
  pcScanAt = t + 0.25
  local fallback
  for _, x in ipairs(FindAllOf('BP_PlayerController_C') or {}) do
    if valid(x) and not isTemplate(x) then
      local okL, lp = pcall(function() return x.Player end)
      local local_ = okL and lp ~= nil and lp:IsValid()
      local okP, pawn = pcall(function() return x.Pawn end)
      if local_ and okP and valid(pawn) then pcAddr = Find.keep(x); return x end
      if local_ then fallback = fallback or x end
    end
  end
  if fallback then pcAddr = Find.keep(fallback) end
  return fallback
end

local function player()
  local pc = controller(); if not pc then return nil end
  local p = pc.Pawn
  if valid(p) and p:GetFullName():find('BP_Renewal_Hun', 1, true) then return p, pc end
  return nil, pc
end

-- "<class> /Game/Maps/B02/PBZ_Xigu_WP.PBZ_Xigu_WP:PersistentLevel.X" -> "PBZ_Xigu_WP"
local function levelName()
  local p = player(); if not p then return nil end
  return p:GetFullName():match(' /[^:]-%.([^%.:]+):PersistentLevel')
end

local function health(c)
  local ok, hp = pcall(function() return c:GetHealth() end)
  if ok and type(hp) == 'number' then return hp end
end

-- Set of the gameplay tags a character owns. (HasMatchingGameplayTag always answers false
-- through UE4SS here, so the owned-tag list is read instead.)
local function ownedTags(c)
  libs()
  local set = {}
  if not valid(c) then return set end
  pcall(function()
    local asc = ASL:GetAbilitySystemComponent(c)
    if not valid(asc) then return end
    local cont = asc:BP_GetOwnedGameplayTags()
    for _, p in ipairs(cont.GameplayTags or {}) do
      local ok, n = pcall(function() return p:get().TagName:ToString() end)
      if ok then set[n] = true end
    end
  end)
  return set
end

-- The game's own death tags on the character's ability system, or no health left.
-- Bosses: CharacterState.Dead only (the game's own kill signal, see BossCombatRecorder).
local function deathState(c, bossOnly)
  local tags = ownedTags(c)
  if tags['CharacterState.Dead'] then return 'CharacterState.Dead' end
  if bossOnly then return nil end
  if tags['CharacterState.Dying'] then return 'CharacterState.Dying' end
  local hp = health(c)
  if hp and hp <= 0 then return 'health 0' end
  return nil
end

-- A replay boss must leave no trace: the game's boss records (attempts / kills / best time,
-- written to the account save as soon as a boss fight starts) skip bosses carrying the
-- CharacterType.AI.ExcludeFromBossRecord tag, and bExcludeFromCodex keeps it out of the codex.
local PAL
local function protectBoss(b)
  if not valid(PAL) then PAL = StaticFindObject('/Script/ProjectPBZ.Default__PBZAbilityBlueprintLibrary') end
  local ok = pcall(function() PAL:AddLooseGameplayTag(b, { TagName = FName('CharacterType.AI.ExcludeFromBossRecord') }, false) end)
  pcall(function() b.bExcludeFromCodex = true end)
  return ok and ownedTags(b)['CharacterType.AI.ExcludeFromBossRecord'] == true
end

----------------------------------------------------------------------------- player health lock
-- GE_LockHealth (the game's own effect) raises Health_Min: during a replay you cannot die; reaching
-- the floor is a defeat handled by the mod (no death screen, no lost day, no respawn).
local LOCK_GE = '/PBZCombatAsset/Prototypes/GameplayEffects/GE_LockHealth.GE_LockHealth_C'

local function playerASC(p)
  libs()
  local asc
  pcall(function() asc = ASL:GetAbilitySystemComponent(p) end)
  if valid(asc) then return asc end
end

local function lockClass()
  libs()
  local c = StaticFindObject(LOCK_GE)
  if not valid(c) then pcall(function() c = K:LoadClassAsset_Blocking(K:Conv_SoftClassPathToSoftClassRef(K:MakeSoftClassPath(LOCK_GE))) end) end
  if valid(c) then return c end
end

local function setHealthLock(p, on)
  local asc, ge = p and playerASC(p), lockClass()
  if not (asc and ge) then return false end
  local ok = pcall(function()
    if on then asc:BP_ApplyGameplayEffectToSelf(ge, 1.0, asc:MakeEffectContext())
    else asc:RemoveActiveGameplayEffectBySourceEffect(ge, nil, -1) end
  end)
  return ok
end

-- A character's BasicAttributeSet (its AttributeSetBase property; a search only if it has none).
local function attrSetOf(c)
  if not valid(c) then return nil end
  local ok, a = pcall(function() return c.AttributeSetBase end)
  if ok and valid(a) then return a end
  for _, x in ipairs(FindAllOf('BasicAttributeSet') or {}) do
    local okO, mine = pcall(function() return x:GetOuter():GetAddress() == c:GetAddress() end)
    if okO and mine then return x end
  end
end

-- { health, min, max } of a character's BasicAttributeSet
local function healthOf(c)
  local a = attrSetOf(c); if not a then return nil end
  local r = {}
  pcall(function() r.health = a.Health.CurrentValue; r.min = a.Health_Min.CurrentValue; r.max = a.Health_Max.CurrentValue end)
  if r.health then return r end
end

-- An attribute set through the game's own attribute effect (GE_MA_<name>_1_Override, applied by
-- AttributeUtils): the change goes through the ability system, so the HUD bars follow it.
-- Writing the attribute directly changes the value but not the bars (your health bar stayed
-- empty after a retry until the next hit or potion).
local AMOD = '/PBZCombatAsset/Config/AttributesModifyEffect/GE_MA_%s_1_Override.GE_MA_%s_1_Override'
local OVERRIDE = 3 -- EGameplayModOp::Override
local function overrideAttr(actor, name, v)
  if not (actor and v) then return false end
  local path = string.format(AMOD, name, name)
  local ge = StaticFindObject(path)
  if not valid(ge) then
    libs()
    pcall(function() ge = K:LoadAsset_Blocking(K:Conv_SoftObjPathToSoftObjRef(K:MakeSoftObjectPath(path))) end)
  end
  if not valid(ge) then return false end
  local U = StaticFindObject('/Script/SGameAttributes.Default__AttributeUtils')
  if not valid(U) then return false end
  -- The FGameplayAttribute UE4SS hands out while iterating is only valid inside that callback:
  -- keeping it and using it afterwards crashed the game (UE4SS access violation at fight start).
  local done, ok = false, false
  pcall(function()
    ge.Modifiers:ForEach(function(_, m)
      if done then return end
      done = true
      ok = pcall(function() U:ModifyCharacterAttributeValue(actor, m:get().Attribute, OVERRIDE, v) end)
    end)
  end)
  return ok
end

local function setHealth(p, v)
  if not p then return end
  local a = attrSetOf(p)
  if a then pcall(function() a.Health.BaseValue = v; a.Health.CurrentValue = v end) end -- if the effect is missing
  overrideAttr(p, 'Health', v)
end

-- Full health: the game's own cheat, then the health attribute through the game's effect.
local function fullHeal(p)
  if not p then return end
  pcall(function() local _, pc = player(); if pc and valid(pc.CheatManager) then pc.CheatManager:GM_FullHeal() end end)
  local a = attrSetOf(p)
  local ok, m = pcall(function() return a.Health_Max.CurrentValue end)
  if ok and type(m) == 'number' then setHealth(p, m) end
end

----------------------------------------------------------------------------- labels
local LABELS = {
  en = { entry = 'Replay a boss', back = 'Back', prev = 'Previous page', next = 'Next page (%d/%d)',
    noSpot = 'no safe starting position was found inside the arena',
    chiefAlone = 'Chief Disciple alone', chiefRed = 'Red joins in phase 2',
    solo = 'Fight without allies', allies = 'Fight with allies', inanis = 'Fight with Lady Inanis',
    puppets = 'Respawn allies in phase 3 (Jade Dancer and Iron Fiend)',
    travel = 'Travelling to the arena...', fight = 'Fight: %s', phase = 'Next phase...',
    fell = 'Replay ended.', dust = '+%d Dust', back2 = 'Returning to the bell...',
    noarena = 'No arena found for this boss.', noload = 'the arena did not load', fail = 'Replay failed: %s', phases = '%d phases', onephase = '1 phase',
    vTitle = 'Victory', vBody = '%s defeated.%s\nFight again?\n(No: back to the bell)', vFallback = 'Victory! %s: back to the bell  -  %s: fight again.',
    keys = '%s: restart the fight  -  %s: leave', restart = 'Restarting the fight...',
    dTitle = 'Defeat', dBody = 'Retry the fight against %s?\nOtherwise you go back to the bell.',
    dCheckpoint = 'Retry phase %d against %s with full health and medicines?\nOtherwise you go back to the bell.',
    optHUD = 'Fight HUD', optHits = 'Hit counter: %s',
    optCheckpoint = 'Phase checkpoints: %s',
    ironRisk = 'Quest risk', ironPlay = 'Fight anyway (may block the quest)',
    optDrops = 'Enable item dropping: %s',
    diff = 'Difficulty: %s', diffMult = '  (HP x%s, damage x%s)',
    d_story = 'Story', d_hard = 'Hard', d_veryhard = 'Very hard', d_legend = 'Legendary', d_nightmare = 'Nightmare', d_inferno = 'Inferno', d_abyss = 'Abyss',
    vTime = 'Time: %s', newBest = '  -  New record!', best = '  (best: %s)', prevBest = 'Best: %s  (%s)',
    testerOn = 'Tester mode ON: no damage taken, bosses at low health, no records', testerOff = 'Tester mode OFF',
    qteY = 'Hold  Y / Triangle   (keyboard: E)', qteA = 'Hold  A / Cross   (keyboard: Space)',
    qtePress = 'Press %s', qteRepeat = 'Press %s repeatedly  (%d/%d)',
    opt = 'Options', optIntro = 'Intro cutscenes: %s', optTimer = 'Fight timer: %s', optExec = 'Execution on guard break: %s',
    on = 'On', off = 'Off',
    rushAll = 'Boss rush: all bosses  (%d)', rushRegion = 'Boss rush: %s  (%d bosses)', notMet = 'not met yet', storyRepaired = '%s is back in your story: Boss Replay had removed this boss before you reached it.', notMetToast = 'You have not met %s in your story yet: replaying this boss now could block your story.', rushTag = 'Boss rush %d/%d',
    keepMeds = 'Keep remaining medicines', refillMeds = 'Refill medicines after each boss',
    rushNext = '%s defeated (%s).  Next: %s  (%d/%d)', rushTitle = 'Boss rush complete',
    rushBody = '%d bosses defeated.\nTotal time: %s%s\nBack to the bell.', rushLeft = 'Boss rush ended.',
    hits = 'Hits taken: %d', nohit = 'No hit!', optHitless = 'Hitless (one hit = defeat): %s', hitlessFail = 'Hit taken: hitless attempt failed.',
    chal = 'Challenges', daily = 'Daily challenge: %s  -  %s', random = 'Random boss', pbTimer = 'best %s',
    stats = 'Wins %d / %d attempts', nohitWins = 'No-hit wins: %d',
    recs = 'My records', recLine = '%s   %s   (%d wins)', noRecs = 'No record yet', hitsHud = 'hits %d', modHitless = 'Hitless', modExec = 'Executions',
    optArena = 'Arena: %s', arena_own = "the boss's own", arena_random = 'random', arena_choose = 'chosen each time',
    arenaOwn = "The boss's own arena", arenaRandom = 'Random arena', arenaChoose = 'Choose an arena for %s', arenaPick = 'Fight here',
    arenaIn = 'Arena of %s', medal = 'Medal: %s', medalNew = '  -  New medal!', m_3 = 'Gold', m_2 = 'Silver', m_1 = 'Bronze',
    split = 'Phase %d: %s', splitBest = '  (best %s)',
    endless = 'Endless rush (random bosses until you lose)', endlessItemBest = '   (best: %d)', endlessTag = 'Endless: %d defeated',
    endlessTitle = 'Endless rush over', endlessBody = '%d bosses defeated%s\nTotal time: %s\nBack to the bell.', endlessPrev = '  (best: %d)' },
  fr = { entry = 'Rejouer un boss', back = 'Retour', prev = 'Page précédente', next = 'Page suivante (%d/%d)',
    noSpot = "aucune position de départ sûre dans l’arène",
    chiefAlone = 'Disciple en chef seul', chiefRed = 'Rouge intervient en phase 2',
    solo = 'Combattre sans alliés', allies = 'Combattre avec des alliés', inanis = 'Combattre avec Dame Inanis',
    puppets = 'Faire revenir les deux alliés en phase 3',
    travel = 'Voyage vers l\'arène...', fight = 'Combat : %s', phase = 'Phase suivante...',
    fell = 'Rejouer : combat terminé.', dust = '+%d Poussière', back2 = 'Retour à la cloche...',
    noarena = 'Arène introuvable pour ce boss.', noload = "l'arène ne s'est pas chargée", fail = 'Échec : %s', phases = '%d phases', onephase = '1 phase',
    vTitle = 'Victoire', vBody = '%s vaincu.%s\nRefaire le combat ?\n(Non : retour à la cloche)', vFallback = 'Victoire ! %s : retour à la cloche  -  %s : refaire le combat.',
    keys = '%s : recommencer le combat  -  %s : quitter', restart = 'Le combat recommence...',
    dTitle = 'Défaite', dBody = 'Réessayer le combat contre %s ?\nSinon, retour à la cloche.',
    diff = 'Difficulté : %s', diffMult = '  (PV x%s, dégâts x%s)',
    d_story = 'Histoire', d_hard = 'Difficile', d_veryhard = 'Très difficile', d_legend = 'Légendaire', d_nightmare = 'Cauchemar', d_inferno = 'Enfer', d_abyss = 'Abîme',
    vTime = 'Temps : %s', newBest = '  -  Nouveau record !', best = '  (record : %s)', prevBest = 'Record : %s  (%s)',
    testerOn = 'Mode test ACTIVÉ : aucun dégât subi, boss à peu de vie, pas de records', testerOff = 'Mode test DÉSACTIVÉ',
    qteY = 'Maintenez  Y / Triangle   (clavier : E)', qteA = 'Maintenez  A / Croix   (clavier : Espace)',
    qtePress = 'Appuyez sur %s', qteRepeat = 'Appuyez plusieurs fois sur %s  (%d/%d)',
    opt = 'Options', optIntro = "Cinématiques d'intro : %s", optTimer = 'Chrono du combat : %s', optExec = 'Exécution à la garde brisée : %s',
    on = 'Oui', off = 'Non',
    rushAll = 'Boss rush : tous les boss  (%d)', rushRegion = 'Boss rush : %s  (%d boss)', notMet = 'pas encore rencontré', storyRepaired = "%s revient dans votre histoire : Boss Replay l'avait retiré avant que vous l'atteigniez.", notMetToast = "Vous n'avez pas encore rencontré %s dans votre histoire : le rejouer maintenant pourrait bloquer l'histoire.", rushTag = 'Boss rush %d/%d',
    keepMeds = 'Garder les remèdes restants', refillMeds = 'Refaire le plein de remèdes après chaque boss',
    rushNext = '%s vaincu (%s).  Suivant : %s  (%d/%d)', rushTitle = 'Boss rush terminé',
    rushBody = '%d boss vaincus.\nTemps total : %s%s\nRetour à la cloche.', rushLeft = 'Boss rush abandonné.',
    hits = 'Coups reçus : %d', nohit = 'Aucun coup reçu !', optHitless = 'Sans coup (un coup = défaite) : %s', hitlessFail = 'Touché : tentative sans coup échouée.',
    chal = 'Défis', daily = 'Défi du jour : %s  -  %s', random = 'Boss au hasard', pbTimer = 'record %s',
    stats = 'Victoires %d / %d tentatives', nohitWins = 'Victoires sans coup : %d',
    recs = 'Mes records', recLine = '%s   %s   (%d victoires)', noRecs = 'Aucun record pour le moment', hitsHud = 'coups %d', modHitless = 'Sans coup', modExec = 'Exécutions',
    optArena = 'Arène : %s', arena_own = 'celle du boss', arena_random = 'au hasard', arena_choose = 'au choix à chaque fois',
    dCheckpoint = 'Reprendre la phase %d contre %s avec toute votre santé et vos remèdes ?\nSinon, retour à la cloche.',
    optHUD = 'Affichage du combat', optHits = 'Coups reçus : %s',
    optCheckpoint = 'Points de reprise par phase : %s',
    ironRisk = 'Risque pour la quête', ironPlay = 'Combattre quand même (risque de bloquer la quête)',
    optDrops = 'Butin des boss : %s',
    arenaOwn = "L'arène du boss", arenaRandom = 'Arène au hasard', arenaChoose = 'Choisissez une arène pour %s', arenaPick = 'Combattre ici',
    arenaIn = 'Arène de %s', medal = 'Médaille : %s', medalNew = '  -  Nouvelle médaille !', m_3 = 'Or', m_2 = 'Argent', m_1 = 'Bronze',
    split = 'Phase %d : %s', splitBest = '  (record %s)',
    endless = "Rush sans fin (boss au hasard jusqu'à la défaite)", endlessItemBest = '   (record : %d)', endlessTag = 'Sans fin : %d vaincus',
    endlessTitle = 'Rush sans fin terminé', endlessBody = '%d boss vaincus%s\nTemps total : %s\nRetour à la cloche.', endlessPrev = '  (record : %d)' },
  ['zh-Hans'] = { entry = '重温首领战', back = '返回', prev = '上一页', next = '下一页（%d/%d）',
    noSpot = '战场内未找到安全的起始位置',
    chiefAlone = '单独挑战大师兄', chiefRed = '红衣女剑客在第二阶段参战',
    solo = '无援军', allies = '有援军', inanis = '虚空助战',
    puppets = '第三阶段召唤两位援军',
    travel = '正在前往战场……', fight = '战斗：%s', phase = '下一阶段……',
    fell = '重温已结束。', dust = '+%d 尘', back2 = '正在返回铃铛……',
    noarena = '找不到该首领的战场。', noload = '战场未能加载', fail = '失败：%s', phases = '%d 阶段', onephase = '1 阶段',
    vTitle = '胜利', vBody = '已击败%s。%s\n再战一次？\n（否：返回铃铛）', vFallback = '胜利！%s：返回铃铛  -  %s：再战一次。',
    keys = '%s：重新开始战斗  -  %s：离开', restart = '重新开始战斗……',
    dTitle = '失败', dBody = '再次挑战%s？\n否则返回铃铛。',
    diff = '难度：%s', diffMult = '（生命 x%s，伤害 x%s）',
    d_story = '剧情', d_hard = '困难', d_veryhard = '极难', d_legend = '传奇', d_nightmare = '噩梦', d_inferno = '炼狱', d_abyss = '深渊',
    vTime = '用时：%s', newBest = '  -  新纪录！', best = '（最佳：%s）', prevBest = '最佳：%s（%s）',
    testerOn = '测试模式开启：不受伤害，首领低血量，不记录成绩', testerOff = '测试模式关闭',
    qteY = '按住  Y / 三角键   （键盘：E）', qteA = '按住  A / 叉键   （键盘：空格）',
    qtePress = '按下 %s', qteRepeat = '连续按下 %s  （%d/%d）',
    opt = '选项', optIntro = '开场过场动画：%s', optTimer = '战斗计时：%s', optExec = '破防即可处决：%s',
    on = '开', off = '关',
    rushAll = '连战：全部首领（%d）', rushRegion = '连战：%s（%d 名首领）', notMet = '尚未遇到', storyRepaired = '%s 已回到你的剧情中：Boss Replay 曾在你到达之前移除了这名首领。', notMetToast = '你在剧情中还没有遇到%s：现在重温这名首领可能会卡住剧情。', rushTag = '连战 %d/%d',
    keepMeds = '保留剩余药品', refillMeds = '每击败一名首领后补满药品',
    rushNext = '已击败%s（%s）。下一位：%s（%d/%d）', rushTitle = '连战完成',
    rushBody = '击败了 %d 名首领。\n总用时：%s%s\n返回铃铛。', rushLeft = '连战已结束。',
    hits = '受击次数：%d', nohit = '无伤！', optHitless = '无伤模式（受击即失败）：%s', hitlessFail = '受到攻击：无伤挑战失败。',
    chal = '挑战', daily = '每日挑战：%s  -  %s', random = '随机首领', pbTimer = '最佳 %s',
    stats = '胜利 %d / 尝试 %d', nohitWins = '无伤胜利：%d',
    recs = '我的纪录', recLine = '%s   %s（胜利 %d）', noRecs = '暂无纪录', hitsHud = '受击 %d', modHitless = '无伤', modExec = '处决',
    optArena = '战场：%s', arena_own = '首领原本的战场', arena_random = '随机', arena_choose = '每次选择',
    dCheckpoint = '生命和药品会补满。要重试第%d阶段的%s吗？\n取消则返回铃铛。',
    optHUD = '战斗界面', optHits = '受击次数：%s',
    optCheckpoint = '阶段检查点：%s',
    ironRisk = '可能影响任务', ironPlay = '仍然挑战（可能导致任务无法继续）',
    optDrops = '启用首领物品掉落：%s',
    arenaOwn = '首领原本的战场', arenaRandom = '随机战场', arenaChoose = '为%s选择战场', arenaPick = '在此战斗',
    arenaIn = '%s的战场', medal = '奖牌：%s', medalNew = '  -  新奖牌！', m_3 = '金', m_2 = '银', m_1 = '铜',
    split = '第 %d 阶段：%s', splitBest = '（最佳 %s）',
    endless = '无尽连战（随机首领，直到失败）', endlessItemBest = '（最佳：%d）', endlessTag = '无尽：已击败 %d',
    endlessTitle = '无尽连战结束', endlessBody = '击败了 %d 名首领%s\n总用时：%s\n返回铃铛。', endlessPrev = '（最佳：%d）' },
  ['zh-Hant'] = { entry = '重溫首領戰', back = '返回', prev = '上一頁', next = '下一頁（%d/%d）',
    noSpot = '戰場內未找到安全的起始位置',
    chiefAlone = '單獨挑戰大師兄', chiefRed = '紅衣女劍客在第二階段參戰',
    solo = '無援軍', allies = '有援軍', inanis = '虛空助戰',
    puppets = '第三階段召喚兩位援軍',
    travel = '正在前往戰場……', fight = '戰鬥：%s', phase = '下一階段……',
    fell = '重溫已結束。', dust = '+%d 塵', back2 = '正在返回鈴鐺……',
    noarena = '找不到該首領的戰場。', noload = '戰場未能載入', fail = '失敗：%s', phases = '%d 階段', onephase = '1 階段',
    vTitle = '勝利', vBody = '已擊敗%s。%s\n再戰一次？\n（否：返回鈴鐺）', vFallback = '勝利！%s：返回鈴鐺  -  %s：再戰一次。',
    keys = '%s：重新開始戰鬥  -  %s：離開', restart = '重新開始戰鬥……',
    dTitle = '失敗', dBody = '再次挑戰%s？\n否則返回鈴鐺。',
    diff = '難度：%s', diffMult = '（生命 x%s，傷害 x%s）',
    d_story = '劇情', d_hard = '困難', d_veryhard = '極難', d_legend = '傳奇', d_nightmare = '噩夢', d_inferno = '煉獄', d_abyss = '深淵',
    vTime = '用時：%s', newBest = '  -  新紀錄！', best = '（最佳：%s）', prevBest = '最佳：%s（%s）',
    testerOn = '測試模式開啟：不受傷害，首領低血量，不記錄成績', testerOff = '測試模式關閉',
    qteY = '按住  Y / 三角鍵   （鍵盤：E）', qteA = '按住  A / 叉鍵   （鍵盤：空白鍵）',
    qtePress = '按下 %s', qteRepeat = '連續按下 %s  （%d/%d）',
    opt = '選項', optIntro = '開場過場動畫：%s', optTimer = '戰鬥計時：%s', optExec = '破防即可處決：%s',
    on = '開', off = '關',
    rushAll = '連戰：全部首領（%d）', rushRegion = '連戰：%s（%d 名首領）', notMet = '尚未遇到', storyRepaired = '%s 已回到你的劇情中：Boss Replay 曾在你到達之前移除了這名首領。', notMetToast = '你在劇情中還沒有遇到%s：現在重溫這名首領可能會卡住劇情。', rushTag = '連戰 %d/%d',
    keepMeds = '保留剩餘藥品', refillMeds = '每擊敗一名首領後補滿藥品',
    rushNext = '已擊敗%s（%s）。下一位：%s（%d/%d）', rushTitle = '連戰完成',
    rushBody = '擊敗了 %d 名首領。\n總用時：%s%s\n返回鈴鐺。', rushLeft = '連戰已結束。',
    hits = '受擊次數：%d', nohit = '無傷！', optHitless = '無傷模式（受擊即失敗）：%s', hitlessFail = '受到攻擊：無傷挑戰失敗。',
    chal = '挑戰', daily = '每日挑戰：%s  -  %s', random = '隨機首領', pbTimer = '最佳 %s',
    stats = '勝利 %d / 嘗試 %d', nohitWins = '無傷勝利：%d',
    recs = '我的紀錄', recLine = '%s   %s（勝利 %d）', noRecs = '暫無紀錄', hitsHud = '受擊 %d', modHitless = '無傷', modExec = '處決',
    optArena = '戰場：%s', arena_own = '首領原本的戰場', arena_random = '隨機', arena_choose = '每次選擇',
    dCheckpoint = '生命與藥品會補滿。要重試第%d階段的%s嗎？\n取消則返回鈴鐺。',
    optHUD = '戰鬥介面', optHits = '受擊次數：%s',
    optCheckpoint = '階段檢查點：%s',
    ironRisk = '可能影響任務', ironPlay = '仍然挑戰（可能導致任務無法繼續）',
    optDrops = '啟用首領物品掉落：%s',
    arenaOwn = '首領原本的戰場', arenaRandom = '隨機戰場', arenaChoose = '為%s選擇戰場', arenaPick = '在此戰鬥',
    arenaIn = '%s的戰場', medal = '獎牌：%s', medalNew = '  -  新獎牌！', m_3 = '金', m_2 = '銀', m_1 = '銅',
    split = '第 %d 階段：%s', splitBest = '（最佳 %s）',
    endless = '無盡連戰（隨機首領，直到失敗）', endlessItemBest = '（最佳：%d）', endlessTag = '無盡：已擊敗 %d',
    endlessTitle = '無盡連戰結束', endlessBody = '擊敗了 %d 名首領%s\n總用時：%s\n返回鈴鐺。', endlessPrev = '（最佳：%d）' },
}
-- 'auto' follows the game's text language. The game applies its language setting after the mods
-- are loaded, so it is read from the game's settings (PBZSettingsShared.CultureName) and read again
-- each time the bell menu opens (refreshLang), never from inside a hook.
local autoLang = C.Language == 'auto' or not LABELS[C.Language]
local lang = nil
if not autoLang then lang = C.Language end
local langGen = 0 -- bumped when the language changes: boss / region names are read again
local function cultureToLang(c)
  c = (c or ''):lower()
  if c:sub(1, 2) == 'fr' then return 'fr' end
  if c:sub(1, 2) == 'zh' then
    return (c:find('hant', 1, true) or c:find('tw', 1, true) or c:find('hk', 1, true) or c:find('mo', 1, true)) and 'zh-Hant' or 'zh-Hans'
  end
  return 'en'
end
local function refreshLang()
  if not autoLang then return end
  local c
  pcall(function()
    for _, ss in ipairs(FindAllOf('PBZSettingsShared') or {}) do
      if not ss:GetFullName():find('Default__', 1, true) then
        local v = ss.CultureName:ToString()
        if v and v ~= '' then c = v; break end
      end
    end
  end)
  if not c then
    pcall(function() c = StaticFindObject('/Script/Engine.Default__KismetInternationalizationLibrary'):GetCurrentCulture():ToString() end)
  end
  local new = cultureToLang(c)
  if lang and new ~= lang then langGen = langGen + 1 end
  lang = new
end
local function L()
  if not lang then refreshLang() end
  return LABELS[lang or 'en']
end

-- (a toast that comes during a cutscene waits for its end: never on top of a cutscene)
local function toast(text, secs)
  log(text)
  if Cut.active() then Cut.pendingToast = { text, secs }; return end
  local _, pc = player(); if pc then UI.show(pc, text, secs) end
end

----------------------------------------------------------------------------- movement / streaming
local function fade(toBlack, secs)
  local _, pc = player(); if not pc then return end
  pcall(function()
    local cam = pc.PlayerCameraManager
    if toBlack then cam:StartCameraFade(0, 1, secs or 0.4, { R = 0, G = 0, B = 0, A = 1 }, false, true)
    else cam:StartCameraFade(1, 0, secs or 0.6, { R = 0, G = 0, B = 0, A = 1 }, false, false) end
  end)
end

local function quatYaw(yawDeg) local h = math.rad(yawDeg) / 2; return { X = 0, Y = 0, Z = math.sin(h), W = math.cos(h) } end
local function xform(x, y, z, yaw) return { Translation = { X = x, Y = y, Z = z }, Rotation = quatYaw(yaw or 0), Scale3D = { X = 1, Y = 1, Z = 1 } } end

local function spawnActor(classPath, x, y, z, yaw, setup)
  libs()
  local p = player(); assert(p, 'no player')
  local cls = StaticFindObject(classPath)
  if not valid(cls) then cls = K:LoadClassAsset_Blocking(K:Conv_SoftClassPathToSoftClassRef(K:MakeSoftClassPath(classPath))) end
  assert(valid(cls), 'class not found: ' .. classPath)
  local t = xform(x, y, z, yaw)
  local a = GS:BeginDeferredActorSpawnFromClass(p, cls, t, 1, nil, 0)
  assert(valid(a), 'spawn failed: ' .. classPath)
  if setup then setup(a) end
  GS:FinishSpawningActor(a, t, 0)
  return a
end

-- One downward trace; the impact height or nil. profile = a collision profile name ('Pawn': what a
-- character would stand on), else the visibility channel. (Never read the hit's actor / component:
-- they are weak pointers, and reading one that is gone crashes UE4SS.)
local function traceDown(p, x, y, z0, z1, profile, ignore)
  local hit = {}
  local ok, r = pcall(function()
    if profile then
      return K:LineTraceSingleByProfile(p, { X = x, Y = y, Z = z0 }, { X = x, Y = y, Z = z1 }, FName(profile), false, ignore or {}, 0, hit, true,
        { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }, 0)
    end
    return K:LineTraceSingle(p, { X = x, Y = y, Z = z0 }, { X = x, Y = y, Z = z1 }, 0, false, ignore or {}, 0, hit, true,
      { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }, 0)
  end)
  if ok and r and hit.bBlockingHit and hit.ImpactPoint then return hit.ImpactPoint.Z end
end

-- Ground height under (x, y) near z, or nil when nothing has streamed in yet.
-- Second result: what a character would stand on is lower than the visible surface (water, or a
-- surface it sinks through); third: how much lower. Hunt's arrival spot was a deep pool of his
-- river: you sank, and with the replay's health lock you fell until the engine removed you.
local function groundZ(x, y, z)
  libs()
  local p = player(); if not p then return nil end
  for _, up in ipairs({ 400, 150 }) do
    local surf = traceDown(p, x, y, z + up, z - 3000)
    if surf and surf < z + up - 5 then
      local solid = traceDown(p, x, y, z + up, z - 3000, 'Pawn')
      local depth = solid and (surf - solid) or 3000
      return surf, depth > 50, depth
    end
  end
  return nil
end

-- The floor at a bell's own standing spot: searched from just above it first, so a roof or canopy a
-- few metres over the bell is not taken for the floor (Bell_LYZ_010: you were put on the roof,
-- dropped 4 m and were put back up six times).
local function bellFloor(x, y, z)
  libs()
  local p = player(); if not p then return nil end
  local surf = traceDown(p, x, y, z + 150, z - 3000)
  if surf and surf < z + 145 then return surf end
  return groundZ(x, y, z)
end

local function teleportPlayer(x, y, z, yaw)
  libs()
  local p, pc = player(); if not p then return end
  pcall(function() p.CharacterMovement:StopMovementImmediately() end)
  local placed = PBZ:PBZActorTeleportTo(p, { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = yaw, Roll = 0 }, false, true)
  pcall(function() pc:SetControlRotation({ Pitch = -8, Yaw = yaw, Roll = 0 }) end)
  return placed
end

-- Freeze the player in the air (no gravity) until the destination has fully streamed in.
local function holdPlayer(on)
  local p = player(); if not p then return end
  pcall(function()
    local cm = p.CharacterMovement
    cm:StopMovementImmediately()
    cm:SetMovementMode(on and 5 or 1, 0) -- 5 = Flying, 1 = Walking
  end)
end

local function streamingDone()
  local w = Find.first('WorldPartitionSubsystem')
  if not valid(w) then return true end
  local ok, r = pcall(function() return w:IsAllStreamingCompleted() end)
  return (not ok) or r
end

-- true once the area at st is loaded and has ground; then places the player on it.
-- (the floor must also be solid for a character, not only visible: a bell's floor that had not
-- loaded its collision yet let you drop 11 m when you came back from a replay)
local function settled(st, t, needSolid)
  local g, _, depth = groundZ(st.x, st.y, st.z)
  if needSolid then -- (back at a bell: its own floor, not a roof over it)
    local b = bellFloor(st.x, st.y, st.z)
    if b and (not g or b < g - 50) then
      local solid; pcall(function() libs(); solid = traceDown(player(), st.x, st.y, st.z + 150, st.z - 3000, 'Pawn') end)
      g, depth = b, solid and (b - solid) or 3000
    end
  end
  local solid = g and (not needSolid or (depth or 0) < 120 or t - st.t > 6) -- (waits at most 6 s for it)
  -- (back at a bell: the screen stays black until the area has streamed in, up to 10 s, so its
  -- loading hitches are not seen)
  if (solid and t - st.t > 0.8 and (streamingDone() or t - st.t > (needSolid and 10 or 3))) or t - st.t > (C.StreamTimeout or 45) then
    teleportPlayer(st.x, st.y, (g or st.z) + 95, st.yaw)
    holdPlayer(false)
    return true
  end
  return false
end

----------------------------------------------------------------------------- bells
local BELLS = '/Game/PBZContent/DataTable/UI/DT_BellData.DT_BellData'
local function yawOf(q) return math.deg(math.atan(2 * (q.W * q.Z + q.X * q.Y), 1 - 2 * (q.Y * q.Y + q.Z * q.Z))) end

local function bellLevel(bellId)
  local lvl
  pcall(function() lvl = Find.first('BellManager'):GetLevelNameFromBellID(FName(bellId)):ToString() end)
  return lvl
end

local function bellTarget(bellId)
  local dt = StaticFindObject(BELLS)
  if not valid(dt) or not bellId or bellId == '' or bellId == 'None' then return nil end
  local res
  dt:ForEachRow(function(_, row)
    if not res and row.BellID:ToString() == bellId then
      local t = row.TeleportTransform
      res = { x = t.Translation.X, y = t.Translation.Y, z = t.Translation.Z, yaw = yawOf(t.Rotation) }
    end
  end)
  if res then res.lvl = bellLevel(bellId) end
  return res
end

-- Nearest bell of another level to an arena: the safe landing point for cross-region trips.
local function nearestBell(lvl, a)
  local dt = StaticFindObject(BELLS)
  if not valid(dt) then return nil end
  local best, bestD
  dt:ForEachRow(function(_, row)
    local id = row.BellID:ToString()
    local t = row.TeleportTransform
    local x, y = t.Translation.X, t.Translation.Y
    local d = (x - a.x) ^ 2 + (y - a.y) ^ 2
    if (not bestD or d < bestD) and bellLevel(id) == lvl then
      best, bestD = { id = id, x = x, y = y, z = t.Translation.Z, yaw = yawOf(t.Rotation) }, d
    end
  end)
  return best
end

----------------------------------------------------------------------------- state
local S = {
  recovery = require('recovery'),
  rescue = require('rescue'),
  scaling = require('scaling'),
  bellReturn = require('bellreturn'),
  moyuan = require('moyuan'),
  rewards = require('rewards'),
  encounters = require('encounters'),
  entourage = require('entourage'),
  outlaw = require('outlaw'),
  guardians = require('guardians'),
  soulrend = require('soulrend'),
  hits = require('hits'),
  cat = nil,
  trip = nil,     -- current replay (see startTrip)
  fight = nil,    -- current boss: { row, cls, spawnerAddr, bossAddr, before, startedAt, deadAt, dormant }
  ours = {},      -- boss address -> row, for every boss spawned by this mod
  streamAddr = nil,
  trig = {},      -- trigger actor address -> class list name (collision switched off by us)
  vetoOn = false,
}

local function catalogue()
  L()
  if not S.cat or S.catGen ~= langGen then S.cat = Bosses.build(lang); S.catGen = langGen end
  return S.cat
end

local function bossName(row)
  local ok, cat = pcall(catalogue)
  local v = Bosses.VIRTUAL[row]
  local b = ok and (cat.byRow[row] or (v and cat.byRow[v.like]))
  return b and b.name or row
end

local function nextPhaseOf(row)
  if not C.AutoNextPhase and row ~= YUCONG_PHASES[1] and row ~= YUCONG_PHASES[2] then return nil end
  local ok, n = pcall(Bosses.nextPhase, catalogue(), row, C.ExtraPhases)
  -- a phase continues in the same map
  local function lvlOf(r) local a = Arenas[r]; return a and a.lvl end
  if ok and n and Arenas[n] and lvlOf(n) == lvlOf(row) then return n end
  return nil
end

function S.blazingEdgeEquipped()
  local backpack = Find.first('PBZBackPackSubsystem')
  if not valid(backpack) then return false end
  local ok, equipped = pcall(function()
    -- Blazing Edge keeps Sanguine Reach's inventory ID after soul tempering.
    local id = FName('Long')
    return backpack:IsEquipWeaponsByID(true, id) and backpack:IsWeaponSnapSouled(id, true)
  end)
  return ok and equipped == true
end

function S.yucongAttempt(checkpoint)
  local total = S.blazingEdgeEquipped() and 3 or 2
  local idx = checkpoint and math.min(checkpoint.idx, total) or 1
  return YUCONG_PHASES[idx], idx, total
end

-- One menu entry per fight: a boss with a phase 2 is listed once and starts at phase 1.
local entriesCache, entriesGen = {}, 0
local function bossEntries(region)
  if entriesGen ~= langGen then entriesCache, entriesGen = {}, langGen end
  -- A chapter can have a separate All Bosses roster under the same map ID.
  if entriesCache[region] then return entriesCache[region] end
  local inRegion, isTarget = {}, {}
  for _, b in ipairs(region.bosses) do inRegion[b.row] = true end
  for _, b in ipairs(region.bosses) do
    local n = nextPhaseOf(b.row)
    if n and inRegion[n] and not (C.AlsoOnItsOwn or {})[n] then isTarget[n] = true end
  end
  local list = {}
  for _, b in ipairs(region.bosses) do
    if Arenas[b.row] and not isTarget[b.row] and not (C.Unplayable or {})[b.row] then
      local start = b.row
      for v in pairs(Bosses.VIRTUAL) do
        if C.ExtraPhases[v] == b.row and Arenas[v] then start = v end
      end
      local phases, r, seen = 1, start, { [start] = true }
      while true do
        local n = nextPhaseOf(r)
        if not n or seen[n] then break end
        seen[n] = true
        phases, r = phases + 1, n
      end
      local label = b.name
      if phases > 1 then label = label .. '   ·   ' .. string.format(L().phases, phases) end
      list[#list + 1] = { start = start, row = b.row, name = b.name, label = label, phases = phases, region = region.name }
    end
  end
  entriesCache[region] = list
  return list
end

local function softValid(ref)
  local ok, s = pcall(function() libs(); return K:Conv_SoftObjectReferenceToString(ref):ToString() end)
  return ok and s ~= '' and s ~= 'None'
end

local function showPreview(e, extra)
  if not C.ShowPreview then return end
  if not e then UI.hidePreview(); return end
  local _, pc = player(); if not pc then return end
  local row = Bosses.codexRow(e.row)
  local tex
  if row then
    for _, f in ipairs({ 'HalfBodyTexture', 'HighPrecisionTexture', 'WhiteIcon' }) do
      local ok, r = pcall(function() return row[f] end)
      if ok and r and softValid(r) then tex = r break end
    end
  end
  local sub = e.region .. '   ·   ' .. (e.phases > 1 and string.format(L().phases, e.phases) or L().onephase)
  if extra then sub = sub .. string.char(10) .. extra end
  UI.preview(pc, e.row, tex, e.name, sub)
end

-- Use the live story spawner's exact transform when its cell is loaded (read only). Spawners do
-- not move: the answer is kept for the current world (S.refined, cleared on level load).
local SPAWNER_CLASS = '/SGameAI/Tools/Spawner/BP_AISpawner.BP_AISpawner_C'
local function refineArena(a)
  if not a.id or a.id == 'None' then return a end
  S.refined = S.refined or {}
  local key = a.id .. '@' .. tostring(a.lvl)
  if S.refined[key] then return S.refined[key] end
  local p = player()
  for _, s in ipairs(p and Find.actors(SPAWNER_CLASS, p) or {}) do
    local ok, id = pcall(function() return s.SpawnerID:ToString() end)
    if ok and id == a.id then
      local ok2, r = pcall(function()
        local rc = s.RootComponent
        local l, rot = rc.RelativeLocation, rc.RelativeRotation
        return { lvl = a.lvl, id = a.id, x = l.X, y = l.Y, z = l.Z, yaw = rot.Yaw, cell = a.cell,
          wallR = a.wallR, season = a.season }
      end)
      if ok2 and r then S.refined[key] = r; return r end
    end
  end
  return a
end

-- The arena a phase of a trip is fought in: the boss's own, or the arena picked for the trip
-- (arena option: random or chosen). In a borrowed arena every phase uses that arena's spawn point.
local function arenaOf(tr, row)
  if tr and tr.arenaRow and Arenas[tr.arenaRow] then return Arenas[tr.arenaRow] end
  local a = Arenas[row]
  -- Huangxing explicitly streams his second arena before spawning there.
  if row == 'BP_Monster_MBossVariants' and tr and tr.startRow == 'BP_Monster_MBoss' then
    return tr.mountainFallback and Arenas[tr.startRow] or a
  end
  local b = tr and tr.startRow and row ~= tr.startRow and Arenas[tr.startRow]
  if a and b and ((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 > 15000 ^ 2 or math.abs(a.z - b.z) > 3000) then return b end
  return a
end

local function destroyStreamer()
  local a = live('BP_StreamingActor_C', S.streamAddr)
  if a then pcall(function() a:K2_DestroyActor() end) end
  S.streamAddr = nil
end

local function newStreamer(x, y, z)
  return spawnActor('/Game/PBZContent/UI/Help/BP_StreamingActor.BP_StreamingActor_C', x, y, z, 0)
end

local function spawnStreamer(x, y, z)
  destroyStreamer()
  local ok, a = pcall(newStreamer, x, y, z)
  if ok then S.streamAddr = Find.keep(a) else log('streaming source failed: ' .. tostring(a)) end
end

----------------------------------------------------------------------------- isolation
-- Story encounters start from trigger volumes / flow actors / mob domains around an arena.
-- During a replay their collision is switched off (collision is never saved) and restored after.
-- The actors come from the engine's per-class lists; one that is too far away or not a story
-- trigger is not looked at again for a while (S.trigSeen).
local TRIGGER_CLASSES = {
  { name = 'TriggerBase',     path = '/Script/Engine.TriggerBase' },
  { name = 'Volume',          path = '/Script/Engine.Volume' },
  { name = 'BP_FlowActor_C',  path = '/Game/PBZContent/Blueprint/FlowGraph/FlowActor/BP_FlowActor.BP_FlowActor_C' },
  { name = 'BP_MobDomain_C',  path = '/SGameAI/Tools/MobDomain/BP_MobDomain.BP_MobDomain_C' },
  { name = 'PBZ_MobDomain_C', path = '/Game/RenewalContent/Actors/AI/PBZ_MobDomain.PBZ_MobDomain_C' },
}
local function isStoryTrigger(cn)
  if cn:find('Flowmap', 1, true) then return false end
  return cn:find('Trigger', 1, true) or cn:find('MobDomain', 1, true) or cn:find('FlowActor', 1, true)
end

-- only: index in TRIGGER_CLASSES (one list), or nil for all of them.
local function disableTriggers(a, only)
  if not C.DisableStoryTriggers then return end
  local p = player(); if not p then return end
  local r = C.TriggerRadius or 15000
  local t = now()
  if not S.trigSeen or t - (S.trigSeenAt or 0) > 10 then S.trigSeen, S.trigSeenAt = {}, t end -- cells stream: look again now and then
  for i, tc in ipairs(TRIGGER_CLASSES) do
    if not only or only == i then
      for _, o in ipairs(Find.actors(tc.path, p)) do
        local addr = o:GetAddress()
        if not S.trig[addr] and not S.trigSeen[addr] then
          local ok, l = pcall(function() return o:K2_GetActorLocation() end)
          if ok and l and math.abs(l.X - a.x) < r and math.abs(l.Y - a.y) < r and math.abs(l.Z - a.z) < r then
            local cn = o:GetClass():GetFName():ToString()
            if isStoryTrigger(cn) then
              local was = true
              pcall(function() was = o:GetActorEnableCollision() end)
              if was then
                pcall(function() o:SetActorEnableCollision(false) end)
                S.trig[Find.keep(o)] = tc.name
              end
            else
              S.trigSeen[addr] = true
            end
          else
            S.trigSeen[addr] = true
          end
        end
      end
    end
  end
end

local function restoreTriggers()
  local n = 0
  for addr, list in pairs(S.trig) do
    local o = live(list, addr)
    if o then pcall(function() o:SetActorEnableCollision(true) end); n = n + 1 end
  end
  S.trig = {}
  if n > 0 then log('restored ' .. n .. ' story triggers') end
end

local function saveVeto(on)
  if S.vetoOn == on or (on and not C.BlockSaves) then return end
  local sls = Find.first('PBZSaveLoadSubsystem'); if not valid(sls) then return end
  local ok, e = pcall(function()
    if on then sls:EnterSaveVeto(FName('BossReplay'), 0) else sls:ExitSaveVeto(FName('BossReplay')) end
  end)
  if ok then S.vetoOn = on else log('save veto failed: ' .. tostring(e)) end
end

-- Remove any story (non-replay) boss near the arena. Anything of the replay boss's class that
-- appeared after we spawned it is ours.
-- True if o was spawned by the current replay's spawner (its OwnerSpawnActor / SpawnedAI).
local function fromOurSpawner(o, f)
  if not f or not f.spawnerAddr then return false end
  local yes = false
  pcall(function() local s = o.OwnerSpawnActor; if s and s:IsValid() and s:GetAddress() == f.spawnerAddr then yes = true end end)
  if not yes then
    local sp = live('BP_AISpawner_C', f.spawnerAddr)
    pcall(function() local ai = sp and sp.SpawnedAI; if ai and ai:IsValid() and ai:GetAddress() == o:GetAddress() then yes = true end end)
  end
  return yes
end

-- Characters around the arena, in one pass over the engine's character list (4.0.0 searched the
-- whole game once per boss type, 75 times a second):
--  * a story copy of any boss (the exact class of a boss row) is despawned through its own spawner;
--  * with ClearOtherEnemies, every other monster is cleared unless it belongs to the fight (the
--    boss's companions and summons). all = true clears every monster but the replay bosses (retry).
-- (4.0.0 looked for 'ProjectPBZCharacter', a class this game does not have: no monster was ever
-- cleared.)
local CHAR_CLASS = '/Script/ProjectPBZ.PBZCharacter'
-- The Ironmask quest giver has a different name from the combat variant.
-- Route him through the existing temporary NPC hide/restore path.
local BOSS_CLASS = { BP_NPC_ShaQiGuaiMian_C = Bosses.IRONMASK }
for row in pairs(Arenas) do
  BOSS_CLASS[row .. '_C'] = row
  -- the boss's story NPC (BP_NPC_<name>: Flame standing by his table during his own fight)
  local base = row:match('^BP_Monster_(.+)$')
  if base then BOSS_CLASS['BP_NPC_' .. base .. '_C'] = row end
end

-- Does a monster that is not a replay boss belong to the current fight?
local metInStory -- (defined with the codex guard below)
local function belongsToFight(o, cn, tr)
  local yes = false
  pcall(function() local ow = o:GetOwner(); if ow and ow:IsValid() and S.ours[ow:GetAddress()] then yes = true end end)
  if not yes then pcall(function() local i = o.Instigator; if i and i:IsValid() and S.ours[i:GetAddress()] then yes = true end end) end
  if yes then return true end
  if not tr then return false end
  -- the boss's crew (config Crew: Jing Ye's horse, ...) is part of its fight, wherever it came from
  local crew = C.Crew and C.Crew[tr.startRow or '']
  for _, k in ipairs(crew or {}) do if cn:find(k) then return true end end
  if tr.preChars and tr.preChars[o:GetAddress()] then return false end -- there before the boss: a story monster
  local f = S.fight
  if not f then return true end -- between two phases: newcomers are the fight's
  -- Final Dance requires executing the last disciple. Keep new disciples
  -- beyond 40 m even when neither owner nor instigator identifies the boss.
  if f.row == 'BP_Monster_LionDancer_P2' and cn:match('^BP_Monster_DaTouWaWa_.+_C$') then return true end
  -- the boss's own companion classes (<Boss>_Stand, ...)
  local base = f.cls:gsub('_C$', '')
  if cn:sub(1, #base + 1) == base .. '_' then return true end
  -- spawned with the boss, around it; or, once it fights, near it: its summons
  local boss = f.bossAddr and live(f.cls, f.bossAddr)
  local ok, d = pcall(function()
    local l = o:K2_GetActorLocation()
    local b = boss and boss:K2_GetActorLocation() or { X = tr.arena.x, Y = tr.arena.y }
    return math.sqrt((l.X - b.X) ^ 2 + (l.Y - b.Y) ^ 2)
  end)
  if not ok then return true end
  if now() - (f.startedAt or 0) < 8 and d < 3000 then return true end
  if tr.engagedAt and d < 4000 then return true end
  return false
end

local function sweepArena(a, tr, all)
  local clearOthers = all or (tr and C.ClearOtherEnemies)
  local f = S.fight
  local scan = not all and f and f.lengWave and tr and tr.phase == 'fight'
    and not tr.cut and not tr.playerDead and not f.deadAt and not f.diedEvent and { wave=f.lengWave }
  if not (C.RemoveStoryBosses or clearOthers or scan) then return 0 end
  local p = player(); if not p then return 0 end
  local pAddr = p:GetAddress()
  -- Keep the old 58 m cleanup range unless the actual fight extends farther.
  local r = math.max(5800, (tr and tr.wallR or 0) + 300)
  local crew = tr and C.Crew and C.Crew[tr.startRow or '']
  S.arenaClassNames = S.arenaClassNames or {}
  local classNames = S.arenaClassNames
  local cleared, names = 0, nil
  for _, o in ipairs(Find.actors(CHAR_CLASS, p)) do
    local addr = o:GetAddress()
    if addr ~= pAddr and not S.ours[addr] then
      local class = o:GetClass()
      local classAddr = class:GetAddress()
      local cn = classNames[classAddr]
      if not cn then cn = class:GetFName():ToString(); classNames[classAddr] = cn end
      if scan then
        local ok, err = pcall(S.encounters.observeLeng, scan, tr, o, cn, deathState)
        if not ok then scan.failed = err end
      end
      if not all and f and f.row == S.entourage.xue and not f.fallback and tr
        and cn:match('^BP_Monster_FemaleThug_.+_ForXiaoXue_C$') and not (tr.preChars and tr.preChars[addr]) then
        local l = o:K2_GetActorLocation()
        if (l.X-a.x)^2 + (l.Y-a.y)^2 < 8500^2 and math.abs(l.Z-a.z) < 3500 then f.native = true end
      end
      local row = BOSS_CLASS[cn]
      local story = row and C.RemoveStoryBosses
      -- (a boss that is part of another boss's fight is its crew, not a story copy: Acolyte Hansui
      -- joins the Puppet Scavenger, who waited frozen for him while the mod removed him)
      -- A crew suffix from older configs can also match the boss himself.
      if story and crew and row ~= tr.startRow then
        for _, k in ipairs(crew) do if cn:find(k) then story = false; break end end
      end
      local monster = not row and clearOthers and cn:sub(1, 10) == 'BP_Monster'
      if story or monster then
        local ok, l = pcall(function() return o:K2_GetActorLocation() end)
        local lim = story and 8000 or r
        local inside = ok and l and math.abs(l.X - a.x) < lim and math.abs(l.Y - a.y) < lim and math.abs(l.Z - a.z) < lim
        -- Distant bosses never need a spawner lookup during arena isolation.
        local horse = inside and cn == S.outlaw.horse and tr and tr.startRow == S.outlaw.row
        if horse and not all and f and f.row == S.outlaw.row and f.bossAddr
          and not tr.cut and not f.diedEvent and not f.deadAt then
          local ok, err = pcall(S.outlaw.checkHorse, tr, live(f.cls, f.bossAddr), o, log)
          if not ok and not f.horseWarning then
            f.horseWarning = true
            log('Jing Ye horse check: ' .. tostring(err))
          end
        end
        local mounted = (horse and (not all or (tr.hiddenHorses and tr.hiddenHorses[addr])))
          or (inside and not all and f and f.row == S.outlaw.row and f.bossAddr
            and S.outlaw.linked(o, live(f.cls, f.bossAddr)))
        local helper = false
        if inside and not all and f and S.crew and (f.guardians or f.slots) then
          for _, ally in ipairs(S.crew) do
            if ally.bossAddr == addr or fromOurSpawner(o, ally) then helper = true; break end
          end
        end
        if inside and not mounted and not helper and (not story or not fromOurSpawner(o, f)) then
          if story and cn:sub(1, 7) == 'BP_NPC_' then
            -- (a story NPC can be needed afterwards, a quest giver: hidden for the replay, not despawned)
            S.hiddenNPC = S.hiddenNPC or {}
            if not S.hiddenNPC[addr] then
              S.hiddenNPC[addr] = Find.keep(o)
              pcall(function() o:SetActorHiddenInGame(true); o:SetActorEnableCollision(false) end)
              log('hid the story NPC of ' .. row)
            else
              -- (the story shows it again, a cutscene's own track: a second Blaze stood by the fight)
              pcall(function() if not o.bHidden then o:SetActorHiddenInGame(true); o:SetActorEnableCollision(false) end end)
            end
          elseif story and row == 'BP_Monster_LengTu' and S.trip and S.trip.startRow == row then
            if not f or (f.bossAddr and f.bossAddr ~= addr) then
              Arena.holdLengTu(o)
            end
          elseif story then
            -- (the story's copy of the boss being fought: its stats carry your game difficulty)
            if f and cn == f.cls and S.captureStory then pcall(S.captureStory, f.row, o) end
            if row == S.entourage.xue then
              pcall(function() Find.first('PBZHUDLayout'):UnRegisterBossHPBar(o) end)
            end
            local how = Arena.removeActor(o, false, Bosses.keepStoryActor(row) or not metInStory(row))
            if how and how ~= 'pending' then log('removed story boss ' .. row .. ' (' .. how .. ')') end
          elseif all or not belongsToFight(o, cn, tr) then
            local how = Arena.removeActor(o)
            if how and how ~= 'pending' then
              cleared = cleared + 1
              names = names or {}
              names[cn] = (names[cn] or 0) + 1
            end
          end
        end
      end
    end
  end
  if scan and f.lengWave == scan.wave then
    if scan.failed then
      if not f.lengScanWarning then log('Leng Tu wave scan: ' .. tostring(scan.failed)); f.lengScanWarning = true end
    else
      S.encounters.finishLengScan(scan, Arena.dismissHelper, log)
    end
  end
  if cleared > 0 then
    local l = {}
    for k, n in pairs(names or {}) do l[#l + 1] = k .. (n > 1 and (' x' .. n) or '') end
    log('cleared ' .. cleared .. ' other monster' .. (cleared > 1 and 's' or '') .. ' (' .. table.concat(l, ', ') .. ')')
  end
  return cleared
end

-- removeStoryBosses / isolate: the story side only (used while the arena streams in).
local function removeStoryBosses(a) sweepArena(a, nil, false) end

local function isolate(a)
  disableTriggers(a)
  removeStoryBosses(a)
end

----------------------------------------------------------------------------- codex guard
-- Killing a boss in a replay must not reveal it in the codex. The codex is snapshotted when the
-- trip starts and anything a replay adds is removed again (boss down, before the trip's level
-- transfer saves, and at the end).
local CODEX_SETS = { 'DiscoveredEnemyPaths', 'RevealedEnemyPaths' }
local function softPath(v)
  local s = nil
  pcall(function() s = v.AssetPath.PackageName:ToString() .. '.' .. v.AssetPath.AssetName:ToString() end)
  return s
end

local function codexSnapshot()
  local cs = Find.first('PBZCodexSubsystem'); if not valid(cs) then return nil end
  local snap = { kill = {} }
  for _, f in ipairs(CODEX_SETS) do
    local keys = {}
    local ok = pcall(function() cs[f]:ForEach(function(e) local k = softPath(e:get()); if k then keys[k] = true end end) end)
    if not ok then return nil end
    snap[f] = keys
  end
  pcall(function() cs.EnemyKillMapIDs:ForEach(function(k) local kk = softPath(k:get()); if kk then snap.kill[kk] = true end end) end)
  return snap
end

-- Entries that only a replay created stay hidden for good (the game can reload them from its
-- own data on every level load). The list lives in BossReplay\codex_hidden.txt; an entry leaves
-- it as soon as you kill that boss for real in your playthrough.
local MOD_DIR = (debug.getinfo(1, 'S').source or ''):gsub('^@', ''):gsub(string.char(92), '/'):match('^(.*)/Scripts/[^/]*$')
local HIDDEN_FILE = MOD_DIR and (MOD_DIR .. '/codex_hidden.txt')
local hidden = {}

-- A boss you have met in your story: its codex entry is discovered (entries only a replay created do
-- not count). A boss you have not reached yet is not replayed: a player replayed Bai Chilian early,
-- and at her tree in the story she never came again (config AllowUnmetBosses lifts it).
metInStory = function(row)
  if C.AllowUnmetBosses then return true end
  if row == Bosses.IRONMASK then
    -- The codex has no entry for the duel. Only the hostile dialogue choice
    -- or a victory counts, never meeting an ordinary Iron Mask on the path.
    local mgr = Find.first('EventPipelineManager')
    if not valid(mgr) then return false end
    local ok, fought = pcall(function()
      local prefix = 'Narrative.Dengding.NPC.ShaQiGuaiMian.'
      return mgr:HasTagWithOutSource({ TagName = FName(prefix .. 'Killed') })
        or mgr:HasTagWithOutSource({ TagName = FName(prefix .. 'KillHim') })
    end)
    return ok and fought == true
  end
  -- Trials 2–4 have no codex rows. Read the same trial state as the
  -- LongZhu quest graphs. A discovered final duel also proves all four.
  local variant = Bosses.VIRTUAL[row]
  local trial = variant and variant.trial
  if trial then
    local mgr = Find.first('EventPipelineManager')
    if valid(mgr) then
      local ok, met = pcall(function()
        local function has(tag)
          return mgr:HasTagWithOutSource({ TagName = FName('lz.龙柱.' .. tag .. trial) })
        end
        return has('龙柱试炼完成') or has('战斗胜利') or has('龙柱试炼开启')
      end)
      if ok and met then return true end
    end
    row = 'BP_Monster_MoTian'
  end
  local disc = S.discSet
  if not disc or now() - (S.discAt or 0) > 20 then
    disc = {}
    local cs = Find.first('PBZCodexSubsystem')
    if not valid(cs) then return not trial end
    local ok = pcall(function() cs.DiscoveredEnemyPaths:ForEach(function(e) local k = softPath(e:get()); if k then disc[k] = true end end) end)
    if not ok then return not trial end
    for k in pairs(hidden) do disc[k] = nil end
    S.discSet, S.discAt = disc, now()
  end
  local r, seen = row, {}
  while r and not seen[r] do
    seen[r] = true
    local ok, s = pcall(function() libs(); return K:Conv_SoftClassReferenceToString(Bosses.enemyClassRef(r)):ToString() end)
    if ok and s and (disc[s] or disc[(s:gsub('_C$', ''))]) then return true end
    r = nextPhaseOf(r)
  end
  return false
end

-- Story repair. Before 4.3.0 a replay of a boss you had not reached yet removed the story's own copy
-- through its spawner, and the game saved that spawner as dead: at that point of the story the boss
-- never came (Am012345, Bai Chilian at her tree). A boss you have not met, that Boss Replay has
-- replayed (it has a record) and whose spawner is saved as dead gets that saved state deleted, so the
-- story spawns it again. Config RepairStoryBosses = { 'BP_Monster_...' } forces it for a boss.
S.repairTick = function()
  if S.trip or now() < (S.repairAt or 0) then return end
  S.repairAt = now() + 30
  local lvl = levelName()
  if not lvl then return end
  local sub
  local forced, previous = {}, {}
  for _, r in ipairs(C.RepairStoryBosses or {}) do forced[r] = true end
  for row, later in pairs(C.ExtraPhases or {}) do previous[later] = row end
  for row, a in pairs(Arenas) do
    if not Bosses.keepStoryActor(row) and a.lvl == lvl and a.id and a.id ~= 'None' then
      local first = previous[row] or row
      local replayed = Records.replayed and (Records.replayed(row) or (first ~= row and Records.replayed(first)))
      if forced[row] or forced[first] or (replayed and not metInStory(first)) then
        if not sub then sub = Find.first('SGameAIWorldSubsystem'); if not valid(sub) then return end end
        local ok, spawner = pcall(function() return sub:GetSpawner(FName(a.id)) end)
        if ok and valid(spawner) then
          local checked, dead = pcall(function() return spawner.SpawnerSaveInfo.IsAlive == false and not spawner:IsShouldToSpawn() end)
          if checked and dead then
            local repaired = pcall(function() spawner:DeleteSaveData() end)
            log(string.format('story repair: %s (spawner %s) was saved as dead before you met it: saved state deleted (%s)', row, a.id, tostring(repaired)))
            if repaired then toast(string.format(L().storyRepaired, bossName(row)), 8) end
          end
        end
      end
    end
  end
end

do
  local f = HIDDEN_FILE and io.open(HIDDEN_FILE, 'rb')
  if f then for line in f:lines() do line = line:gsub('%s+$', ''); if line ~= '' then hidden[line] = true end end; f:close() end
end
local function saveHidden()
  if not HIDDEN_FILE then return end
  local f = io.open(HIDDEN_FILE, 'wb'); if not f then return end
  for k in pairs(hidden) do f:write(k, string.char(10)) end
  f:close()
end

local function codexRestore(snap)
  if not snap then return 0 end
  local cs = Find.first('PBZCodexSubsystem'); if not valid(cs) then return 0 end
  local n = 0
  local function removeExtra(container, known)
    for _ = 1, 30 do -- one removal per pass: never reuse an element after the container changed
      local extra
      pcall(function() container:ForEach(function(e) if not extra then local v = e:get(); local k = softPath(v); if k and not known[k] then extra = v end end end) end)
      local key = extra and softPath(extra)
      if not extra or not pcall(function() container:Remove(extra) end) then return end
      n = n + 1
      if key and not hidden[key] then hidden[key] = true; saveHidden() end
    end
  end
  for _, f in ipairs(CODEX_SETS) do
    local okC, c = pcall(function() return cs[f] end)
    if okC and c and snap[f] then removeExtra(c, snap[f]) end
  end
  local okM, m = pcall(function() return cs.EnemyKillMapIDs end)
  if okM and m then removeExtra(m, snap.kill) end
  if n > 0 then
    log('codex restored (' .. n .. ' replay entr' .. (n == 1 and 'y' or 'ies') .. ' removed)')
    if S.trip then S.trip.codexTouched = true end
  end
  return n
end

local hideAt = 0
local function tickCodexHidden()
  if not next(hidden) then return end
  -- (only for a minute after a level load or a replay, when the game puts entries back: run every
  -- 3 s for good, it walked the whole codex all game long)
  if now() > (S.codexHideUntil or 0) then return end
  local t = now(); if t - hideAt < 3 then return end
  hideAt = t
  local cs = Find.first('PBZCodexSubsystem'); if not valid(cs) then return end
  local n = 0
  for _, f in ipairs({ 'DiscoveredEnemyPaths', 'RevealedEnemyPaths', 'EnemyKillMapIDs' }) do
    local okC, c = pcall(function() return cs[f] end)
    if okC and c then
      for _ = 1, 30 do
        local hit
        pcall(function() c:ForEach(function(e) if not hit then local v = e:get(); local k = softPath(v); if k and hidden[k] then hit = v end end end) end)
        if not hit or not pcall(function() c:Remove(hit) end) then break end
        n = n + 1
      end
    end
  end
  if n > 0 then log('codex: hid ' .. n .. ' entr' .. (n == 1 and 'y' or 'ies') .. ' that only replays created') end
end

----------------------------------------------------------------------------- dust guard
-- A replay must not change your Dust: snapshot it on arrival, put it back during/after.
local function getDust()
  local p = player(); if not p then return nil end
  local ok, v = pcall(function() return p.ConsciousnessDust end)
  if ok and type(v) == 'number' then return v end
end

local function restoreDust(force)
  local tr = S.trip; if not tr then return end
  local p = player(); if not p then return end
  -- a replay never costs a day: put back any day lost since the trip started
  if tr.days0 then
    pcall(function()
      local d = p.RemainingDays
      if d and d > 0 and d < tr.days0 then p.RemainingDays = tr.days0; log(string.format('remaining days restored %d -> %d', d, tr.days0)) end
    end)
  end
  if not tr.dustBase or C.GiveCurrency then return end
  local cur = getDust(); if not cur then return end
  if cur > tr.dustBase or (force and cur ~= tr.dustBase and cur > 0) then
    pcall(function() p.ConsciousnessDust = tr.dustBase; p:CompleteUpdateDustNum() end)
    log(string.format('dust restored %d -> %d', cur, tr.dustBase))
  end
end

----------------------------------------------------------------------------- rewards (optional)
local function lootRowFor(cls)
  local dt = StaticFindObject('/Game/PBZContent/DataTable/DT_CombatLootDataTable.DT_CombatLootDataTable')
  if not valid(dt) then return nil end
  libs()
  local found
  dt:ForEachRow(function(_, row)
    if found then return end
    local ok, p = pcall(function() return K:Conv_SoftClassReferenceToString(row.NPCClass):ToString() end)
    if ok and p:sub(-#cls - 1) == '.' .. cls then found = row end
  end)
  return found
end

local function dustFor(cls, level)
  local row = lootRowFor(cls); if not row then return 0 end
  local best, bestLvl = nil, -1
  row.EntryDatas:ForEach(function(_, e)
    local d = e:get()
    if d.EnemyLevel <= (level or 1) and d.EnemyLevel > bestLvl then best, bestLvl = d, d.EnemyLevel end
  end)
  if not best then return 0 end
  local total = 0
  best.LootDusts:ForEach(function(_, e)
    local d = e:get()
    if math.random() <= (d.Probability or 1) then
      local lo, hi = d.MinDust or 0, d.MaxDust or 0
      total = total + ((hi > lo) and math.random(lo, hi) or lo)
    end
  end)
  return math.floor(total * (C.CurrencyMultiplier or 1))
end

local function giveDust(amount)
  if amount <= 0 then return end
  local p = player(); if not p then return end
  local ok, e = pcall(function() p:ChangeDustNum(true, amount) end)
  if ok then toast(string.format(L().dust, amount), 4) else log('ChangeDustNum failed: ' .. tostring(e)) end
end

local function lootComponent(boss)
  local comp
  pcall(function()
    local comps = boss:K2_GetComponentsByClass(StaticFindObject('/Script/Engine.ActorComponent'))
    local function check(c) if c and c:GetClass():GetFName():ToString() == 'BP_NPCLootComp_C' then comp = c end end
    if type(comps) == 'table' then for _, c in ipairs(comps) do check(c.get and c:get() or c) end
    else comps:ForEach(function(_, c) check(c:get()) end) end
  end)
  return comp
end

-- Suppress the story loot component. Pay replay rewards only after the appropriate win.
local function handleLoot(boss, fight, participant)
  local tr = S.trip
  if C.GiveCurrency or (tr and tr.dropSources) then participant.lootLevel = S.rewards.levelOf(boss) end
  if tr and tr.dropSources then
    fight.dropSources = fight.dropSources or {}
    fight.dropSources[participant.row] = { cls = participant.cls, level = participant.lootLevel }
  end
  local comp = lootComponent(boss)
  if comp then pcall(function() comp:K2_DestroyComponent(boss) end) end
end

----------------------------------------------------------------------------- difficulty
-- Replay difficulty, chosen at the top of the region list and kept in BossReplay\difficulty.txt.
-- The boss keeps the game's own stats (game difficulty included); a harder level multiplies
-- its HP, damage and poise through the game's attribute utility (AttributeUtils).
local DIFF_DEFAULT = {
  { id = 'story',    hp = 1, dmg = 1,   poise = 1 },
  { id = 'hard',     hp = 2, dmg = 1.5, poise = 1.5 },
  { id = 'veryhard', hp = 3, dmg = 2,   poise = 2 },
  { id = 'legend',   hp = 5, dmg = 3,   poise = 3 },
  { id = 'nightmare', hp = 8, dmg = 4,  poise = 5 },
  { id = 'inferno',  hp = 12, dmg = 6, poise = 8 },
  { id = 'abyss',    hp = 20, dmg = 8, poise = 12 },
}
local DIFF_FILE = MOD_DIR and (MOD_DIR .. '/difficulty.txt')

-- Options switched in game (region list -> Options), kept in BossReplay\options.txt as
-- "name=on/off" lines; config.lua gives the starting values.
local OPT_FILE = MOD_DIR and (MOD_DIR .. '/options.txt')
-- arena = 'own' (the boss's own arena), 'random' (any boss's arena) or 'choose' (picked after the boss)
local ARENA_MODES = { own = true, random = true, choose = true }
local OPT = { intro = C.PlayIntroCutscenes ~= false, timer = C.ShowTimer ~= false, exec = C.ExecuteOnGuardBreak == true,
  hits = C.ShowHits ~= false, hitless = C.HitlessMode == true, checkpoint = C.PhaseCheckpoints == true,
  drops = false,
  arena = ARENA_MODES[C.ArenaMode] and C.ArenaMode or 'own' }

function S.checkpointFor(tr)
  if OPT.checkpoint and (tr.idx or 1) > 1 and not (S.rush and S.rush.endless) then
    return { row = tr.row, idx = tr.idx, drops = tr.dropSources }
  end
end

function S.defeatBody(row, checkpoint)
  if checkpoint then return string.format(L().dCheckpoint, checkpoint.idx, bossName(row)) end
  return string.format(L().dBody, bossName(row))
end

function S.clearRevives(tr, pawn)
  if not (tr and tr.revives and pawn and pawn:GetAddress() == tr.pawnAddr) then return end
  S.recovery.clearRevives(playerASC(pawn), tr.revives)
  tr.revives = nil
end

function S.refillMedicine(tr)
  local ok, detail = S.recovery.refillMedicine()
  if not ok then log('retry medicine refill failed: ' .. tostring(detail))
  elseif detail then log('retry medicines: ' .. detail) end
  -- The last animation or a closing dialog can update the HUD after the refill.
  -- Reconcile once during retry grace, never in another attempt or after travel.
  local request = {}
  tr.medicineRequest = request
  ExecuteInGameThreadWithDelay(250, function()
    if S.trip ~= tr or S.mapBusy or tr.phase ~= 'fight' or tr.medicineRequest ~= request then return end
    local p = player()
    if not p or p:GetAddress() ~= tr.pawnAddr then return end
    local synced, why = S.recovery.refillMedicine(true)
    if not synced then log('retry medicine refresh failed: ' .. tostring(why)) end
  end)
end

do
  local f = OPT_FILE and io.open(OPT_FILE, 'rb')
  if f then
    local hasHits = false
    for line in f:lines() do
      local k, v = line:match('^(%w+)%s*=%s*(%w+)')
      if k == 'hits' then hasHits = true end
      if k == 'arena' then if ARENA_MODES[v] then OPT.arena = v end
      elseif k and OPT[k] ~= nil then OPT[k] = (v == 'on') end
    end
    f:close()
    -- In old settings timer=off hid the entire overlay.
    if not hasHits and not OPT.timer then OPT.hits = false end
  end
end
local function saveOptions()
  local f = OPT_FILE and io.open(OPT_FILE, 'wb'); if not f then return end
  for _, k in ipairs({ 'intro', 'timer', 'hits', 'exec', 'hitless', 'checkpoint', 'drops' }) do f:write(k, '=', OPT[k] and 'on' or 'off', string.char(10)) end
  f:write('arena=', OPT.arena, string.char(10))
  f:close()
end
Records.init(MOD_DIR)
local function diffLevels() return (type(C.DifficultyLevels) == 'table' and #C.DifficultyLevels > 0) and C.DifficultyLevels or DIFF_DEFAULT end
local diffId
do
  local f = DIFF_FILE and io.open(DIFF_FILE, 'rb')
  if f then diffId = (f:read('*l') or ''):gsub('%s+', ''); f:close() end
  if not diffId or diffId == '' then diffId = C.Difficulty or 'story' end
end
local function currentDiff()
  if S.daily and S.daily.diff then return S.daily.diff end
  if S.rush and S.rush.difficulty then return S.rush.difficulty end
  local lv = diffLevels()
  for _, d in ipairs(lv) do if d.id == diffId then return d end end
  return lv[1]
end
local function diffName(d) return L()['d_' .. d.id] or d.name or d.id end
local function fmtMult(x) local s = string.format('%.2f', x):gsub('0+$', ''):gsub('%.$', ''); return s end
local function cycleDiff()
  local lv, cur = diffLevels(), currentDiff()
  local nxt = lv[1]
  for i, d in ipairs(lv) do if d == cur then nxt = lv[i % #lv + 1] end end
  diffId = nxt.id
  if DIFF_FILE then local f = io.open(DIFF_FILE, 'wb'); if f then f:write(diffId, string.char(10)); f:close() end end
  log('replay difficulty: ' .. diffId)
end

-- FGameplayAttribute values, read from the game's combat config maps (they hold every one we need).
-- Calls fn(name, attr) once for each wanted attribute name, from inside the iteration that reads
-- it (the struct is only valid during that callback; it is never kept). Returns the names found.
local function withAttributes(wanted, fn)
  local done = {}
  local function visit(k)
    local a = k:get()
    local n = a.AttributeName:ToString()
    if wanted[n] and not done[n] then done[n] = true; pcall(fn, n, a) end
  end
  for _, cfg in ipairs(FindAllOf('PDA_GlobalCombatConfig_C') or {}) do
    pcall(function() cfg['Global Mob Attribute Modifiers']:ForEach(function(k) pcall(visit, k) end) end)
    pcall(function() cfg['Difficulty Settings By Mob Type']:ForEach(function(_, v) v:get().AttributeModifiers:ForEach(function(k) pcall(visit, k) end) end) end)
  end
  return done
end

-- Your game difficulty (and New Game+) is applied by the game to the bosses its story spawns, not
-- to a replay's own boss: on Hellwalker the replayed bosses had far less health and poise than in the
-- story (townnet). The story's copy of a boss, met in its arena, carries those stats: they are kept
-- per boss (BossReplay\story_stats.txt) and the replay boss gets the same, before the replay's own
-- difficulty multiplies them.
do
  S.storyStats = {}
  local f = MOD_DIR and io.open(MOD_DIR .. '/story_stats.txt', 'rb')
  if f then
    for line in f:lines() do
      local row, hp, poise, atk, satk = line:match('^(%S+)%s*=%s*([%d.]+),([%d.]+),([%d.]+),([%d.]+)')
      if row then S.storyStats[row] = { hp = tonumber(hp), poise = tonumber(poise), atk = tonumber(atk), satk = tonumber(satk) } end
    end
    f:close()
  end
end
-- (fields of S, not locals: the main chunk is at Lua's limit of 200)
S.statsOf = S.scaling.stats

-- These four attributes have individual override effects as well as
-- entries in the global combat config. Either source can load first.
function S.writeStat(actor, name, value)
  if overrideAttr(actor, name, value)
    and math.abs(actor.AttributeSetBase[name].CurrentValue-value) <= math.max(0.001,value*0.00001) then return true end
  local u = StaticFindObject('/Script/SGameAttributes.Default__AttributeUtils')
  if not valid(u) then return false end
  local applied = false
  withAttributes({[name]=true}, function(_, attr)
    u:ModifyCharacterAttributeValue(actor, attr, OVERRIDE, value)
    applied = true
  end)
  return applied
end

local function scaleBoss(b, entry)
  local f = S.fight
  entry = entry or (f and f.bossAddr == b:GetAddress() and f) or {}
  if entry.body or entry.down or entry.deadAt or entry.diedEvent then return end
  local d = currentDiff()
  entry.scaleAt = now() + 0.15
  if entry.story == nil then
    entry.story = (entry == f and entry.row ~= S.entourage.xue and S.storyStats[entry.row]) or false
  end
  local story = entry.story
  if entry.row == S.outlaw.row and story and not S.outlaw.validStats(story, entry.base or S.statsOf(b)) then
    entry.story, story = false, nil
  end
  local tester = S.tester and (C.TesterBossHealth or 0.15)
  local ok, ready = pcall(S.scaling.apply, entry, b, d, story, tester, S.writeStat)
  if ok and ready then
    entry.scaleAt = now() + 0.6
    if not entry.scaled and entry == f and (story or d.id ~= 'story') then
      log(string.format('difficulty %s: %s, max HP %.1f', d.id, entry.row, entry.targets.hp))
    end
    entry.scaled = true
  elseif not entry.scaleWarned and now() - (entry.startedAt or now()) > 3 then
    entry.scaleWarned = true
    log('waiting for boss attributes: ' .. tostring(entry.row) .. (ok and '' or ' ' .. tostring(ready)))
  end
  return ok and ready
end

-- the story's copy of the fight's boss, seen in its arena: its stats are kept, and given to the
-- replay boss already there
S.captureStory = function(row, o)
  -- The story spawns short-lived bodies with a fraction of Xue's full stats.
  if row == S.entourage.xue then return end
  local v = S.statsOf(o); if not v then return end
  local fi = S.fight
  if row == S.outlaw.row and not S.outlaw.validStats(v, fi and fi.base) then return end
  local old = S.storyStats[row]
  S.storyStats[row] = v
  if not old or math.abs(old.hp - v.hp) > 1 or math.abs(old.poise - v.poise) > 1 then
    local f = MOD_DIR and io.open(MOD_DIR .. '/story_stats.txt', 'wb')
    if f then
      for r, x in pairs(S.storyStats) do f:write(string.format('%s=%.1f,%.1f,%.2f,%.2f', r, x.hp, x.poise, x.atk, x.satk), string.char(10)) end
      f:close()
    end
  end
  if row == S.outlaw.row and (not S.trip or S.trip.phase ~= 'settle') then return end
  if fi and fi.row == row and not fi.sampledStory and fi.cls == row .. '_C' then
    local b = live(fi.cls, fi.bossAddr)
    if b then
      fi.story, fi.sampledStory = v, true
      scaleBoss(b, fi)
    end
  end
end

-- Option "execution on guard break": the boss's execution threshold while its guard is broken
-- (ExecutionTargetBreakHealthThreshold, the health below which the game offers the execution)
-- is raised so the execution is offered at any health once the guard breaks.
local function allowExecution(b)
  if not OPT.exec then return end
  local U = StaticFindObject('/Script/SGameAttributes.Default__AttributeUtils')
  if not valid(U) then return end
  local cur, target, ok = nil, 1.0, false
  local found = withAttributes({ ExecutionTargetBreakHealthThreshold = true }, function(_, attr)
    pcall(function() cur = U:GetCharacterAttributeValue(b, attr) end)
    -- a ratio (0..1) in the game's data; an absolute value would be above 1
    if type(cur) == 'number' and cur > 1.0 then
      pcall(function() target = b.AttributeSetBase.Health_Max.CurrentValue end)
    end
    ok = pcall(function() U:ModifyCharacterAttributeValue(b, attr, OVERRIDE, target) end)
  end)
  if not found.ExecutionTargetBreakHealthThreshold then log('execution option: attribute not found'); return end
  log(string.format('execution on guard break: threshold %s -> %s (%s)', tostring(cur), tostring(target), ok and 'ok' or 'failed'))
end

----------------------------------------------------------------------------- boss music
-- Some arenas' music volumes switch gameplay music off for their boss fights
-- (DisableGameplayMusicInThisCombat) because the story flow plays that fight's music. A replay has
-- no story flow, so the music went silent (Bai Chilian phase 2). The boss's own state from that
-- volume (SpecificMusicState_InCombat, matched by SpecificEnemyNames) is set on the music instead,
-- and its outro state when the last phase goes down.
local function musicSubsystem() return Find.first('MusicSubsystem') end

-- { event, state, off, disable, name } for the boss class around arena a, or nil.
-- a = nil: any loaded volume of the level (a boss fought in another boss's arena).
local function bossMusicEntry(a, cls)
  if not cls then return nil end
  local cn = cls:gsub('_C$', ''):lower()
  local best
  for _, v in ipairs(Find.actors('/Script/ProjectPBZ.PBZMusicVolume', player())) do
    if not isTemplate(v) then
      local ok, l = pcall(function() return v:K2_GetActorLocation() end)
      if ok and l and (not a or (l.X - a.x) ^ 2 + (l.Y - a.y) ^ 2 < 15000 ^ 2) then
        local names = {}
        pcall(function() v.SpecificEnemyNames:ForEach(function(_, e) names[#names + 1] = e:get():ToString() end) end)
        for i, n in ipairs(names) do
          local ln = n:lower()
          if n ~= 'None' and cn:find(ln, 1, true) then
            -- "P2" / "P3" entries name a later phase: they win over the boss's base name
            local score = #n
            if ln:match('^p%d$') and cn:match('_' .. ln .. '$') then score = 1000 end
            if not best or score > best.score then best = { v = v, i = i, name = n, score = score } end
          end
        end
      end
    end
  end
  if not best then return nil end
  local e = { name = best.name }
  local v, i = best.v, best.i
  pcall(function() e.event = v.SoundEvent end)
  pcall(function() v.SpecificMusicState_InCombat:ForEach(function(k, x) if k == i then e.state = x:get() end end) end)
  pcall(function() v.SpecificMusicState_OffCombat:ForEach(function(k, x) if k == i then e.off = x:get() end end) end)
  pcall(function() v.DisableGameplayMusicInThisCombat:ForEach(function(k, x) if k == i then e.disable = x:get() end end) end)
  -- the arena's own calm music (for a last phase without an "after the fight" state: Hunt's P2)
  pcall(function() local c = v.NoEnemyStateValue; if not valid(c) then c = v.StateValue end; if valid(c) then e.calm = c end end)
  return e
end

local function bossMusic(tr, f, ending, force)
  if S.musicFixOff or not (tr and f) then return end
  local variant = Bosses.VIRTUAL[f.row]
  local musicClass = variant and variant.trial and (variant.like .. '_C') or f.cls
  local e = bossMusicEntry(tr.arena, musicClass)
  -- in another boss's arena: the boss's own music, from its volume wherever it is loaded, else
  -- from the music recorded in its own arena (music.lua)
  if tr.arenaRow and not e then e = bossMusicEntry(nil, musicClass) end
  if tr.arenaRow and not e and MusicData[musicClass] then
    local d = MusicData[musicClass]
    local function asset(path)
      if not path or path == '' then return nil end
      local o = StaticFindObject(path)
      if not valid(o) then libs(); pcall(function() o = K:LoadAsset_Blocking(K:Conv_SoftObjPathToSoftObjRef(K:MakeSoftObjectPath(path))) end) end
      return valid(o) and o or nil
    end
    e = { name = f.cls, event = asset(d.event), state = asset(d.state), off = asset(d.off), disable = true }
    if not e.state then e = nil end
  end
  -- (force: after a cutscene skipped by hand the game plays nothing any more, even for fights whose
  -- music it normally starts itself)
  if not (e and (e.disable or tr.arenaRow or force)) then return end -- the game plays this fight's music itself
  local ms = musicSubsystem(); if not ms then return end
  local st; if ending then st = e.off else st = e.state end
  if ending and not valid(st) then st = e.calm end -- (Hunt's phase 2 has no outro state: his music kept playing)
  if not valid(st) then return end
  local ok
  if ending then ok = pcall(function() ms:SetMusicState(st, 1, true) end)
  else ok = pcall(function() ms:PlayMusicAndSetState(e.event, st, 1, true) end) end
  log(string.format('boss music (%s): %s%s', e.name, st:GetFName():ToString(), ok and '' or ' failed'))
  if ok then S.music = { state = st:GetFName():ToString(), ending = ending == true } end
end

-- Back from a replay whose boss music the mod started: the music of the area you are in again.
local function calmMusic()
  if not S.music then return end
  S.music = nil
  local ms = musicSubsystem(); if not ms then return end
  pcall(function()
    local v = ms:GetHighestPriorityMusicVolume()
    local st = v.NoEnemyStateValue; if not valid(st) then st = v.StateValue end
    if valid(st) then ms:SetMusicState(st, 1, true); log('area music: ' .. st:GetFName():ToString()) end
  end)
end

----------------------------------------------------------------------------- fight
-- A boss's troop that the story spawns through its encounter (config CrewSpawn: the six white
-- disciples of the Seven-Stars Formation, never there in a replay): our own spawners behind the
-- boss once its intro is over. on = false: removed (the fight is over or restarts).
function S.removeHelper(c)
  local sp = live('BP_AISpawner_C', c.sp or c.spawnerAddr)
  if sp then
    if c.spawnerAddr and not c.bossAddr then pcall(function() sp:CancelPendingSpawn() end) end
    pcall(function() local ai = sp.SpawnedAI; if valid(ai) then Arena.removeActor(ai, true) end end)
    pcall(function() sp:K2_DestroyActor() end)
  elseif c.bossAddr then
    local actor = live(c.cls, c.bossAddr)
    if actor then pcall(Arena.removeActor, actor, true) end
  end
  if c.bossAddr then S.ours[c.bossAddr] = nil end
end

local function crewSpawn(on, f)
  if not on then
    for _, c in ipairs(S.crew or {}) do S.removeHelper(c) end
    S.crew = nil
    return
  end
  local cfg = C.CrewSpawn and C.CrewSpawn[f.row]
  if not cfg or S.crew then return end
  S.crew = {}
  local a = f.arena
  libs()
  local ref = K:Conv_SoftClassPathToSoftClassRef(K:MakeSoftClassPath(cfg.cls))
  local gz = groundZ(a.x, a.y, a.z) or a.z
  local n, r, arc = cfg.n or 1, cfg.r or 500, cfg.arc or 30
  for i = 1, n do
    local yaw = math.rad((a.yaw or 0) + 180 + (i - (n + 1) / 2) * arc)
    local x, y = a.x + math.cos(yaw) * r, a.y + math.sin(yaw) * r
    local z = (groundZ(x, y, gz) or gz) + 60
    local ok, sp = pcall(spawnActor, SPAWNER_CLASS, x, y, z, a.yaw, function(s) s.ShouldSpawn = false end)
    if ok and sp then
      pcall(function() sp:BeginAsyncSpawn(ref, xform(x, y, z, a.yaw), true) end)
      S.crew[#S.crew + 1] = { sp = Find.keep(sp) }
    end
  end
  log(string.format('the boss\'s troop joins: %d x %s', #S.crew, cfg.cls:match('([^%.]+)$') or cfg.cls))
end

local function despawnFight()
  pcall(crewSpawn, false)
  local f = S.fight; S.fight = nil
  if not f then return end
  if f.row == S.entourage.xue then S.entourage.stop(f, ASL, live(f.cls, f.bossAddr)) end
  local function retire(entry)
    local actor = live(entry.cls, entry.bossAddr)
    local sp = live('BP_AISpawner_C', entry.spawnerAddr)
    if actor then
      Arena.removeActor(actor, true)
    elseif sp and not entry.bossAddr then
      pcall(function() sp:CancelPendingSpawn() end)
    end
    if sp then pcall(function() sp:K2_DestroyActor() end) end
  end
  for _, m in ipairs(f.mates or {}) do retire(m) end
  retire(f)
end

function S.refreshMirrorwoodFlowers(tr)
  if not tr or tr.arenaRow then return end
  local bai = tr.startRow == 'BP_Monster_ChiLian' or tr.startRow == 'BP_Monster_ChiLian_P2'
  if not bai and tr.startRow ~= YUCONG_PHASES[1] then return end
  local ok, count = pcall(Arena.setMirrorwoodFlowers, bai, player())
  if not ok then log('Mirrorwood flower visibility failed: ' .. tostring(count))
  elseif count ~= 4 then log('Mirrorwood sky flowers found: ' .. count .. '/4') end
end

function S.refreshMirrorwoodWeather(sky, trip)
  if not sky then return end
  local remaining = 5
  local request, map = {}, S.mapReadyAt
  S.mirrorwoodWeatherRequest = request
  local function apply()
    if S.mirrorwoodWeatherRequest ~= request or S.mapReadyAt ~= map or S.mapBusy or S.trip ~= trip
      or levelName() ~= 'PBZ_Fujizhilin_WP' then return end
    if trip and (trip.mirrorwoodSky ~= sky or trip.cut or (trip.phase ~= 'fight' and trip.phase ~= 'won')) then return end
    S.refreshMirrorwoodFlowers(trip)
    local ok, detail = Arena.applyMirrorwoodWeather(sky, player())
    if ok then log('Mirrorwood sky: ' .. sky); return end
    remaining = remaining - 1
    if remaining == 0 then
      log('Mirrorwood sky unavailable for ' .. sky .. (detail and ': ' .. tostring(detail) or ''))
      return
    end
    ExecuteInGameThreadWithDelay(500, apply)
  end
  apply()
end

-- The two arenas are 100 km apart vertically. Keep the lower view alive while
-- the upper floor streams, then cut directly to the sequence or arena reveal.
function S.finishMountainShot(tr)
  local shot = tr and tr.mountainShot
  if not shot then return end
  tr.mountainShot = nil
  local p, pc = player()
  local cam = live('CameraActor', shot.camera)
  local target = live(nil, shot.target) or p
  if pc then
    if target then pcall(function() pc:SetViewTargetWithBlend(target, 0, 0, 0, false) end) end
    if shot.move then pcall(function() pc:SetIgnoreMoveInput(false) end) end
    if shot.look then pcall(function() pc:SetIgnoreLookInput(false) end) end
  end
  if cam then pcall(function() cam:K2_DestroyActor() end) end
  local source = live(nil, shot.source)
  if source then pcall(function() source:K2_DestroyActor() end) end
end

function S.mountainPan(tr)
  local _, pc = player()
  local view = pc.PlayerCameraManager
  local pos, yaw = view:GetCameraLocation(), view:GetCameraRotation().Yaw
  local target = Find.keep(pc:GetViewTarget())
  local cam = spawnActor('/Script/Engine.CameraActor', pos.X, pos.Y, pos.Z, yaw)
  local shot = { camera = Find.keep(cam), target = target }
  tr.mountainShot = shot
  cam:K2_SetActorRotation({ Pitch = 52, Yaw = yaw, Roll = 0 }, true)
  -- Lock the outgoing view so the camera never follows the teleport.
  pc:SetViewTargetWithBlend(cam, 1.65, 2, 2, true)
  shot.move = pcall(function() pc:SetIgnoreMoveInput(true) end)
  shot.look = pcall(function() pc:SetIgnoreLookInput(true) end)
  local a = tr.arena
  shot.source = Find.keep(newStreamer(a.x, a.y, a.z))
  log('Huangxing: holding lower mountain view while streaming')
end

function S.mountainReveal(tr, t, pc)
  local shot = tr.mountainShot
  if not shot or not shot.at then
    local a, s = tr.arena, tr.settle
    local yaw = math.atan(s.y - a.y, s.x - a.x)
    local x = a.x + 640 * math.cos(yaw) - 240 * math.sin(yaw)
    local y = a.y + 640 * math.sin(yaw) + 240 * math.cos(yaw)
    local angle = math.deg(math.atan(a.y - y, a.x - x))
    local wasBlack = not shot and not tr.introPlayed
    local target = shot and shot.target or Find.keep(pc:GetViewTarget())
    local cam = spawnActor('/Script/Engine.CameraActor', x, y, tr.floorZ + 230, angle)
    if shot then S.finishMountainShot(tr) end
    shot = { camera = Find.keep(cam), target = target, at = t }
    tr.mountainShot = shot
    cam:K2_SetActorRotation({ Pitch = -9, Yaw = angle, Roll = 0 }, true)
    pc:SetViewTargetWithBlend(cam, 0, 0, 0, false)
    shot.move = pcall(function() pc:SetIgnoreMoveInput(true) end)
    shot.look = pcall(function() pc:SetIgnoreLookInput(true) end)
    UI.blackout(pc, false)
    if wasBlack then fade(false, 0.65) end
    log('Huangxing: phase two arena reveal')
  elseif t - shot.at >= 3.2 then
    return true
  elseif not shot.blending and t - shot.at >= 1.8 then
    pc:SetViewTargetWithBlend(live(nil, shot.target) or player(), 1.2, 2, 2, true)
    shot.blending = true
  end
  return false
end

local function endTrip(msg, keepVeto)
  local tr = S.trip
  if tr and tr.soulrend then pcall(S.soulrend.close, tr) end
  S.finishMountainShot(tr)
  if S.rush and not S.rush.advancing then S.rush = nil end
  S.daily = nil
  local _, tpc = player(); if tpc then pcall(UI.timer, tpc, nil) end
  local pl, pc = player(); if pc then UI.blackout(pc, false) end
  S.clearRevives(tr, pl)
  if pl and S.lockOn then setHealthLock(pl, false); S.lockOn = false end
  if tr and tr.cut then pcall(Cut.cleanup, tr.cut) end
  restoreDust(true)
  despawnFight()
  local removed = codexRestore(S.codexSnap)
  -- the game can register a kill late (when the body is cleaned up): keep guarding for a while
  if S.codexSnap then S.codexLinger = { snap = S.codexSnap, untilT = now() + 30, at = 0, dirty = removed > 0 or (tr and tr.codexTouched) } end
  S.codexHideUntil = now() + 60
  -- what the fight left behind (Gu Wanyue's fog manager): actors named after a boss of the trip that
  -- were not in the world when the trip started
  if tr and tr.bossNames and tr.preActors then
    local pl = player()
    for _, x in ipairs(pl and Find.actors('/Script/Engine.Actor', pl) or {}) do
      pcall(function()
        if tr.preActors[x:GetAddress()] then return end
        -- (actors placed in the level carry _UAID_ in their name: a streamed-in level actor is never removed)
        if x:GetFName():ToString():find('_UAID_', 1, true) then return end
        local cn = x:GetClass():GetFName():ToString()
        -- (the camera's focus anchor of a boss is left behind by the game after every such fight)
        if cn == 'WeakFocusAnchorActor_C' then x:K2_DestroyActor(); return end
        -- (never a character: story NPCs spawned meanwhile, BP_NPC_GuWanYue, belong to the story)
        if cn:sub(1, 11) == 'BP_Monster_' or cn:sub(1, 7) == 'BP_Seq_' or cn:sub(1, 7) == 'BP_NPC_' then return end
        if x:IsA(Find.class(CHAR_CLASS)) then return end
        for _, n in ipairs(tr.bossNames) do
          if cn:find(n, 1, true) then x:K2_DestroyActor(); log('removed what the fight left: ' .. cn); return end
        end
      end)
    end
  end
  S.codexSnap = nil
  destroyStreamer()
  restoreTriggers()
  local nl, previousSky = Arena.restoreLayers(); if nl > 0 then log('restored ' .. nl .. ' data layers') end
  Arena.releaseFrozen()
  if tr and tr.hiddenHorses then S.outlaw.restoreHorses(tr) end
  Arena.removeWalls()
  pcall(Arena.openFogDoors)
  if not keepVeto then saveVeto(false) end
  for _, k in pairs(S.hiddenNPC or {}) do
    local o = Find.get(nil, k)
    if o then pcall(function() o:SetActorHiddenInGame(false); o:SetActorEnableCollision(true) end) end
  end
  S.hiddenNPC = nil
  S.trip = nil
  S.refreshMirrorwoodWeather(previousSky or (tr and tr.restoreMirrorwood))
  pcall(calmMusic)
  if msg then toast(msg, 4) end
end

-- dormant: spawn with AI off; it starts when the player comes close or hits it.
-- A boss through our own spawner at its arena spot: { row, cls, spawnerAddr }.
local function makeSpawner(row, dormant, allySpot, enemySpot)
  libs()
  local a, ref, companion
  if enemySpot then
    a, ref = enemySpot, S.entourage.classRef(K, Bosses, row)
  elseif allySpot then
    a = allySpot
    ref, companion = S.guardians.classRef(K, Bosses.enemyClassRef(row), row)
  elseif row == S.encounters.redRow then
    a, ref = S.encounters.redSpawn(K, S.fight.arena)
  else
    a = refineArena(assert(arenaOf(S.trip, row), 'no arena for ' .. row))
    ref = Bosses.enemyClassRef(row)
  end
  local classPath = K:Conv_SoftClassReferenceToString(ref):ToString()
  local cls = classPath:match('%.([^%.]+)$')
  assert(cls, 'boss class not found for ' .. row)
  local z = (groundZ(a.x, a.y, a.z) or a.z) + 60
  local sp = spawnActor(SPAWNER_CLASS, a.x, a.y, z, a.yaw,
    function(s)
      s.ShouldSpawn = false
      if dormant then pcall(function() s.SpawnInfo.bAutoStartAI = false end) end
    end)
  if row == S.outlaw.row then
    local ok, err = pcall(S.outlaw.configure, sp, player(), S.trip, log)
    if not ok then log('Jing Ye opening unavailable: ' .. tostring(err)) end
  end
  local ok, err = pcall(function() sp:BeginAsyncSpawn(ref, xform(a.x, a.y, z, a.yaw), true) end)
  if not ok then
    pcall(function() sp:K2_DestroyActor() end)
    error(err)
  end
  return { row = row, cls = cls, classPath = classPath, arena = a,
    spawnerAddr = Find.keep(sp), startedAt = now(), dormant = dormant, companion = companion }
end

local function spawnBoss(row, dormant)
  S.fight = makeSpawner(row, dormant)
  -- a phase fought by two bosses at once (Mu Xiaokui's third phase: the Jade Dancer and the Iron
  -- Fiend): the partner joins once the phase's cutscene is over; not when that boss is fought alone
  local tr = S.trip
  local mates = C.PhasePartners and C.PhasePartners[row]
  if type(mates) == 'string' then mates = { mates } end
  if mates and tr and tr.startRow ~= row then
    local l = {}
    for _, r in ipairs(mates) do if Arenas[r] then l[#l + 1] = r end end
    if #l > 0 then S.fight.mateRows = l end
  end
end

local function fightToast(row)
  local tr = S.trip
  local nameRow = tr and tr.startRow == YUCONG_PHASES[1] and tr.startRow or row
  local s = string.format(L().fight, bossName(nameRow))
  if tr and (tr.total or 1) > 1 then s = s .. string.format('  (%d/%d)', tr.idx, tr.total) end
  local d = currentDiff()
  if d.id ~= 'story' then s = s .. '  -  ' .. diffName(d) end
  if S.rush then s = s .. '  -  ' .. (S.rush.endless and string.format(L().endlessTag, S.rush.i - 1) or string.format(L().rushTag, S.rush.i, #S.rush.rows)) end
  if tr and tr.arenaRow then s = s .. '  -  ' .. string.format(L().arenaIn, bossName(tr.arenaRow)) end
  if not tr or (tr.idx or 1) == 1 then s = s .. '\n' .. string.format(L().keys, C.RestartKey or 'F8', C.AbandonKey or 'F7') end
  toast(s, 6)
end

-- Only the boss (and its summons) in the arena; story copies of bosses despawned.
local function clearArena(tr) sweepArena(tr.arena, tr, false) end

-- Where you stand in front of a boss's spawn point (arena a, its floor at gz), d0 away: on dry
-- ground (not a deep pool), on the boss's own level (the deck of Hua Qianxiao's bridge, not the river
-- under it) and with nothing solid between you and the boss (the story's invisible walls: you stood
-- behind one at Bi Yuan and could not reach him). Never fall back to a blocked spot.
local function standSpot(a, gz, d0, scavenger)
  libs()
  local p = player()
  -- The final check runs with the boss already present. A large body can
  -- intersect every ray that ends 150 cm from the spawner. Exclude only
  -- that replay actor from the approach, keeping the gate and terrain solid.
  local ignore = scavenger and { scavenger } or {}
  local clearance = 150
  local gates, blocked, missing, deep = 0, 0, 0, 0
  if scavenger then
    clearance = 400
    pcall(function() clearance = math.max(clearance, scavenger.CapsuleComponent:GetScaledCapsuleRadius() + 100) end)
  end
  -- Check the whole approach, including short starts. Leave room for the pawn
  -- at the start and stop just before the boss's own capsule.
  local function open(x, y, z, stop, endZ)
    if not p then return false end
    if Arena.gateOnPath(a, x, y, z) then gates = gates + 1; return false end
    local dx, dy = a.x - x, a.y - y
    local d = math.sqrt(dx * dx + dy * dy)
    if d <= clearance then return false end
    local ux, uy = dx / d, dy / d
    local ex, ey = a.x - ux * stop, a.y - uy * stop
    for _, side in ipairs({ 0, -40, 40 }) do
      local sx, sy = -uy * side, ux * side
      for _, up in ipairs({ 75, 155 }) do
        local hit = {}
        local ok, r = pcall(function()
          return K:LineTraceSingleByProfile(p, { X = x + sx - ux * 60, Y = y + sy - uy * 60, Z = z + up }, { X = ex + sx, Y = ey + sy, Z = endZ + up },
            FName('Pawn'), false, ignore, 0, hit, true, { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }, 0)
        end)
        if not ok or r then blocked = blocked + 1; return false end
      end
    end
    return true
  end
  local best
  -- Try other directions before moving inside the usual engagement distance.
  -- Small enclosures can be less than 6 m deep even in front of the boss.
  for _, distances in ipairs({ { d0, d0 * 0.8, d0 * 0.6 }, { d0 * 0.4 }, { 400, 250 } }) do
    for _, off in ipairs({ 0, 45, -45, 90, -90, 135, -135, 180 }) do
      local yaw = math.rad(a.yaw + off)
      for _, d in ipairs(distances) do
        local x, y = a.x + math.cos(yaw) * d, a.y + math.sin(yaw) * d
        local g, water, depth = groundZ(x, y, gz)
        if g and math.abs(g - gz) < 600 and (not water or depth < 120) and open(x, y, g, 150, gz) then
          if math.abs(g - gz) < 450 then return x, y, g end
          best = best or { x, y, g }
        end
      end
    end
  end
  if best then return best[1], best[2], best[3] end
  if not (scavenger and p and a.id == 'Scavenger_Seq101') then return end

  -- The flooded arena can have a different visible surface and walkable
  -- floor. Check the floor across the approach up to the boss's perimeter.
  -- Keep all actors solid on this pass, including any separate body parts.
  ignore = {}
  local function floorAt(x, y)
    local z = traceDown(p, x, y, gz + 220, gz - 180, 'Pawn')
    if not z or math.abs(z - gz) >= 180 then missing = missing + 1; return end
    local surface = traceDown(p, x, y, z + 200, z - 30)
    if surface and surface - z >= 120 then deep = deep + 1; return end
    return z
  end
  for _, distance in ipairs({ d0, 1200, 900, 600 }) do
    if distance >= clearance + 150 then
      for i = 0, 15 do
        local angle = math.rad(a.yaw + i * 22.5)
        local ux, uy = math.cos(angle), math.sin(angle)
        local x, y = a.x + ux * distance, a.y + uy * distance
        local z = floorAt(x, y)
        if z then
          local edge = floorAt(a.x + ux * clearance, a.y + uy * clearance)
          if edge and math.abs(edge - z) < 100 and open(x, y, z, clearance, edge) then
            local safe = true
            for d = clearance + 150, distance - 1, 150 do
              local h = floorAt(a.x + ux * d, a.y + uy * d)
              if not h or math.abs(h - z) >= 100 then safe = false; break end
            end
            if safe then return x, y, z end
          end
        end
      end
    end
  end
  return nil, nil, nil, string.format('Scavenger placement: floor %.0f, clearance %.0f, gate %d, blocked %d, missing floor %d, deep water %d',
    gz, clearance, gates, blocked, missing, deep)
end

local function arrive()
  local tr = S.trip
  tr.arena = refineArena(tr.arena)
  local a = tr.arena
  local d0 = C.PlayerDistance or 1500
  local gz = groundZ(a.x, a.y, a.z) or a.z
  local px, py, pz = standSpot(a, gz, d0)
  -- Only a streaming position under blackout. Collision may still be loading.
  if not px then px, py, pz = a.x + 300 * math.cos(math.rad(a.yaw)), a.y + 300 * math.sin(math.rad(a.yaw)), gz end
  local face = math.deg(math.atan(a.y - py, a.x - px))
  trace('arrive: spot chosen')
  saveVeto(true)
  S.trigSeen = nil
  isolate(a)
  trace('arrive: isolated')
  -- preload every phase (and their cutscenes) while the screen is still black
  tr.cutFor = {}
  local r, seen = tr.startRow, {}
  while r and not seen[r] do
    seen[r] = true
    pcall(function() libs(); K:LoadClassAsset_Blocking(Bosses.enemyClassRef(r)) end)
    local n = nextPhaseOf(r)
    if n and C.PlayCutscenes ~= false and not tr.arenaRow then
      local ok, info = pcall(Cut.find, Arenas[n].id, Arenas[r].id)
      if ok and info then tr.cutFor[n] = info end
    elseif not n then
      tr.endingScene = S.outroFor(tr, r)
      tr.endingRow = r
    end
    r = n
  end
  -- the boss's own intro cutscene (the sequence named in its spawner ID), played once the screen
  -- fades in.
  tr.pendingIntro, tr.introPlayed = nil, nil
  if tr.mountainMove then
    if not tr.mountainFallback and C.PlayCutscenes ~= false then
      tr.pendingIntro = tr.cutFor[tr.row]
      log('Huangxing: ' .. (tr.pendingIntro and ('transition ' .. tr.pendingIntro.path) or 'using arena camera transition'))
    end
  elseif OPT.intro and C.PlayCutscenes ~= false and not tr.arenaRow and not tr.retryPhase then
    local ok, info = pcall(Cut.find, Arenas[tr.row] and Arenas[tr.row].id)
    if ok and info then tr.pendingIntro = info; log('intro cutscene: ' .. info.path) end
  end
  teleportPlayer(px, py, pz + 100, face)
  holdPlayer(true)
  -- characters already here are not the boss's summons
  tr.preChars = {}
  for _, o in ipairs(Find.actors(CHAR_CLASS, player())) do tr.preChars[o:GetAddress()] = true end
  -- what is in the world before the fight (so what the fight leaves behind can be told apart)
  tr.preActors = {}
  for _, o in ipairs(Find.actors('/Script/Engine.Actor', player())) do tr.preActors[o:GetAddress()] = true end
  tr.bossNames = {}
  do
    local r, seen = tr.row, {}
    while r and not seen[r] do
      seen[r] = true
      local n = r:match('^BP_Monster_([^_]+)')
      if n and #n >= 4 then tr.bossNames[#tr.bossNames + 1] = n end
      r = nextPhaseOf(r)
    end
  end
  clearArena(tr)
  -- the boss is spawned (passive) behind the black screen, so it is there when you see the arena
  if tr.row == S.outlaw.row and not tr.arenaRow and not S.outlaw.source(player()) then
    -- The spawner's cell can arrive after the first collision traces.
    tr.waitOutlaw = { deadline = now() + 5, check = now() + 0.3 }
  else
    spawnBoss(tr.row, true)
  end
  tr.floorZ = gz
  tr.wallC, tr.wallR = { x = a.x, y = a.y }, nil
  tr.settle = { x = px, y = py, z = pz, yaw = face, t = now() }
  tr.phase = 'settle'
end

-- Still behind the blackout, with the boss dormant. Wait for the streamed gates
-- to close before committing the position used by intros, retries and fall recovery.
function S.finishArena(tr, t, p)
  local st, a = tr.settle, tr.arena
  if st.ready then return true end
  if not st.checkAt then
    st.checkAt = t
    holdPlayer(true)
    if C.ArenaWalls and C.FogGates ~= false then
      local ok, n, info = pcall(Arena.closeFogDoors, a.x, a.y, tr.floorZ, 6000)
      if not ok then log('could not close smoke gates: ' .. tostring(n))
      elseif n > 0 then
        log('closed ' .. n .. ' smoke gates (' .. info .. ')')
        st.checkAt = t + 0.6
      end
    end
  end
  if t < st.checkAt or (st.retryAt and t < st.retryAt) then return false end
  local gateExtent = Arena.measureFogDoors(a.x, a.y)
  local f = S.fight
  local boss = f and live(f.cls, f.bossAddr)
  if f and f.row == S.outlaw.row then
    S.outlaw.fill(f, boss, healthOf, setHealth, scaleBoss)
    if not f.openingFilled and t < (f.openingUntil or 0) then return false end
  end
  local scavenger = f and f.row == 'BP_Monster_Scavenger' and boss
  local x, y, z, detail = standSpot(a, tr.floorZ, C.PlayerDistance or 1500, scavenger)
  if not x then
    st.retryAt = t + 0.5
    if t - st.checkAt < 3 then return false end
    if detail then log(detail) end
    return nil
  end
  local yaw = math.deg(math.atan(a.y - y, a.x - x))
  st.x, st.y, st.z, st.yaw = x, y, z, yaw
  teleportPlayer(x, y, z + 95, yaw)
  holdPlayer(false)
  if boss then pcall(function() boss:K2_SetActorRotation({ Pitch = 0, Yaw = yaw + 180, Roll = 0 }, true) end) end
  -- The game's gates and terrain define the fight. Keep the outer ring beyond
  -- their full span, the player's start and any encounter-specific minimum.
  local d = math.sqrt((x - a.x)^2 + (y - a.y)^2)
  tr.wallR = math.max(C.ArenaRadius or 5000, a.wallR or 0, d + 800, gateExtent + 500)
  if C.ArenaWalls then
    tr.wallsBuilt = Arena.buildWalls(p, a.x, a.y, tr.floorZ, tr.wallR, 24, 6000)
    log(string.format('arena walls: %d at %.1f m, player %.1f m from boss', tr.wallsBuilt, tr.wallR / 100, d / 100))
  end
  st.ready = true
  return true
end

local function beginFight()
  local tr = S.trip
  local p, pc = player()
  if not tr.mountainMove then
    if C.FullHealBeforeFight or tr.defeatRetry then fullHeal(p) end
    if tr.defeatRetry then S.refillMedicine(tr); tr.defeatRetry = nil end
  end
  tr.dustBase = tr.dustBase or getDust()
  pcall(function() tr.daysBase = p.RemainingDays end)
  tr.pawnAddr = p and p:GetAddress()
  if C.NoDeathInReplay ~= false and p and not S.lockOn then S.lockOn = setHealthLock(p, true) end
  tr.startSpot = tr.settle and { x = tr.settle.x, y = tr.settle.y, z = tr.settle.z, yaw = tr.settle.yaw }
  tr.fightAt = now()
  tr.phase = 'fight'
  S.refreshMirrorwoodWeather(tr.mirrorwoodSky, tr)
  if tr.mountainMove and pc then UI.blackout(pc, false) end
  if not tr.mountainShot then fade(false, 0.8) end
  S.finishMountainShot(tr)
  tr.mountainMove = nil
  fightToast(tr.row)
end

-- Arenas a boss can be fought in (arena option): every boss's own arena, once each, in menu order
local function arenaList()
  local list, seen = {}, {}
  for _, r in ipairs(catalogue().regions) do
    for _, e in ipairs(bossEntries(r)) do
      local a = Arenas[e.start]
      local key = a and string.format('%s@%.0f,%.0f', a.lvl, a.x, a.y)
      if a and not seen[key] then
        seen[key] = true
        list[#list + 1] = { row = e.start, name = e.name, region = r }
      end
    end
  end
  return list
end

-- A random arena other than the boss's own.
local function randomArena(row)
  local own = Arenas[row]
  local pool = {}
  for _, it in ipairs(arenaList()) do
    local a = Arenas[it.row]
    if it.row ~= row and not (own and a.lvl == own.lvl and math.abs(a.x - own.x) < 3000 and math.abs(a.y - own.y) < 3000) then
      pool[#pool + 1] = it.row
    end
  end
  return #pool > 0 and pool[math.random(#pool)] or nil
end

-- arenaRow: fight in that boss's arena instead of the boss's own (arena option).
local function startTrip(row, bm, fixedOrigin, arenaRow, checkpoint, defeatRetry, support)
  if not Arenas[row] or (C.Unplayable or {})[row] then toast(L().noarena, 4); return end
  if support == nil and S.rush and S.rush.regional and S.encounters.hasChoice(row) then support = true end
  refreshLang()
  -- the arena option: a random arena (not for the daily challenge, the same for everyone)
  if row == YUCONG_PHASES[1] then arenaRow = nil
  elseif not arenaRow and OPT.arena == 'random' and not S.daily then arenaRow = randomArena(row) end
  if arenaRow == row or (arenaRow and not Arenas[arenaRow]) then arenaRow = nil end
  local a = Arenas[arenaRow or row]
  local p = player()
  local bmgr = Find.first('BellManager')
  local bellId = ''
  pcall(function() bellId = bmgr.RecentlyInteractedBellID:ToString() end)
  local origin = fixedOrigin or bellTarget(bellId)
  if fixedOrigin then bellId = fixedOrigin.bell or bellId end
  if not origin and p then
    -- fallback: the exact spot where the menu was opened
    local l, r = p:K2_GetActorLocation(), p:K2_GetActorRotation()
    origin = { x = l.X, y = l.Y, z = l.Z, yaw = r.Yaw }
  end
  origin = origin or {}
  origin.bell = bellId ~= '' and bellId or 'None'
  origin.lvl = origin.lvl or levelName()
  if valid(bm) then pcall(function() bm:DeactivateWidget() end) end
  local first, idx, total = checkpoint and checkpoint.row or row, checkpoint and checkpoint.idx or 1, 1
  if row == YUCONG_PHASES[1] then
    first, idx, total = S.yucongAttempt(checkpoint)
    if checkpoint and checkpoint.idx ~= idx then checkpoint = { row = first, idx = idx, drops = checkpoint.drops } end
  else
    local r, seen = row, { [row] = true }
    while true do
      local n = nextPhaseOf(r)
      if not n or seen[n] then break end
      seen[n] = true
      total, r = total + 1, n
    end
  end
  -- Resolve the destination before dismantling the previous arena. Restoring
  -- its layers can remove the floor while we wait for the next map.
  if S.trip then
    local advancing = S.rush and S.rush.advancing
    if advancing and Arena.layersChanged() then holdPlayer(true) end
    endTrip(nil, advancing)
    if C.NoDeathInReplay ~= false then
      local pl = player(); if pl and not S.lockOn then S.lockOn = setHealthLock(pl, true) end
    end
  end
  saveVeto(true)
  -- a trip right after another one keeps the previous snapshot (late registrations of that kill)
  S.codexSnap = (S.codexLinger and S.codexLinger.snap) or codexSnapshot()
  S.codexLinger = nil
  -- Dust before the trip: nothing gained during the replay is kept, also while you arrive (a boss
  -- that woke early let the monsters it killed drop Dust before the fight's own guard started)
  local dust0 = getDust(); if dust0 == 0 then dust0 = nil end
  if first == 'BP_Monster_MBossVariants' and not arenaRow then a = Arenas[first] end
  S.trip = { row = first, startRow = row, arena = a, phase = 'closing', t = now(), origin = origin,
    idx = idx, total = total, retryPhase = checkpoint, defeatRetry = defeatRetry or checkpoint ~= nil,
    arenaRow = arenaRow, dustBase = dust0, support = support,
    dropSources = OPT.drops and (checkpoint and checkpoint.drops or {}) or nil }
  S.checkReturn = nil
  -- remaining days too: some story flows around an arena take a day (ChangeDaysLeft)
  pcall(function() local p0 = player(); local d0 = p0 and p0.RemainingDays; if d0 and d0 > 0 then S.trip.days0 = d0 end end)
  log(string.format('trip %s -> %s (%s) from %s/%s%s', row, a.id, a.lvl, origin.bell, tostring(origin.lvl),
    arenaRow and (', in the arena of ' .. arenaRow) or ''))
end

local function returnToBell(immediate)
  local tr = S.trip; if not tr then return end
  if tr.soulrend then pcall(S.soulrend.close, tr) end
  S.finishMountainShot(tr)
  tr.mountainMove = nil
  local leftRush = S.rush and not tr.rushDone
  S.rush = nil
  local _, tpc = player(); if tpc then pcall(UI.timer, tpc, nil) end
  local pl = player()
  S.clearRevives(tr, pl)
  if pl and S.lockOn then setHealthLock(pl, false); S.lockOn = false end
  if tr.cut then pcall(Cut.cleanup, tr.cut); tr.cut = nil end
  despawnFight()
  -- the smoke gates open before the trip back (its level transfer saves the game)
  pcall(Arena.openFogDoors)
  if not tr.origin.x then endTrip(nil); return end
  tr.phase, tr.t = 'return-fade', now() - (immediate and 1 or 0)
  if not immediate then
    toast(leftRush and (L().rushLeft .. '  ' .. L().back2) or L().back2, 4)
    fade(true, 0.4)
  end
end

----------------------------------------------------------------------------- fight clock
-- Runs from the moment the boss engages to its last phase going down. Cutscenes and the game's
-- pause menu do not count. Advanced once per mod tick (clockTick).
local function newClock() return { acc = 0, on = false, last = nil } end

local function gamePaused(p)
  libs()
  local ok, r = pcall(function() return GS:IsGamePaused(p) end)
  return ok and r == true
end

local function clockStart(tr)
  tr.clock = tr.clock or newClock()
  if not tr.clock.on then tr.clock.on = true; tr.clock.last = now() end
end

local function clockTick(tr, p)
  local c = tr.clock; if not (c and c.on) then return end
  local t = now()
  if not tr.cut and not tr.phaseLayerAt and not (p and gamePaused(p)) then
    c.acc = c.acc + (t - (c.last or t))
  end
  c.last = t
end

-- Stops the clock and returns the fight time in seconds.
local function clockStop(tr)
  local c = tr.clock; if not c then return 0 end
  if c.on then clockTick(tr, (player())); c.on = false end
  return c.acc
end

local function diffKey() return currentDiff().id .. (OPT.exec and '+exec' or '') end

-- Record key of the current fight: the daily challenge has its own, by date.
local function fightKey(tr)
  local suffix = tr.retryPhase and ('+phase' .. tr.retryPhase.idx) or ''
  if S.daily then return Records.key('daily:' .. S.daily.date, S.daily.diff.id .. suffix) end
  return Records.key(tr.startRow, diffKey() .. suffix)
end

-- "  -  New record!" / "  (best: 1:02.00)" / ""
local function recordSuffix(isNew, prev)
  if isNew and prev then return L().newBest end
  if prev then return string.format(L().best, Records.fmt(prev)) end
  return ''
end

----------------------------------------------------------------------------- boss rush
-- The bosses of a region (or of every region) back to back, starting from the bell you rang.
-- Between bosses: a short pause, then the trip to the next arena. A defeat offers to retry that
-- boss (the rush clock keeps counting) or to leave. The total fight time is kept as a record.
local function rushRows(region)
  local rows = {}
  local cat = catalogue()
  for _, r in ipairs(region and { region } or cat.rushRegions or cat.regions) do
    for _, e in ipairs(bossEntries(r)) do
      if metInStory(e.start) then
        rows[#rows + 1] = e.start
      end
    end
  end
  return rows
end

local function startRush(region, bm, refill)
  local rows = rushRows(region)
  if #rows == 0 then return end
  S.rush = { id = region and region.id or 'all', regional = region ~= nil, difficulty = currentDiff(),
    rows = rows, i = 1, acc = 0, refill = refill, diff = diffKey() .. (refill and '+refill' or '') }
  startTrip(rows[1], bm)
  if S.trip then S.rush.origin = S.trip.origin else S.rush = nil end
  if S.rush then
    log(string.format('boss rush %s: %d bosses', S.rush.id, #rows))
  end
end

-- Every boss of the catalogue (fight start rows), in a stable order.
local function allStarts()
  local all = {}
  for _, r in ipairs(catalogue().regions) do
    for _, e in ipairs(bossEntries(r)) do if metInStory(e.start) then all[#all + 1] = e.start end end
  end
  table.sort(all)
  return all
end

-- Daily challenge: the same boss and difficulty for every player on a given day (picked from the
-- date), with its own record. The difficulty applies to that fight only.
local function dailyPick()
  local all = allStarts()
  if #all == 0 then return nil end
  local x = tonumber(os.date('%Y%m%d'))
  local function nxt() x = (x * 1103515245 + 12345) % 2147483648; return x end
  local row = all[(nxt() % #all) + 1]
  local hard = {}
  for _, d in ipairs(diffLevels()) do if d.id ~= 'story' then hard[#hard + 1] = d end end
  local d = (#hard > 0) and hard[(nxt() % #hard) + 1] or diffLevels()[1]
  return { date = os.date('%Y-%m-%d'), row = row, diff = d }
end

local function startDaily(bm)
  local d = dailyPick(); if not d then return end
  S.daily = d
  log(string.format('daily challenge %s: %s, %s', d.date, d.row, d.diff.id))
  startTrip(d.row, bm)
  if not S.trip then S.daily = nil end
end

-- Endless rush: every boss in a random order, one after another, until you lose one. The score
-- is the number of bosses defeated, tracked per difficulty and medicine choice.
local function startEndless(bm, refill)
  local rows = allStarts()
  if #rows == 0 then return end
  for i = #rows, 2, -1 do local j = math.random(i); rows[i], rows[j] = rows[j], rows[i] end
  S.rush = { id = 'endless', endless = true, difficulty = currentDiff(), rows = rows, i = 1, acc = 0, refill = refill, diff = diffKey() .. (refill and '+refill' or '') }
  startTrip(rows[1], bm)
  if S.trip then S.rush.origin = S.trip.origin else S.rush = nil end
  if S.rush then log(string.format('endless rush: %d bosses in a random order', #rows)) end
end

-- Stop combat and record the outcome immediately. Create the buttons only
-- after the same pause on both outcomes so a final attack can't confirm one.
S.resultDelay = 3
function S.queueResult(tr, kind, title, body)
  tr.resultPrompt = { at = now() + S.resultDelay, kind = kind, title = title, body = body }
end

-- The end of an endless rush (a defeat, or every boss defeated): score dialog, then the bell.
local function endlessOver(tr)
  local r = S.rush
  local n = r.i - 1
  if tr.phase == 'won' then n = r.i end
  local isNew, prev = Records.submitScore(Records.key('endless', r.diff), n)
  log(string.format('endless rush over: %d bosses defeated in %s', n, Records.fmt(r.acc)))
  tr.rushDone = true
  local suffix = (isNew and prev) and L().newBest or (prev and string.format(L().endlessPrev, math.floor(prev)) or '')
  S.queueResult(tr, 'ok', L().endlessTitle, string.format(L().endlessBody, n, suffix, Records.fmt(r.acc)))
end

local function startRandom(bm)
  local all = allStarts()
  if #all == 0 then return end
  local row = all[math.random(#all)]
  log('random boss: ' .. row)
  startTrip(row, bm)
end

-- Recover a failed transfer without playing the previous victory again or
-- rerolling the arena. After one automatic retry the player decides.
function S.retryRushTravel(tr, reason, preparing)
  local r = S.rush
  if not r or not tr or tr.mountainMove or tr.cut then return false end
  local index = preparing and r.i + 1 or r.i
  local row = r.rows[index]
  local p, pc = player()
  if not row or not p or not pc then return false end
  log(string.format('boss rush %s: %d/%d %s failed during %s: %s',
    r.id, index, #r.rows, row, tr.phase, tostring(reason)))
  saveVeto(true)
  holdPlayer(true)
  if C.NoDeathInReplay ~= false and not S.lockOn then S.lockOn = setHealthLock(p, true) end
  if not preparing then
    despawnFight()
    destroyStreamer()
    Arena.removeWalls()
    pcall(Arena.openFogDoors)
    tr.pulled, tr.landed, tr.settle, tr.startSpot = nil, nil, nil, nil
    tr.pendingIntro, tr.fightAt, tr.pawnAddr, tr.waitOutlaw = nil, nil, nil, nil
  end
  tr.travelResume = preparing and 'rush-prepare' or 'fading'
  tr.phase, tr.t = 'rush-retry', now()
  if r.retriedIndex ~= index then
    r.retriedIndex = index
    tr.autoRetryAt = tr.t + 1
  else
    UI.blackout(pc, false)
    fade(false)
    tr.travelDialog = Dialog.show(pc, 'yesno', string.format(L().rushTag, index, #r.rows),
      string.format(L().fail, reason == 'no clear approach' and L().noSpot or L().noload) .. '\n' .. string.format(L().dBody, bossName(row)))
    if not tr.travelDialog then toast(string.format(L().keys, C.RestartKey or 'F8', C.AbandonKey or 'F7'), 3600) end
  end
  return true
end

function S.resumeRushTravel(tr)
  tr.phase, tr.t = tr.travelResume, now()
  tr.travelResume, tr.autoRetryAt, tr.travelDialog = nil, nil, nil
  if tr.phase == 'fading' then fade(true, 0.4) end
end

local function nextRushBoss()
  local r = S.rush
  if not r or r.i >= #r.rows then returnToBell(); return end
  local nextIndex, previous = r.i + 1, S.trip
  r.advancing = true
  local ok, e = pcall(startTrip, r.rows[nextIndex], nil, r.origin)
  r.advancing = nil
  if S.trip and S.trip ~= previous and S.trip.startRow == r.rows[nextIndex] then
    r.i = nextIndex
    log(string.format('boss rush %s: %d/%d -> %s (%s)', r.id, r.i, #r.rows, S.trip.startRow, S.trip.arena.lvl))
    return
  end
  S.trip = S.trip or { origin = r.origin, phase = 'rush-next', t = now() }
  if not S.retryRushTravel(S.trip, ok and 'unavailable' or e, true) then returnToBell() end
end

----------------------------------------------------------------------------- victory / defeat dialogs
-- Yes = fight the boss again (from phase 1, in place), No = back to the bell.
local function victoryFallback() toast(string.format(L().vFallback, C.AbandonKey or 'F7', C.RestartKey or 'F8'), 3600) end

local function showVictory(tr)
  local t = clockStop(tr)
  if tr.splits and tr.splitBase then local i = tr.idx or 1; tr.splits[i] = t - (tr.splitBase[i] or 0) end
  local r = S.rush
  if r then
    r.acc = r.acc + t
    r.hits = (r.hits or 0) + (tr.hits or 0)
    -- Only the last phase reaches victory. Refill before travel or results.
    if r.refill then
      local called, ok, detail = pcall(S.recovery.refillMedicine)
      if not called or not ok then log('rush medicine refill failed: ' .. tostring(called and detail or ok)) end
    end
    if r.endless and r.i >= #r.rows then
      endlessOver(tr)
      return
    end
    if r.i < #r.rows then
      -- next boss of the rush: a short pause, then the trip to its arena (tickTrip 'rush-next')
      toast(string.format(L().rushNext, bossName(tr.row), Records.fmt(t), bossName(r.rows[r.i + 1]), r.i + 1, #r.rows), 5)
      tr.phase = 'rush-next'; tr.t = now()
      return
    end
    local diff = r.diff .. (r.checkpoint and '+checkpoint' or '')
    local res = Records.submit(Records.key('rush:' .. r.id, diff), r.acc, r.hits or 0)
    log(string.format('boss rush %s done in %s (%d bosses)', r.id, Records.fmt(r.acc), #r.rows))
    tr.rushDone = true
    local body = string.format(L().rushBody, #r.rows, Records.fmt(r.acc), recordSuffix(res.new, res.prev))
    body = body .. string.char(10) .. ((r.hits or 0) == 0 and L().nohit or string.format(L().hits, r.hits))
    body = body .. string.char(10) .. string.format(L().medal, L()['m_' .. res.medal]) .. (res.medalNew and L().medalNew or '')
    S.queueResult(tr, 'ok', L().rushTitle, body)
    return
  end
  local timeLine = ''
  local hits = tr.hits or 0
  local NL = string.char(10)
  if t > 0 then
    local splits = (not tr.retryPhase and tr.splits and #tr.splits > 1) and tr.splits or nil
    local res = Records.submit(fightKey(tr), t, hits, splits)
    log(string.format('%s defeated in %s, %d hits, medal %d%s', tr.startRow, Records.fmt(t), hits, res.medal, res.new and ' (new record)' or ''))
    -- HUD preferences do not remove the results from the victory dialog.
    timeLine = NL .. string.format(L().vTime, Records.fmt(t)) .. recordSuffix(res.new, res.prev)
    for i, s in ipairs(splits or {}) do
      local b = res.prevSplits[i]
      timeLine = timeLine .. NL .. string.format(L().split, i, Records.fmt(s)) .. (b and string.format(L().splitBest, Records.fmt(b)) or '')
    end
    timeLine = timeLine .. NL .. (hits == 0 and L().nohit or string.format(L().hits, hits))
    timeLine = timeLine .. NL .. string.format(L().medal, L()['m_' .. res.medal]) .. (res.medalNew and L().medalNew or '')
  else
    timeLine = NL .. (hits == 0 and L().nohit or string.format(L().hits, hits))
  end
  S.queueResult(tr, 'yesno', L().vTitle, string.format(L().vBody, bossName(tr.row), timeLine))
end

local restartFight -- defined with the retry below

local function tickVictory(tr)
  if not tr.victory then return end
  local r = Dialog.poll(tr.victory)
  if r == 'timeout' then
    tr.victory = nil
    victoryFallback()
  elseif r and tr.rushDone then
    tr.victory = nil
    returnToBell()
  elseif r == 'yes' then
    tr.victory = nil
    restartFight()
  elseif r then
    tr.victory = nil
    returnToBell()
  end
end

-- Death in a replay: the game's own death screen is hidden (its logic still respawns you at
-- your bell), the screen stays black, Dust / remaining days are put back, then a Yes/No dialog:
-- Yes = retry the fight, No = back to the bell you came from.
local function goBackTo(origin)
  -- a minimal trip that only travels back to the origin bell
  S.trip = { row = nil, startRow = nil, arena = { x = origin.x, y = origin.y, z = origin.z, lvl = origin.lvl },
    phase = 'return-fade', t = now(), origin = origin, idx = 1, total = 1 }
  fade(true, 0.2)
end

local function playerAlive(p)
  if not p then return false end
  local why = deathState(p)
  return why ~= 'CharacterState.Dead' and why ~= 'health 0'
end

-- Dust / remaining days back to their pre-fight values (the death penalty never sticks).
local function undoDeathPenalty(p, d)
  if not p then return end
  pcall(function()
    if d.days and p.RemainingDays < d.days then p.RemainingDays = d.days; log('remaining days restored') end
  end)
  pcall(function()
    if d.dust and not C.GiveCurrency and p.ConsciousnessDust ~= d.dust and p.ConsciousnessDust > 0 then
      p.ConsciousnessDust = d.dust; p:CompleteUpdateDustNum()
    end
  end)
end

local function hideDeathScreens(d)
  for _, w in ipairs(FindAllOf('W_PlayerDead_C') or {}) do
    if not isTemplate(w) then
      local a = w:GetAddress()
      if d.vis[a] == nil then local ok, v = pcall(function() return w:GetVisibility() end); d.vis[a] = ok and v or 4 end
      pcall(function() w:SetVisibility(2) end) -- Hidden; its logic keeps running the respawn
    end
  end
  for _, w in ipairs(FindAllOf('W_ChangeDaysLeft_MenuWidget_C') or {}) do
    local ok, on = pcall(function() return w:IsActivated() end)
    if ok and on and not isTemplate(w) then pcall(function() w:DeactivateWidget() end) end
  end
end

local function showDeathScreensAgain(d)
  for _, w in ipairs(FindAllOf('W_PlayerDead_C') or {}) do
    local v = d.vis[w:GetAddress()]
    if v ~= nil then pcall(function() w:SetVisibility(v) end) end
  end
end

local function deathScreenActive()
  for _, w in ipairs(FindAllOf('W_PlayerDead_C') or {}) do
    local ok, on = pcall(function() return w:IsActivated() end)
    if ok and on and not isTemplate(w) then return true end
  end
  return false
end

local function tickDefeat()
  local d = S.defeat; if not d then return end
  local t = now()
  local p, pc = player()
  if t - d.t > 300 then showDeathScreensAgain(d); saveVeto(false); S.defeat = nil; return end
  undoDeathPenalty(p, d)
  if not d.dialog then
    hideDeathScreens(d)
    if pc then UI.blackout(pc, true) end
    if S.trip then return end -- the trip is still being closed
    local respawned = p and (p:GetAddress() ~= d.pawnAddr or t - d.t > 8)
    if not (p and levelName() and playerAlive(p) and respawned and not deathScreenActive()) then d.readyAt = nil; return end
    d.readyAt = d.readyAt or t
    if t - d.readyAt < S.resultDelay then return end
    showDeathScreensAgain(d)
    if pc then UI.blackout(pc, false) end
    if not d.menu then saveVeto(false); S.defeat = nil; return end
    d.dialog = Dialog.show(pc, 'yesno', L().dTitle, S.defeatBody(d.row, d.checkpoint))
    if not d.dialog then saveVeto(false); S.defeat = nil end
    return
  end
  local r = Dialog.poll(d.dialog)
  if not r then return end
  S.defeat = nil
  saveVeto(false)
  if r == 'yes' then
    if d.checkpoint then S.daily = d.daily end
    startTrip(d.row, nil, d.origin, d.arenaRow, d.checkpoint, true, d.support)
  elseif d.origin and d.origin.x and p then
    local l = p:K2_GetActorLocation()
    local far = levelName() ~= d.origin.lvl or (l.X - d.origin.x) ^ 2 + (l.Y - d.origin.y) ^ 2 > 3000 ^ 2
    if far then goBackTo(d.origin) end
  end
end

----------------------------------------------------------------------------- cutscene restore
-- Validate only the final scene sample, against the current arena and the
-- boss's corrected location. Reject distant story coordinates before tracing.
function S.sceneExitSpot(tr, pose, p, a, boss, post)
  if now() - pose.at > 1 or not tr.floorZ or not tr.wallC or not tr.wallR then return nil, 'stale or missing arena' end
  local x, y, z = pose.x, pose.y, pose.z
  local center, limit = tr.wallC, tr.wallR - 300
  if not (limit > 0 and (x - center.x)^2 + (y - center.y)^2 < limit^2
    and math.abs(z - tr.floorZ) < 600) then return nil, 'outside arena' end
  local bx, by = post.bx or a.x, post.by or a.y
  local dx, dy = bx - x, by - y
  local distance = math.sqrt(dx^2 + dy^2)
  local gap = 220
  if boss then pcall(function() gap = math.max(gap, boss.CapsuleComponent:GetScaledCapsuleRadius() + 100) end) end
  if not (distance > gap) then return nil, 'too close to boss' end
  -- The partner pawns may be created just after this frame.
  local partners = C.PhasePartners and C.PhasePartners[tr.nextRow or tr.row]
  if type(partners) == 'string' then partners = { partners } end
  for _, row in ipairs(partners or {}) do
    local other = Arenas[row]
    if other and (other.x - x)^2 + (other.y - y)^2 < 220^2 then return nil, 'partner spawn' end
  end
  -- The final shot can still contain Soul's double at the exact landing spot.
  local ignore = { live(nil, pose.double) }
  local g = traceDown(p, x, y, z + 120, z - 200, 'Pawn', ignore)
  if not (g and g <= z + 45 and g >= z - 180 and math.abs(g - tr.floorZ) < 450) then return nil, 'no solid floor' end
  local surface = traceDown(p, x, y, g + 200, g - 75, nil, ignore)
  if not (surface and math.abs(surface - g) < 75) then return nil, 'water or uneven surface' end
  if Arena.gateOnPath(a, x, y, g) or Arena.gateOnPath({ x = bx, y = by }, x, y, g) then return nil, 'smoke gate' end
  local radius, half = 42, 91
  pcall(function()
    radius = p.CapsuleComponent:GetScaledCapsuleRadius()
    half = p.CapsuleComponent:GetScaledCapsuleHalfHeight()
  end)
  if not (radius > 0 and radius <= half and half < 180) then return nil, 'invalid capsule' end
  -- Reject narrow ledges that support a ray at the center but not the player.
  local edge = radius * 0.75
  for _, offset in ipairs({ {edge, 0}, {-edge, 0}, {0, edge}, {0, -edge} }) do
    local floor = traceDown(p, x + offset[1], y + offset[2], g + 55, g - 55, 'Pawn', ignore)
    if not floor or math.abs(floor - g) > 40 then return nil, 'ledge' end
  end
  local lift = math.max(95, half + 4)
  local from = { X = x, Y = y, Z = g + lift }
  local blocked = K:CapsuleTraceSingleByProfile(p, from, { X = x, Y = y, Z = from.Z + 3 }, radius, half,
    FName('Pawn'), false, ignore, 0, {}, true, { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }, 0)
  if blocked ~= false then return nil, 'occupied' end
  local to = { X = bx - dx * 150 / distance, Y = by - dy * 150 / distance, Z = post.bz or tr.floorZ + 95 }
  if boss then ignore[#ignore + 1] = boss end
  local barrier = K:LineTraceSingleByProfile(p, from, to, FName('Pawn'), false, ignore, 0, {}, true,
    { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }, 0)
  if barrier ~= false then return nil, 'blocked approach' end
  local face = math.deg(math.atan(dy, dx))
  local yaw = pose.yaw
  if not (yaw and math.abs(yaw) <= 720 and math.cos(math.rad(yaw - face)) > 0) then yaw = face end
  return { x = x, y = y, z = g, yaw = yaw, lift = lift }
end

function S.placeCutsceneActors(tr, pose)
  local p, safe = player(), tr.cutSafe
  local f = S.fight
  local boss = f and live(f.cls, f.bossAddr)
  local a = (f and f.arena) or tr.arena
  local gb = a and (groundZ(a.x, a.y, a.z) or tr.floorZ or a.z)
  local post = { untilT = now() + 2, n = 0 }
  -- Keep the original safe position ready even if sampling or tracing fails.
  local spot
  if p and a then
    local wc, wr = tr.wallC or tr.arena or a, (tr.wallR or C.ArenaRadius or 5000) - 300
    if safe then
      local g = groundZ(safe.x, safe.y, safe.z)
      if g and (safe.x - wc.x) ^ 2 + (safe.y - wc.y) ^ 2 < wr * wr and math.abs(g - (tr.floorZ or gb)) < 600
        and not Arena.gateOnPath(a, safe.x, safe.y, g) then
        spot = { x = safe.x, y = safe.y, z = g }
      end
    end
    if not spot then
      local s = tr.startSpot
      if s and tr.arena and (a.x - tr.arena.x) ^ 2 + (a.y - tr.arena.y) ^ 2 < 3000 ^ 2 then
        spot = { x = s.x, y = s.y, z = s.z }
      else
        local x, y, z = standSpot(a, gb, C.PlayerDistance or 1500)
        spot = x and { x = x, y = y, z = z } or s
      end
    end
  end
  if boss and a then
    pcall(function() boss:SetActorEnableCollision(true) end)
    pcall(function() boss:SetActorHiddenInGame(false) end)
    -- The boss on its spawn point if the cutscene or the story left it elsewhere: off the floor, or
    -- more than 15 m away (the One-eyed Archer stayed on a rooftop outside the arena), facing you.
    local ok, l = pcall(function() return boss:K2_GetActorLocation() end)
    local d = ok and l and math.sqrt((l.X - a.x) ^ 2 + (l.Y - a.y) ^ 2)
    local why
    if not (ok and l) then why = nil
    elseif d > 1500 then why = string.format('%.0f m from its spawn point', d / 100)
    elseif l.Z < gb - 300 then why = 'below the floor'
    elseif l.Z > gb + 700 then why = string.format('%.0f m above the floor', (l.Z - gb) / 100) end
    if why then
      local yaw = a.yaw or 0
      if spot then yaw = math.deg(math.atan(spot.y - a.y, spot.x - a.x)) end
      pcall(function() boss.CharacterMovement:StopMovementImmediately() end)
      pcall(function() boss:K2_SetActorLocation({ X = a.x, Y = a.y, Z = gb + 120 }, false, {}, true) end)
      pcall(function() boss:K2_SetActorRotation({ Pitch = 0, Yaw = yaw, Roll = 0 }, true) end)
      pcall(function() boss.CharacterMovement:SetMovementMode(3, 0) end) -- falling: lands on the floor
      log('boss put back in the arena after its cutscene (' .. why .. ')')
      post.bx, post.by, post.bz = a.x, a.y, gb + 120
    elseif ok and l then
      post.bx, post.by, post.bz = l.X, l.Y, l.Z
    end
  end
  if p then
    pcall(function() p:SetActorEnableCollision(true) end)
    if pose and a and tr.phase == 'fight' and not tr.pendingVictory and C.MatchCutscenePosition ~= false then
      local ok, target, reason = pcall(S.sceneExitSpot, tr, pose, p, a, boss, post)
      if ok and target then
        local moved, result = pcall(teleportPlayer, target.x, target.y, target.z + target.lift, target.yaw)
        if moved and result ~= false then
          post.x, post.y, post.z, post.yaw, post.lift = target.x, target.y, target.z, target.yaw, target.lift
          log('cutscene position applied for ' .. (tr.nextRow or tr.row))
        else reason = 'teleport failed' end
      end
      if not post.x then log('cutscene position fallback: ' .. tostring(ok and reason or target)) end
    end
    if not post.x and spot then
      local bx, by = (post.bx or (a and a.x) or spot.x + 1), (post.by or (a and a.y) or spot.y)
      local yaw = math.deg(math.atan(by - spot.y, bx - spot.x))
      teleportPlayer(spot.x, spot.y, spot.z + 95, yaw)
      post.x, post.y, post.z, post.yaw = spot.x, spot.y, spot.z, yaw
    end
  end
  return post
end

local function afterCutscene(tr, post)
  local p = player()
  -- a cutscene can script hits on the player: give back the health you had before it
  if p and tr.cutHealth then
    local h = healthOf(p)
    if h and h.health and h.health < tr.cutHealth then setHealth(p, tr.cutHealth) end
  end
  -- (a cutscene's scripted hit can land seconds after it ends: Yubi's intro left you on the health
  -- floor 2.7 s later, which counted as a defeat)
  if tr.cutHealth then tr.cutGuard = { hp = tr.cutHealth, untilT = now() + 6 } end
  tr.cutHealth = nil
  tr.floorGrace = now() + 2
  -- (checked again for 2 s: what the story does a moment later is undone)
  tr.postCut = post or S.placeCutsceneActors(tr)
  tr.cutSafe = nil
  if p then
    pcall(function() p:SetActorHiddenInGame(false) end)
    holdPlayer(false)
  end
end

-- Health reached the lock floor: the fight is lost (handled entirely by the mod).
local function loseFight(tr, why)
  log('defeat: ' .. why)
  local lostT = clockStop(tr)
  if S.rush then S.rush.acc = S.rush.acc + lostT end
  tr.phase = 'lost'
  tr.defeatCheckpoint = S.checkpointFor(tr)
  tr.nextRow, tr.cutInfo, tr.prevBoss = nil, nil, nil
  despawnFight()
  local p = player()
  S.clearRevives(tr, p)
  fullHeal(p)
  restoreDust(true)
  if S.rush and S.rush.endless then -- a defeat ends the endless rush (score dialog, then the bell)
    endlessOver(tr)
    return
  end
  local body = S.defeatBody(tr.startRow, tr.defeatCheckpoint)
  if why == 'hitless' then body = L().hitlessFail .. string.char(10) .. body end
  S.queueResult(tr, 'yesno', L().dTitle, body)
end

-- Some damage goes straight through the combat system, bypassing OnDamage.
function S.onReplayDamage(self, amount, damageTags)
  local tr = S.trip
  if not (tr and tr.phase == 'fight' and tr.pawnAddr and not tr.cut and not S.mapBusy) then return end
  pcall(S.hits.character, tr, self, amount, damageTags)
end

-- Health reached the lock floor, or (hitless mode) a counted hit was taken.
local function checkFloor(tr, p)
  local status, impact = tr.statusDamage, tr.impactDamage
  local red = S.fight and S.fight.redEye
  if red and impact then red.hit = true end
  tr.statusDamage, tr.impactDamage = nil, nil
  if not S.lockOn or tr.phase ~= 'fight' or tr.cut or not p or (tr.floorGrace and now() < tr.floorGrace) then
    tr.lastHP, tr.floorSince = nil, nil
    return
  end
  local h = healthOf(p)
  if not (h and h.health and h.min) or (h.max and h.max <= 0) then
    tr.lastHP, tr.floorSince = nil, nil
    return
  end
  -- tester mode: health kept full, no defeat
  if S.tester then
    if h.max and h.health < h.max - 1 then setHealth(p, h.max) end
    tr.lastHP, tr.floorSince = nil, nil; return
  end
  local g = tr.cutGuard
  if g and now() < g.untilT then
    if g.hp and h.health < g.hp then setHealth(p, g.hp) end
    tr.lastHP, tr.floorSince = nil, nil; return
  end
  if tr.lastHP and h.health < tr.lastHP - 1 then
    -- A direct hit wins even when a status tick lands in the same update.
    if impact or (not status and not S.hits.statusActive(p, playerASC(p), ownedTags(p))) then
      tr.hits = (tr.hits or 0) + 1
    end
  end
  tr.lastHP = h.health
  if OPT.hitless and (tr.hits or 0) > 0 then loseFight(tr, 'hitless'); return end
  -- GE_LockHealth leaves the player at 0.01 HP. Other effects can hold
  -- Health_Min at current HP for more than 0.4 s, even at full health.
  if h.min <= 1 and h.health <= h.min + 0.5 then
    local t = now()
    tr.floorSince = tr.floorSince or t
    if t - tr.floorSince < 0.4 then return end
    if tr.reviveUntil then
      if t < tr.reviveUntil then return end
    elseif not OPT.hitless then
      tr.revives = tr.revives or {}
      local revived = S.recovery.tryRevive(p, playerASC(p), tr.revives, function() return ownedTags(p) end)
      if revived then
        log('activated native replay revival: ' .. revived)
        tr.reviveUntil = t + 6
        return
      end
    end
    tr.floorSince, tr.reviveUntil = nil, nil
    loseFight(tr, string.format('health floor (%s, HP %.2f, minimum %.2f)', tr.row, h.health, h.min))
  else
    tr.floorSince, tr.reviveUntil = nil, nil
  end
end

-- Reuse the normal streaming and landing checks for a change of elevation.
-- Keep the trip, rewards, clock and original bell across the move.
function S.moveMountainArena(tr, row, advancing)
  if advancing and not tr.mountainFallback and C.PlayCutscenes ~= false then
    local ok, err = pcall(S.mountainPan, tr)
    if not ok then
      S.finishMountainShot(tr)
      log('Huangxing: lower camera unavailable: ' .. tostring(err))
    end
  end
  pcall(Arena.openFogDoors)
  Arena.removeWalls()
  tr.row, tr.arena = row, arenaOf(tr, row)
  tr.mountainMove = advancing
  tr.phaseLayerRow, tr.phaseLayerAt = nil, nil
  tr.nextRow, tr.cutInfo, tr.prevBoss, tr.postCut = nil, nil, nil, nil
  tr.landed, tr.pulled, tr.settle, tr.startSpot = nil, nil, nil, nil
  tr.fellFix, tr.fellAt, tr.isoAt = nil, nil, nil
  tr.phase, tr.t = 'mountain-fade', now()
  if not tr.mountainShot then fade(true, 0.45) end
  log('Huangxing: streaming ' .. tr.arena.id)
end

-- Replace the failed attempt at the selected phase and return the player to the start spot.
local function retryInPlace(tr, checkpoint)
  local p = player()
  local row, idx, total = checkpoint and checkpoint.row or tr.startRow, checkpoint and checkpoint.idx or 1, tr.total
  if tr.startRow == YUCONG_PHASES[1] then
    row, idx, total = S.yucongAttempt(checkpoint)
    if checkpoint and checkpoint.idx ~= idx then checkpoint = { row = row, idx = idx, drops = checkpoint.drops } end
  end
  despawnFight()
  if tr.prevBoss then
    local old = live(tr.prevBoss.cls, tr.prevBoss.addr)
    if old then Arena.removeActor(old, true) end
    tr.prevBoss = nil
  end
  tr.phaseLayerRow = row
  tr.phaseLayerAt = S.openArenaLayers(tr, row) and now() or nil
  sweepArena(tr.arena, tr, true) -- every monster of the previous attempt (summons included)
  if p then
    pcall(function() p:SetActorEnableCollision(true) end)
    pcall(function() p:SetActorHiddenInGame(false) end)
  end
  local returnDown = row == 'BP_Monster_MBoss' and not tr.arenaRow and tr.arena.id ~= Arenas[row].id
  local s = not returnDown and tr.startSpot
  if s then
    local g = groundZ(s.x, s.y, s.z)
    teleportPlayer(s.x, s.y, (g or s.z) + 95, s.yaw)
  end
  holdPlayer(false)
  S.clearRevives(tr, p)
  fullHeal(p)
  -- F8, Fight again and Hitless all replace the attempt through this path.
  S.refillMedicine(tr)
  if checkpoint and S.rush then S.rush.checkpoint = true end
  tr.resultPrompt = nil
  restoreDust(true)
  tr.row, tr.idx, tr.total = row, idx, total
  tr.retryPhase, tr.defeatCheckpoint = checkpoint, nil
  if tr.dropSources then tr.dropSources = checkpoint and checkpoint.drops or {} end
  tr.nextRow, tr.cutInfo, tr.cutSafe, tr.cutHealth, tr.cutCaught = nil, nil, nil, nil, nil
  tr.cutGuard, tr.postCut, tr.floorSince, tr.reviveUntil = nil, nil, nil, nil
  tr.engagedAt = nil
  tr.clock = nil
  tr.pendingIntro, tr.introPlayed, tr.pendingVictory, tr.rushDone = nil, nil, nil, nil
  tr.hits, tr.lastHP, tr.counted = 0, nil, nil
  tr.statusDamage, tr.impactDamage = nil, nil
  tr.phaseFixed, tr.phaseStartAcc = nil, nil
  tr.splits, tr.splitBase = nil, nil
  tr.floorGrace = now() + 2
  if row == 'BP_Monster_MBoss' then tr.mountainFallback = nil end
  if returnDown then S.moveMountainArena(tr, row, false); return end
  spawnBoss(tr.row, true)
  tr.phase = 'fight'
  if not tr.phaseLayerAt then S.refreshMirrorwoodWeather(tr.mirrorwoodSky, tr) end
  fightToast(tr.row)
end

local function tryRetry(tr, checkpoint)
  local ok, e = pcall(retryInPlace, tr, checkpoint)
  if not ok then log('retry failed: ' .. tostring(e)); returnToBell() end
end

local function tickLost(tr)
  local r = Dialog.poll(tr.lost)
  if not r then return end
  tr.lost = nil
  if r == 'yes' then tryRetry(tr, tr.defeatCheckpoint) else returnToBell() end
end

-- Quick restart (RestartKey, or "Fight again" after a victory): any time in the arena.
restartFight = function()
  local tr = S.trip
  if tr and tr.phase == 'rush-retry' and not tr.travelDialog then S.resumeRushTravel(tr); return end
  if not (tr and (tr.phase == 'fight' or tr.phase == 'won' or tr.phase == 'lost')) then return end
  if tr.playerDead or S.defeat or tr.rushDone then return end
  local t = now()
  if tr.restartAt and t - tr.restartAt < 1.5 then return end
  tr.restartAt = t
  if tr.victory then Dialog.close(tr.victory); tr.victory = nil end
  if tr.lost then Dialog.close(tr.lost); tr.lost = nil end
  if tr.cut then pcall(Cut.cleanup, tr.cut); tr.cut = nil end
  log('fight restarted')
  if tr.phase ~= 'lost' then
    local t2 = clockStop(tr)
    if S.rush and tr.phase ~= 'won' then S.rush.acc = S.rush.acc + t2 end
  end
  toast(L().restart, 2)
  tryRetry(tr)
end

-- Apply the gameplay arena independently of whether a cinematic is watched, skipped, or disabled.
function S.openArenaLayers(tr, row)
  row = row or tr.row
  local a = arenaOf(tr, row) or tr.arena
  local ok, n = pcall(Arena.activateLayers, a.cell)
  local activated = ok and n > 0
  if activated then log('activated ' .. n .. ' data layers for ' .. row .. ' (' .. table.concat(Arena.lastActivated or {}, ', ') .. ')') end
  local pavilionOk, pavilionChanged = Arena.setFinalPavilion(row, tr.arenaRow)
  if pavilionChanged then log('updated the final pavilion layers for ' .. row) end
  local originalArena = Arenas[tr.arenaRow or tr.startRow] or a
  local sky = originalArena.season
  if sky == 'Summer' and not tr.arenaRow and row == 'BP_Monster_ChiLian_P2' then
    sky = 'BaiChilian'
  end
  tr.mirrorwoodSky = sky
  if sky then S.refreshMirrorwoodFlowers(tr) end
  local mirrorwoodChanged = Arena.setMirrorwoodSeason(sky)
  if mirrorwoodChanged then log('Mirrorwood layers for ' .. row .. ': ' .. sky) end
  return activated or (pavilionOk and pavilionChanged) or mirrorwoodChanged, mirrorwoodChanged
end

function S.phaseLayersReady(tr, t)
  if not tr.phaseLayerAt then return true end
  local elapsed = t - tr.phaseLayerAt
  return elapsed >= 0.25 and (elapsed >= 5 or streamingDone())
end

----------------------------------------------------------------------------- trip tick
local IN_ARENA = { settle = true, fight = true, won = true, lost = true, ['rush-next'] = true }
local BLACK = { closing = false, fading = true, loading = true, streaming = true, settle = true,
  ['return-fade'] = true, ['return-loading'] = true, ['return-streaming'] = true, ['return-settle'] = true }

function S.fightHUD(tr)
  local c = tr.clock
  if not (OPT.timer or OPT.hits) or not c or not (c.on or c.acc > 0) or tr.cut then return end
  if tr.phase ~= 'fight' and tr.phase ~= 'won' and tr.phase ~= 'lost' and tr.phase ~= 'rush-next' then return end
  local txt
  if OPT.timer then
    if S.rush then
      local r = S.rush
      local tag = r.endless and string.format(L().endlessTag, r.i - 1) or string.format(L().rushTag, r.i, #r.rows)
      -- A stopped clock has already been added to the rush total.
      txt = tag .. '   ' .. Records.fmt(r.acc + (c.on and c.acc or 0))
    else
      txt = Records.fmt(c.acc)
      local key = fightKey(tr)
      if tr.pbKey ~= key then tr.pbKey = key; local rec = Records.get(key); tr.pbBest = rec and rec.best end
      if tr.pbBest then txt = txt .. '      ' .. string.format(L().pbTimer, Records.fmt(tr.pbBest)) end
    end
  end
  if OPT.hits then
    local hits = string.format(L().hitsHud, tr.hits or 0)
    txt = txt and (txt .. '      ' .. hits) or hits
  end
  return txt
end

function S.streamArena(tr, p, t)
  local a = tr.arena
  local _, changed = S.openArenaLayers(tr)
  tr.waitForSeason = changed
  spawnStreamer(a.x, a.y, a.z)
  tr.phase, tr.t = 'streaming', t
end

local function tickTrip()
  local tr = S.trip
  if not tr then
    if S.checkReturn and not S.defeat and now() >= S.checkReturn then
      S.checkReturn = now() + 1
      local pawn, level = player(), levelName()
      if pawn and level and playerAlive(pawn) then
        S.returnDeadline = S.returnDeadline or now() + 20
        if now() > S.returnDeadline then S.checkReturn = nil; return end
        local origin, status = S.bellReturn.lookup(MOD_DIR, Find.first('PBZSaveLoadSubsystem'),
          level, pawn:K2_GetActorLocation(), bellTarget, nearestBell)
        if status ~= 'wait' then S.checkReturn = nil end
        if origin then
          log('resuming interrupted return to ' .. origin.bell)
          saveVeto(true)
          goBackTo(origin)
        end
      end
    end
    return
  end
  local t = now()
  local p, pc = player()
  local cur = levelName()
  if not cur and pc and (tr.phase == 'loading' or tr.phase == 'return-loading')
    and pc:GetFullName():find('StartMenu', 1, true) then
    S.trip, S.rush, S.daily = nil, nil, nil
    saveVeto(false)
    S.checkReturn = MOD_DIR and t + 2
    return
  end
  if tr.startRow == 'BP_Monster_LengTu' or tr.startRow == 'BP_Monster_MengHua' then
    local ok, err = pcall(S.soulrend.update, tr, p, cur, t, spawnActor)
    if not ok then
      pcall(S.soulrend.close, tr)
      if not tr.sceneryWarning then tr.sceneryWarning = true; log('Soulrend scenery unavailable: ' .. tostring(err)) end
    end
  end
  if tr.phaseLayerAt and not tr.nextRow and S.phaseLayersReady(tr, t) then
    tr.phaseLayerAt = nil
    S.refreshMirrorwoodWeather(tr.mirrorwoodSky, tr)
  end
  -- full-screen black overlay (survives the game's own level-start fades)
  trace('trip phase ' .. tostring(tr.phase))
  if pc then UI.blackout(pc, not tr.mountainShot and (BLACK[tr.phase] == true or tr.autoRetryAt ~= nil or tr.phaseLayerAt ~= nil or (tr.cut and tr.cut.skipping == true))) end

  if tr.phase == 'mountain-fade' then
    if t - tr.t > 0.45 then
      S.openArenaLayers(tr)
      spawnStreamer(tr.arena.x, tr.arena.y, tr.arena.z)
      tr.phase, tr.t = 'streaming', t
    end
    return
  elseif tr.phase == 'closing' then
    if t - tr.t > 0.6 then
      fade(true, 0.4); toast(L().travel, 4)
      tr.phase = 'fading'; tr.t = t
    end

  elseif tr.phase == 'fading' then
    if t - tr.t > 0.5 then
      if not cur then
        if t - tr.t > 10 then endTrip(string.format(L().fail, 'no player')); fade(false) end
      elseif cur ~= tr.arena.lvl then
        -- other region: the game's own level transfer, landing at that region's bell nearest to
        -- the arena (never inside the arena itself, whose story encounter is still live there)
        local ok, e = pcall(function()
          local land = nearestBell(tr.arena.lvl, tr.arena)
          local sls = assert(Find.first('PBZSaveLoadSubsystem'), 'travel subsystem unavailable')
          S.bellReturn.arm(MOD_DIR, sls, tr.origin, tr.arena, land)
          tr.origin.crossed = tr.origin.returnPath ~= nil
          tr.origin.landing = land
          if S.lockOn then setHealthLock(p, false); S.lockOn = false end -- never saved with the lock on
          saveVeto(false) -- the level transfer needs its own save; the veto is re-armed on arrival
          local target = land and xform(land.x, land.y, land.z, land.yaw) or xform(tr.arena.x, tr.arena.y, tr.arena.z + 150, 0)
          -- LoadMapPost can run inside TeleportTo. It must see an expected transfer.
          tr.phase, tr.t = 'loading', t
          if S.rush then log('boss rush: transferring from ' .. cur .. ' to ' .. tr.arena.lvl) end
          return sls:TeleportTo(FName(tr.arena.lvl), target, FName('None'))
        end)
        if (not ok or e == false) and not S.mapBusy and t >= S.mapReadyAt then
          if S.retryRushTravel(tr, e) then return end
          endTrip(string.format(L().fail, tostring(e))); fade(false)
        end
        return -- no more reads from the departing world
      else
        -- A quit-to-menu save can also capture a same-world replay.
        if MOD_DIR and tr.origin.bell ~= 'None' then
          local ok, err = pcall(S.bellReturn.arm, MOD_DIR, Find.first('PBZSaveLoadSubsystem'),
            tr.origin, tr.arena, tr.origin.landing or nearestBell(cur, tr.arena))
          if not ok then log('could not remember starting bell: ' .. tostring(err)) end
        end
        S.streamArena(tr, p, t)
      end
    end

  elseif tr.phase == 'loading' then
    if p and cur == tr.arena.lvl then fade(true, 0.01) end -- keep the landing bell hidden
    if p and cur == tr.arena.lvl and t - tr.t > 1 then
      saveVeto(true)
      if S.rush then log('boss rush: arrived in ' .. cur .. ' for ' .. tr.startRow) end
      S.streamArena(tr, p, t)
    elseif t - tr.t > 120 then
      if S.retryRushTravel(tr, 'loading timeout') then return end
      endTrip(string.format(L().fail, 'loading timeout'))
    end

  elseif tr.phase == 'streaming' then
    if t - (tr.isoAt or 0) > 0.5 then tr.isoAt = t; isolate(tr.arena) end
    local high = tr.arena.id == 'MBoss02_Seq094'
    local g, _, depth = groundZ(tr.arena.x, tr.arena.y, tr.arena.z)
    if high and g and (math.abs(g - tr.arena.z) > 600 or (depth or 3000) >= 120) then g = nil end
    if g and t - tr.t > 1.5 and (not tr.waitForSeason or t - tr.t > 5 or streamingDone()) then
      local ok, e = pcall(arrive)
      if not ok then
        if S.retryRushTravel(tr, e) then return end
        endTrip(string.format(L().fail, tostring(e))); fade(false)
      end
    elseif not tr.pulled and p and t - tr.t > (high and 1.5 or 10) then
      -- The arena is slow to stream in (sometimes an area you just left: Jian Ou right after the
      -- Seven Stars Disciple). You are the game's main streaming source: wait above the arena,
      -- held in the air behind the black screen (and unable to die), until it is there.
      tr.pulled = true
      if C.NoDeathInReplay ~= false and not S.lockOn then S.lockOn = setHealthLock(p, true) end
      teleportPlayer(tr.arena.x, tr.arena.y, tr.arena.z + 500, 0)
      holdPlayer(true)
      log('arena slow to stream in: waiting above it')
    elseif t - tr.t > (C.StreamTimeout or 45) then
      if high and tr.startRow == 'BP_Monster_MBoss' and not tr.arenaRow then
        log('Huangxing: no collision in the upper arena, recovering at the lower arena')
        tr.mountainFallback = true
        S.moveMountainArena(tr, tr.row, tr.mountainMove)
        return
      end
      log('arena did not load: ' .. tostring(tr.row))
      if S.retryRushTravel(tr, 'streaming timeout') then return end
      returnToBell()
      toast(string.format(L().fail, L().noload), 5)
    end

  elseif tr.phase == 'settle' then
    if tr.waitOutlaw then
      local wait = tr.waitOutlaw
      if t < wait.deadline then
        if t < wait.check then return end
        wait.check = t + 0.4
        if not S.outlaw.source(p) then return end
      end
      tr.waitOutlaw = nil
      local ok, err = pcall(spawnBoss, tr.row, true)
      if not ok then
        if not S.retryRushTravel(tr, err) then returnToBell(); toast(string.format(L().fail, tostring(err)), 5) end
        return
      end
    end
    if not tr.landed and settled(tr.settle, t, tr.arena.id == 'MBoss02_Seq094') then tr.landed = t end
    local bossReady = S.fight and S.fight.bossAddr
    if tr.landed and (bossReady or t - tr.landed > 8) then
      local checked, ready = pcall(S.finishArena, tr, t, p)
      if not checked or ready == nil then
        log('arena placement failed: ' .. (checked and 'no clear approach to boss' or tostring(ready)))
        if S.retryRushTravel(tr, checked and 'no clear approach' or ready) then return end
        holdPlayer(false)
        returnToBell()
        toast(string.format(L().fail, L().noSpot), 5)
        return
      end
      if not ready then return end
      if tr.mountainMove and bossReady and pc and C.PlayCutscenes ~= false and not tr.pendingIntro then
        local ok, done = pcall(S.mountainReveal, tr, t, pc)
        if ok and not done then return end
        if not ok then
          log('Huangxing camera unavailable: ' .. tostring(done))
          S.finishMountainShot(tr)
        end
      end
      local ok, e = pcall(beginFight)
      if not ok then endTrip(string.format(L().fail, tostring(e))); fade(false) end
    end

  elseif tr.resultPrompt and (tr.phase == 'won' or tr.phase == 'lost') then
    local prompt = tr.resultPrompt
    if t >= prompt.at and pc then
      tr.resultPrompt = nil
      local handle = Dialog.show(pc, prompt.kind, prompt.title, prompt.body)
      if tr.phase == 'won' then
        tr.victory = handle
        if not handle then victoryFallback() end
      else
        tr.lost = handle
        if not handle then returnToBell() end
      end
    end
  elseif tr.phase == 'won' then
    tickVictory(tr)

  elseif tr.phase == 'rush-next' or tr.phase == 'rush-prepare' then
    if tr.phase == 'rush-prepare' or t - tr.t >= S.resultDelay then nextRushBoss(); return end

  elseif tr.phase == 'rush-retry' then
    if tr.autoRetryAt then
      if t >= tr.autoRetryAt then S.resumeRushTravel(tr) end
    elseif tr.travelDialog then
      local answer = Dialog.poll(tr.travelDialog)
      if answer == 'yes' then S.resumeRushTravel(tr)
      elseif answer == 'timeout' then
        tr.travelDialog = nil
        toast(string.format(L().keys, C.RestartKey or 'F8', C.AbandonKey or 'F7'), 3600)
      elseif answer then returnToBell() end
    end
    return

  elseif tr.phase == 'lost' then
    tickLost(tr)

  elseif tr.phase == 'return-fade' then
    if t - tr.t > 0.5 then
      local o = tr.origin
      if cur and o.lvl and (cur ~= o.lvl or o.crossed) then
        restoreTriggers()
        holdPlayer(true)    -- the arena floor may be in a layer that is about to be switched off
        local _, previousSky = Arena.restoreLayers()
        tr.restoreMirrorwood = previousSky
        codexRestore(S.codexSnap)
        restoreDust(true)   -- before the level transfer saves
        if S.testerImmuneOff then S.testerImmuneOff() end -- (never saved with the tester immunity)
        tr.dustBase = nil
        saveVeto(false)
        tr.phase, tr.t = 'return-loading', t
        local ok, e = pcall(function()
          return Find.first('PBZSaveLoadSubsystem'):TeleportTo(FName(o.lvl), xform(o.x, o.y, o.z, o.yaw), FName(o.bell))
        end)
        if not ok or e == false then
          log('return failed: ' .. tostring(e))
          holdPlayer(false)
          endTrip(nil); fade(false); return
        end
        return
      else
        spawnStreamer(o.x, o.y, o.z)
        tr.phase = 'return-streaming'; tr.t = t
      end
    end

  elseif tr.phase == 'return-streaming' then
    local o = tr.origin
    local g = bellFloor(o.x, o.y, o.z)
    if (g and t - tr.t > 1) or t - tr.t > (C.StreamTimeout or 45) then
      teleportPlayer(o.x, o.y, (g or o.z) + 95, o.yaw)
      holdPlayer(true)
      tr.settle = { x = o.x, y = o.y, z = g or o.z, yaw = o.yaw, t = t }
      tr.phase = 'return-settle'
    end

  elseif tr.phase == 'return-settle' then
    if settled(tr.settle, t, true) then
      local st = tr.settle
      S.bellReturn.clear(tr.origin)
      fade(false, 0.8); endTrip(nil)
      S.landing = { x = st.x, y = st.y, z = bellFloor(st.x, st.y, st.z) or st.z, yaw = st.yaw, untilT = t + 8,
        bell = tr.origin and tr.origin.bell, lvl = tr.origin and tr.origin.lvl, days0 = tr.days0 }
    end

  elseif tr.phase == 'return-loading' then
    local there = p and cur == tr.origin.lvl and t - tr.t > 2
    if there and tr.origin.returnPath then
      local l = p:K2_GetActorLocation()
      there = (l.X-tr.origin.x)^2 + (l.Y-tr.origin.y)^2 < 1500^2
    end
    if there then
      holdPlayer(false)
      local o = tr.origin
      S.bellReturn.clear(tr.origin)
      fade(false, 0.8); endTrip(nil)
      if o.x then S.landing = { x = o.x, y = o.y, z = bellFloor(o.x, o.y, o.z) or o.z, yaw = o.yaw, untilT = t + 10, days0 = tr.days0 } end
    elseif p and cur == tr.origin.lvl and t - tr.t > 6 then
      -- The native transfer reached the right map but left the pawn at
      -- another bell. Finish using the regular same-map landing checks.
      spawnStreamer(tr.origin.x, tr.origin.y, tr.origin.z)
      tr.phase, tr.t = 'return-streaming', t
    elseif t - tr.t > 120 then holdPlayer(false); endTrip(nil); fade(false) end
  end
  if not S.trip then return end

  -- fight clock (and its display)
  clockTick(tr, p)
  if pc then
    local txt = S.fightHUD(tr)
    if txt or S.hudShown then
      pcall(UI.timer, pc, txt)
      S.hudShown = txt ~= nil
    end
  end

  -- Never let you fall out of the arena. An arena floor in a late data layer (Rouge's tower top)
  -- can get its collision after you were placed on it, a cutscene can leave you over a void, and in
  -- a replay a fall into a chasm cannot kill you (the health lock): you would fall until the engine
  -- removes you below the world, and the game hung on a white screen (Hunt by the waterfall).
  -- In the first seconds a small drop counts; later only a real fall (15 m below the arena).
  local inArena = tr.phase == 'fight' or tr.phase == 'won' or tr.phase == 'lost' or tr.phase == 'rush-next'
  if inArena and tr.startSpot and not tr.cut and p and t - (tr.fellAt or 0) > 1 then
    local ok, l = pcall(function() return p:K2_GetActorLocation() end)
    local s = tr.startSpot
    local floor = s.z
    local pa = arenaOf(tr, tr.row); if pa and pa.z and pa.z < floor then floor = pa.z end -- a later phase's lower arena
    local early = tr.fightAt and t - tr.fightAt < 10
    if ok and l and l.Z < floor - (early and 500 or 1500) then
      tr.fellAt = t
      tr.fellFix = (tr.fellFix or 0) + 1
      local a = tr.arena
      if tr.fellFix >= 2 and a and standSpot then
        -- (falling again: the spot is over a hole, Huangxing's floor opened after a finished
        -- playthrough; a new spot with a floor at the fight's own level, around the boss)
        local x, y, z = standSpot(a, tr.floorZ or s.z, 1000 + 250 * (tr.fellFix % 3))
        if not x then x, y, z = s.x, s.y, s.z end
        local yaw = math.deg(math.atan(a.y - y, a.x - x))
        teleportPlayer(x, y, z + 95, yaw)
        tr.startSpot = { x = x, y = y, z = z, yaw = yaw }
      elseif tr.fellFix % 2 == 1 or not a then
        teleportPlayer(s.x, s.y, s.z + 95, s.yaw)
      else
        -- the arrival spot gives way (past the edge of a small arena): stand 4 m from the boss's spawn point
        local dx, dy = s.x - a.x, s.y - a.y
        local d = math.sqrt(dx * dx + dy * dy); if d < 1 then dx, dy, d = 1, 0, 1 end
        local x, y = a.x + dx / d * 400, a.y + dy / d * 400
        local g = groundZ(x, y, a.z + 200)
        teleportPlayer(x, y, (g or a.z) + 95, math.deg(math.atan(a.y - y, a.x - x)))
        tr.startSpot = { x = x, y = y, z = g or a.z, yaw = math.deg(math.atan(a.y - y, a.x - x)) }
      end
      log(string.format('player fell below the arena (%.0f m under the start spot): put back (%d)', (s.z - l.Z) / 100, tr.fellFix))
    end
  end

  -- Your character is gone (removed below the world, or by the game): ask the game to give you one
  -- back, then leave the replay; never stay in a replay without a character.
  if IN_ARENA[tr.phase] and not p and pc then
    tr.noPawnAt = tr.noPawnAt or t
    if t - tr.noPawnAt > 2 and not tr.pawnRestarted then
      tr.pawnRestarted = true
      local ok, e = pcall(function() libs(); GS:GetGameMode(pc):RestartPlayer(pc) end)
      log('player character lost in the replay: restart ' .. (ok and 'requested' or ('failed: ' .. tostring(e))))
    elseif t - tr.noPawnAt > 8 then
      log('player character still missing: replay ended')
      endTrip(nil)
      return
    end
  elseif p then
    tr.noPawnAt = nil
    if tr.pawnRestarted then tr.pawnRestarted = nil; log('player character back: returning to the bell'); returnToBell(); return end
  end

  -- some cutscenes let go of the player in mid-air before they end: never let you fall
  if tr.cut and tr.cutSafe and p then
    local ok, l = pcall(function() return p:K2_GetActorLocation() end)
    if ok and l and l.Z < tr.cutSafe.z - 300 then
      local s = tr.cutSafe
      local g = groundZ(s.x, s.y, s.z)
      teleportPlayer(s.x, s.y, (g or s.z) + 95, s.yaw)
      holdPlayer(true)
      if not tr.cutCaught then tr.cutCaught = true; log('caught the player falling during the cutscene') end
    end
  end

  -- subtitles, and the game's own hold-to-skip prompt
  if tr.cut then pcall(Cut.tick, tr.cut) end

  -- cutscene finished or skipped?
  if tr.cut and t - tr.cut.started > 1.0 and not Cut.isPlaying(tr.cut) then
    local skipped, pending = tr.cut.skipping, Cut.pendingToast
    local pose = tr.cut.trackExit and tr.cut.exitPose
    if tr.cut.trackExit and not pose then
      log('cutscene position fallback for ' .. tostring(tr.cut.path) .. ': ' .. (tr.cut.exitError or 'no clear final player double'))
    end
    local follow = tr.pendingVictory and tr.cut.nextEnding
    -- Stop() can immediately return the camera to Soul. Move him first, then
    -- reuse the placement for recovery without teleporting him a second time.
    local post
    if tr.cut.trackExit and not tr.pendingVictory then
      local ok, result = pcall(S.placeCutsceneActors, tr, pose)
      if ok then
        post = result
        post.snapCamera = post.x ~= nil
      else log('cutscene placement failed: ' .. tostring(result)) end
    end
    pcall(Cut.cleanup, tr.cut, true, post); tr.cut = nil
    -- Keep the original player position and health until the entire ending is over.
    if follow and p then
      local ok, h = pcall(Cut.play, follow, nil, p)
      if ok and h then
        tr.cut, tr.outroPlayed = h, follow.path
        h.waitSkipRelease = skipped
        log('ending cutscene: ' .. follow.path)
        return
      end
      log('ending continuation failed: ' .. tostring(h))
    end
    if tr.phase == 'fight' and S.openArenaLayers(tr) then tr.phaseLayerAt = t end
    pcall(afterCutscene, tr, post)
    if not tr.phaseLayerAt then S.refreshMirrorwoodWeather(tr.mirrorwoodSky, tr) end
    -- skipped by hand, the scene's last frames reset the music: the fight's music again (it stayed
    -- silent after a skipped intro)
    if tr.pendingVictory then
      tr.pendingVictory = nil
      showVictory(tr)
    else
      if skipped then tr.musicAgainAt = now() + 0.8 end
      if pending then toast(pending[1], pending[2]) end
    end
  end

  if tr.musicAgainAt and t > tr.musicAgainAt and not tr.cut and not tr.phaseLayerAt then
    tr.musicAgainAt = nil
    pcall(function() local ms = musicSubsystem(); if ms then ms:UpdateGameplayMusic(false) end end)
    if S.fight then pcall(bossMusic, tr, S.fight, false, true) end
  end

  -- the first 2 s after a cutscene: you or the boss moved far again (out of the arena, under it) by
  -- the story are put back
  local pcut = tr.postCut
  if pcut and not tr.cut then
    if t > pcut.untilT or pcut.n >= 4 then tr.postCut = nil
    elseif t - (pcut.at or 0) > 0.25 then
      pcut.at = t
      local function moved(o, x, y, z)
        local ok, l = pcall(function() return o:K2_GetActorLocation() end)
        return ok and l and ((l.X - x) ^ 2 + (l.Y - y) ^ 2 > 2000 ^ 2 or l.Z < z - 300)
      end
      if p and pcut.x and moved(p, pcut.x, pcut.y, pcut.z) then
        pcut.n = pcut.n + 1
        teleportPlayer(pcut.x, pcut.y, pcut.z + (pcut.lift or 95), pcut.yaw)
        if pcut.snapCamera then pcall(Cut.snapCamera, pc, p, pcut.yaw) end
        log('moved away after the cutscene: restored the selected position')
      end
      -- (the boss only when it fell under the floor or is far away: Leng Tu teleports to his own
      -- phase points on purpose, and pulling him back broke his fight)
      local fb = S.fight
      local b = fb and pcut.bx and live(fb.cls, fb.bossAddr)
      local bl = b and select(2, pcall(function() return b:K2_GetActorLocation() end))
      if b and type(bl) ~= 'string' and bl and (bl.Z < pcut.bz - 420 or (bl.X - pcut.bx) ^ 2 + (bl.Y - pcut.by) ^ 2 > 8000 ^ 2) then
        pcut.n = pcut.n + 1
        pcall(function() b.CharacterMovement:StopMovementImmediately() end)
        pcall(function() b:K2_SetActorLocation({ X = pcut.bx, Y = pcut.by, Z = pcut.bz }, false, {}, true) end)
        log('boss moved away after the cutscene: put back')
      end
    end
  end

  -- keep the arena isolated while we are in it (cells keep streaming in): once a second, the
  -- characters around it and one list of story triggers (each list every few seconds)
  -- (the two halves in separate updates, and every 2 s once the fight has run 15 s: done in one
  -- update every second, it was a hitch you could feel every second)
  if IN_ARENA[tr.phase] then
    local period = (tr.fightAt and t - tr.fightAt > 15) and 2.0 or 1.0
    if t - (tr.isoAt or 0) > period then
      tr.isoAt = t
      tr.isoStep = 2
      tr.trigList = (tr.trigList or 0) % #TRIGGER_CLASSES + 1
      local prof = S.prof
      local started = prof and now()
      disableTriggers(tr.arena, tr.trigList)
      if prof then prof.add('arena triggers', now() - started) end
    elseif tr.isoStep == 2 and t - tr.isoAt > 0.3 then
      tr.isoStep = nil
      local prof = S.prof
      local started = prof and now()
      clearArena(tr)
      if prof then prof.add('arena actors', now() - started) end
      restoreDust(false)
    end
  end

  -- next phase
  if tr.phase == 'fight' and tr.nextRow and not tr.cut and t >= tr.nextAt then
    local row = tr.nextRow
    if row == 'BP_Monster_MBossVariants' and tr.startRow == 'BP_Monster_MBoss' and not tr.arenaRow then
      tr.phaseStartAcc = clockStop(tr)
      tr.idx = (tr.idx or 1) + 1
      S.moveMountainArena(tr, row, true)
      return
    end
    if tr.phaseLayerRow ~= row then
      tr.phaseLayerRow = row
      tr.phaseLayerAt = S.openArenaLayers(tr, row) and t or nil
    end
    if not S.phaseLayersReady(tr, t) then return end
    if row == 'BP_Monster_LeiDang_P2' then
      -- Seq123-4 can leave story actors in the arena when skipped. Clear them before
      -- creating the replay actor, which must never be part of the sequence's cleanup.
      clearArena(tr)
    end
    tr.nextRow, tr.phaseLayerAt = nil, nil
    local ok, e = pcall(spawnBoss, row, true)
    if ok then
      tr.row, tr.idx = row, (tr.idx or 1) + 1
      tr.phaseStartAcc = tr.clock and tr.clock.acc or 0
      S.refreshMirrorwoodWeather(tr.mirrorwoodSky, tr)
      fightToast(row)
    else log('next phase failed: ' .. tostring(e)) end
  end
end

----------------------------------------------------------------------------- fight tick
-- The replay boss's AI component (SGameAI, on its AI controller); found once, then by address.
local AI_CLASS = '/SGameAI/BP_SGameAIComponent.BP_SGameAIComponent_C'
local function aiComponent(f, boss)
  local c = live('SGameAIComponent', f.aiAddr)
  if c then return c end
  pcall(function()
    local x = boss.Controller:GetComponentByClass(Find.class(AI_CLASS))
    if valid(x) then c = x end
  end)
  if not c and (f.aiTries or 0) < 3 then
    f.aiTries = (f.aiTries or 0) + 1
    for _, o in ipairs(FindAllOf('SGameAIComponent') or {}) do
      local ok, pw = pcall(function() return o.Pawn end)
      if ok and valid(pw) and pw:GetAddress() == boss:GetAddress() then c = o; break end
    end
  end
  if c then f.aiAddr = Find.keep(c) end
  return c
end

-- Story intros keep some bosses waiting in the air until the story starts the fight; a replay has
-- no story, so that state is released. It can come back right after (Hunt then hovered for good
-- after his intro): the fight tick checks again for a few seconds after the boss wakes up.
local function releaseIntroWait(f, boss, ai, again)
  local tags = ownedTags(boss)
  if not (tags['AI.InfinityWaiting'] or tags['AI.DisableCombatAI']) then return false end
  if not valid(PAL) then PAL = StaticFindObject('/Script/ProjectPBZ.Default__PBZAbilityBlueprintLibrary') end
  for _, t in ipairs({ 'AI.InfinityWaiting', 'AI.DisableCombatAI' }) do
    if tags[t] then pcall(function() PAL:RemoveLooseGameplayTag(boss, { TagName = FName(t) }, false) end) end
  end
  if tags['CharacterState.Space.Air'] then pcall(function() boss.CharacterMovement:SetMovementMode(3, 0) end) end
  if again and ai then pcall(function() ai:StartAI() end) end
  log((again and 'released again' or 'released') .. ' the intro wait of ' .. f.row)
  return true
end

-- Dormant bosses stand still until you come close or hit them (later phases: right after
-- their cutscene).
local function tickDormant(f, boss, p)
  local ai = aiComponent(f, boss)
  if not f.stopped and ai then pcall(function() ai:StopAI() end); f.stopped = true end
  local tr = S.trip
  if tr and (tr.cut or tr.phaseLayerAt) then return end
  -- Retries skip the landing step. A new pawn may appear a tick before
  -- its attributes, so give it time to initialize before waking its AI.
  if f.row == S.outlaw.row and not f.openingFilled and f.openingUntil and now() < f.openingUntil then
    S.outlaw.fill(f, boss, healthOf, setHealth, scaleBoss)
    if not f.openingFilled then return end
  end
  if tr and tr.phase ~= 'fight' then return end -- never before the fight (you may arrive close to it)
  local engage = tr and ((tr.idx or 1) > 1 or tr.introPlayed
    or f.row == S.entourage.xue or f.row == S.entourage.jade)
  if not engage and p then
    local ok, close = pcall(function()
      local a, b = p:K2_GetActorLocation(), boss:K2_GetActorLocation()
      local range = C.EngageDistance or 900
      if (a.X - b.X)^2 + (a.Y - b.Y)^2 + (a.Z - b.Z)^2 >= range^2 then return false end
      -- A tight arena can force a start inside the wake radius. Give the player
      -- a step before engaging, including on retries. A hit still wakes the boss.
      local s = tr and tr.startSpot
      return not s or (C.PlayerDistance or 1500) < range or (a.X - s.x)^2 + (a.Y - s.y)^2 > 75^2
    end)
    if ok and close then engage = true end
    -- hit from range: the boss's own attribute set (bosses have no GetHealth)
    local a = attrSetOf(boss)
    if a then
      local okH, hp = pcall(function() return a.Health.CurrentValue end)
      if okH and type(hp) == 'number' then
        if not f.hp0 or hp > f.hp0 then f.hp0 = hp end -- highest value seen since the spawn
        if hp < f.hp0 - 0.5 then engage = true end
      end
    end
  end
  if engage then
    -- The temporary source is for reaching the arena. Once combat starts, the player's
    -- streaming source covers it and the preload source would keep extra cells resident.
    if p and S.streamAddr then destroyStreamer() end
    releaseIntroWait(f, boss, ai)
    if f.row == 'BP_Monster_LengTu' then
      local ok, err = pcall(S.encounters.prepareLengTu, f, boss, PAL, ownedTags, log)
      if not ok then log('Leng Tu opening: ' .. tostring(err)) end
    end
    if ai then pcall(function() ai:StartAI() end) end
    if f.row == S.outlaw.row then pcall(S.outlaw.report, boss, healthOf, ownedTags, log) end
    f.dormant = false
    f.wokeAt = now()
    if tr and not tr.engagedAt then tr.engagedAt = now() end
    if tr then
      clockStart(tr)
      pcall(bossMusic, tr, f, false)
      if not tr.counted and not S.rush then tr.counted = true; pcall(Records.attempt, fightKey(tr)) end
    end
  end
end

-- Ending cutscenes keyed by the last phase or the start of a multi-boss encounter.
do
local OUTROS = {
  BP_Monster_HookMan_P2    = '024', -- Hunt
  BP_Monster_GuWanYue      = '061', -- Gu Wanyue
  BP_Monster_ChangHong_P2  = '108', -- Chang Hong
  BP_Monster_LionDancer_P2 = '064', -- Flame
  BP_Monster_LuanShi       = '031', -- Stone Hand, Iron Fever
  BP_Monster_Danghui       = '041', -- Dusk
  BP_Monster_MuXiaoKui_P2  = '047', -- Mu Xiaokui
  BP_Monster_WanJun_JinGua = '075', -- Wan Jun
  BP_Monster_HuaShan_JianOu = '078', -- Jian Ou
  BP_Monster_PowerMan_P2   = '115', -- the Grinder and the Saw
  BP_Monster_MBossVariants = '095', -- Huangxing
  BP_Monster_MengHua       = 's022', -- summit branch before Zuo Shang's duel
  BP_Monster_WuLengShuang  = '080-1', -- the duel's ending
  BP_Monster_YuBi          = '081-2-2', -- Yubi (4.2.0 played it as her intro)
  BP_Monster_LeiDang_P2    = '123-5', -- Lei Dang (his second phase's own ending scene)
  BP_Monster_FengXueDaoKe  = '127-1', -- Blizzard Blademaster
  BP_Monster_YuCong        = 's029', -- Yucong's ending before the split
  BP_Monster_YuCong_Bing   = 's031', -- ending after all three puppets are defeated
  BP_Monster_ZuoShang_P2   = 's024-Goal', -- Zuo Shang's interactive finishing duel and ending
}
-- a fight that ends on another boss than its own row (Mu Xiaokui's third phase, her guardians):
-- the ending of the fight's first boss
local CHAIN_OUTROS = { BP_Monster_MuXiaoKui = '047' }
Cut.OUTROS = OUTROS -- (read by the dev harness)
Cut.CHAIN_OUTROS = CHAIN_OUTROS
function S.outroFor(tr, row)
  if C.PlayCutscenes == false then return nil end
  local num = (tr.startRow and tr.startRow ~= row and CHAIN_OUTROS[tr.startRow]) or OUTROS[row]
  if S.rush or tr.arenaRow or not num then return nil end
  local resolve = row == 'BP_Monster_MengHua' and Cut.mengHuaEnding or Cut.byNumber
  local ok, info = pcall(resolve, num)
  return ok and info or nil
end
end

local function startCutscene(tr, f, boss, p)
  local info = tr.cutInfo; tr.cutInfo = nil
  if tr.prevBoss then
    local old = live(tr.prevBoss.cls, tr.prevBoss.addr)
    if old then Arena.removeActor(old, true) end
    tr.prevBoss = nil
  end
  if not p then return end
  tr.cutCaught = nil
  pcall(function()
    local l, r = p:K2_GetActorLocation(), p:K2_GetActorRotation()
    tr.cutSafe = { x = l.X, y = l.Y, z = l.Z, yaw = r.Yaw }
    local h = healthOf(p); tr.cutHealth = h and h.health
  end)
  pcall(function() local a = f.arena or tr.arena; Cut.setOrigin(info, a, groundZ(a.x, a.y, a.z)) end)
  local trackExit = C.MatchCutscenePosition ~= false and tr.phase == 'fight' and not info.ending
    and not tr.pendingVictory and not tr.arenaRow
  local ok, h = pcall(Cut.play, info, boss, p, trackExit)
  if ok and h then
    tr.cut = h
    if info.finalBattle then log('final battle cutscene: ' .. info.path) end
    pcall(UI.hide)
  else
    log('cutscene failed: ' .. tostring(h))
    tr.cutSafe, tr.cutHealth = nil, nil
  end
end

-- Lei Dang's story advances on evading his last red-eye attack. The detached
-- replay has no story listener, so watch his own outgoing attack frames.
function S.leiDangRedEye(f, boss)
  local component = live(nil, f.deflectAddr)
  if not component then
    local class = Find.class('/Script/PBZDeflectSystem.DeflectComponent')
    if class then component = boss:GetComponentByClass(class) end
    if not valid(component) then component = boss:GetDeflectComponent() end
    assert(valid(component), 'no deflect component')
    f.deflectAddr = Find.keep(component)
  end
  local red = false
  component.SendFrames:ForEach(function(_, value)
    local frame = value:get()
    local action = frame.SourceAction
    -- EDeflectBulletType::RedEye = 3. Some frames outlive their source action.
    if valid(action) then
      if action.DeflectBulletType == 3 then red = true end
    elseif frame.IsDodge == true then
      red = true
    end
  end)
  return red
end

function S.leiDangDodged(f, tr, boss, p, tags, t)
  if not p or f.dormant or tr.phase ~= 'fight' or tr.cut or tr.playerDead or tr.reviveUntil
    or tr.floorSince or not C.AutoNextPhase or (tr.idx or 1) ~= 1 then
    f.redEye = nil
    return false
  end
  local hp = healthOf(boss)
  -- Use the scaled maximum so difficulty changes do not move the threshold.
  if not (hp and hp.max and hp.max > 0 and hp.health <= hp.max * 0.20) then
    f.redEye = nil
    return false
  end
  local ok, active = pcall(S.leiDangRedEye, f, boss)
  if not ok and not f.redEyeWarned then
    f.redEyeWarned = true
    log('Lei Dang: could not read attack frames: ' .. tostring(active))
  end
  active = (ok and active) or tags['Bullet.Tag.Feature.Deflect.RedEye']
  local red = f.redEye
  if active then
    if not red then
      red = { hits = tr.hits or 0 }
      f.redEye = red
      log(string.format('Lei Dang: red-eye attack at %.1f%% HP', 100 * hp.health / hp.max))
    end
    red.last = t
  end
  if not red then return false end
  -- The frame can disappear in the same update as the dodge. Allow one extra
  -- tick for the player tags and damage callbacks before accepting an evasion.
  if t - red.last <= 0.15 then
    local playerTags = ownedTags(p)
    if playerTags['CharacterState.Stand.Invulnerable.Dodge'] or playerTags['CharacterState.Stand.Invulnerable.Dodge.Perfect']
      or playerTags['Ability.Action.Hun.PerfectDodge'] then red.dodgeAt = t end
  end
  if not red.confirmed and t - red.last <= 0.15 then return false end
  f.redEye = nil
  return not red.hit and red.hits == (tr.hits or 0) and (red.confirmed or (red.dodgeAt and t - red.dodgeAt <= 0.6))
    and nextPhaseOf(f.row) == 'BP_Monster_LeiDang_P2'
end

-- Hansui can move through the edge of the ice arena without falling.
-- Only track the replay boss, never the guest in the Scavenger encounter.
function S.checkHansui(tr, f, boss, p, pos, t)
  if tr.phase ~= 'fight' or tr.playerDead or tr.phaseLayerAt or f.deadAt or not p then return end
  local center, start = tr.wallC or tr.arena, tr.startSpot
  if not center or not start or not tr.floorZ then return end
  local d2 = (pos.X - center.x)^2 + (pos.Y - center.y)^2
  local outside = d2 > (tr.wallR or C.ArenaRadius or 5000)^2
  local gated = Arena.gateOnPath(center, pos.X, pos.Y, tr.floorZ)
  local playerPos
  if not outside and not gated then
    -- The safety ring is wider than the ice. Allow the same 8 m beyond
    -- the opening position as arena setup, plus room for close combat.
    local radius = math.max(2000, math.sqrt((start.x - center.x)^2 + (start.y - center.y)^2) + 800)
    if tr.arenaRow or d2 <= radius^2 then f.outsideAt = nil; return end
    playerPos = p:K2_GetActorLocation()
    if (pos.X - playerPos.X)^2 + (pos.Y - playerPos.Y)^2 < 600^2 then f.outsideAt = nil; return end
    -- A brief dash out and back should finish normally.
    f.outsideAt = f.outsideAt or t
    if t - f.outsideAt < 0.6 then return end
  end
  if deathState(boss) then return end
  local hp = healthOf(boss)
  if hp and hp.health <= 0 then return end
  playerPos = playerPos or p:K2_GetActorLocation()
  -- Both ends of the opening approach were checked after the gates closed.
  -- Prefer his spawn, using the player's starting spot if the spawn is occupied.
  for _, spot in ipairs({ center, start }) do
    local x, y = spot.x, spot.y
    local dx, dy = playerPos.X - x, playerPos.Y - y
    if dx^2 + dy^2 >= 400^2 and not Arena.gateOnPath(center, x, y, tr.floorZ) then
      local z, water, depth = groundZ(x, y, spot.z or tr.floorZ)
      if z and math.abs(z - tr.floorZ) < 450 and (not water or depth < 120) then
        pcall(function() boss.Controller:StopMovement() end)
        pcall(function() boss.CharacterMovement:StopMovementImmediately() end)
        if boss:K2_SetActorLocation({ X = x, Y = y, Z = z + 120 }, false, {}, true) ~= false then
          f.outsideAt, f.groundCheckAt = nil, t + 0.5
          pcall(function() boss:K2_SetActorRotation({ Pitch = 0, Yaw = math.deg(math.atan(dy, dx)), Roll = 0 }, true) end)
          log(string.format('Hansui returned inside the arena from %.1f m', math.sqrt(d2) / 100))
          return
        end
      end
    end
  end
end

function S.tickGuardians(tr, f, p, boss, t, down)
  if f.guardiansDone or not S.guardians.requested(tr, f) then return end
  local lost = down or f.deadAt or f.diedEvent
  for _, m in ipairs(f.mates or {}) do lost = lost or m.down or m.diedEvent end
  if lost then
    if f.guardians then crewSpawn(false) end
    f.guardians, f.guardiansDone = nil, true
    return
  end
  if not p or not boss or f.dormant or tr.phase ~= 'fight' or tr.cut or tr.phaseLayerAt
    or tr.playerDead or not tr.startSpot or not f.mates or #f.mates ~= 2 then return end
  if not f.guardians then
    if not (f.mates[1].bossAddr and f.mates[2].bossAddr) then return end
    f.guardians = {}
    S.crew = f.guardians
    for i, row in ipairs(S.guardians.rows) do
      local spot = S.guardians.position(tr, f.mates[i].arena, i == 1 and -1 or 1, groundZ, Arena.gateOnPath)
      if spot then
        local ok, ally = pcall(makeSpawner, row, true, spot)
        if ok then
          ally.target = i
          f.guardians[#f.guardians + 1] = ally
        else log('Yu Cong ally spawn failed: ' .. tostring(ally)) end
      else log('Yu Cong: no safe starting spot for ' .. row) end
    end
  end
  for _, ally in ipairs(f.guardians) do
    if ally.dormant then
      local sp = live('BP_AISpawner_C', ally.spawnerAddr)
      local actor = sp and sp.SpawnedAI
      if valid(actor) and not ally.bossAddr then
        ally.bossAddr = Find.keep(actor)
        S.ours[ally.bossAddr] = ally.row
        -- A combat-class fallback must not participate before its side is verified.
        pcall(function() actor:SetActorEnableCollision(false); actor:SetActorHiddenInGame(true) end)
        protectBoss(actor)
        local loot = lootComponent(actor)
        if loot then pcall(function() loot:K2_DestroyComponent() end) end
      end
      if valid(actor) then
        local ai = aiComponent(ally, actor)
        if ai then
          if not ally.stopped then pcall(function() ai:StopAI() end); ally.stopped = true end
          if S.guardians.friendly(actor, p, boss, ally.companion) then
            pcall(releaseIntroWait, ally, actor, ai)
            if pcall(function() ai:StartAI() end) then
              ally.dormant, ally.wokeAt, ally.waitCheck = false, t, t + 0.5
              pcall(function() actor:SetActorHiddenInGame(false); actor:SetActorEnableCollision(true) end)
              local target = f.mates[ally.target]
              pcall(function() actor.Controller:K2_SetFocus(live(target.cls, target.bossAddr)) end)
              log('Yu Cong phase 3: ' .. ally.cls .. ' joined the player')
            end
          end
        end
      end
      if ally.dormant and t - ally.startedAt > 8 then
        log('Yu Cong: could not initialize friendly ' .. ally.row)
        if valid(actor) then Arena.removeActor(actor, true) end
        if sp then pcall(function() sp:K2_DestroyActor() end) end
        ally.dormant = false
      end
    elseif ally.wokeAt and t - ally.wokeAt < 8 and t >= ally.waitCheck then
      -- Jade Dancer can reapply the story's intro wait just after StartAI.
      ally.waitCheck = t + 0.5
      local actor = live(ally.cls, ally.bossAddr)
      if actor then pcall(releaseIntroWait, ally, actor, aiComponent(ally, actor), true) end
    end
  end
end

function S.sizeXueBody(boss, value)
  if S.writeStat(boss, 'Health_Max', value) then setHealth(boss, value) end
end

local function tickFight()
  local f = S.fight; if not f then return end
  local tr = S.trip
  local t = now()
  local p = player()

  -- player died (latched: the game may respawn you at the bell within a second)
  if tr and (tr.phase == 'fight' or tr.phase == 'won') then
    if not tr.playerDead then
      local pAddr = p and p:GetAddress()
      local why = p and deathState(p)
      if p and ((tr.pawnAddr and pAddr ~= tr.pawnAddr) or why == 'CharacterState.Dead') then
        tr.playerDead = t
        S.defeat = { row = tr.startRow, arenaRow = tr.arenaRow, support = tr.support, t = t, pawnAddr = tr.pawnAddr, origin = tr.origin,
          checkpoint = tr.phase == 'fight' and S.checkpointFor(tr) or nil, daily = S.daily,
          dust = tr.dustBase, days = tr.daysBase, menu = C.DefeatMenu ~= false, vis = {} }
        log('player down in replay')
      end
    end
    if tr.playerDead and t - tr.playerDead > 1.5 then
      endTrip(nil, true)
      return
    end
  end

  if tr then checkFloor(tr, p); if not S.fight then return end end

  if not f.bossAddr then
    -- our spawner's own SpawnedAI; a search of the boss class only every half second as a fallback
    local sp = live('BP_AISpawner_C', f.spawnerAddr)
    pcall(function()
      local ai = sp.SpawnedAI
      if valid(ai) and ai:GetClass():GetFName():ToString() == f.cls then f.bossAddr = Find.keep(ai) end
    end)
    if not f.bossAddr and t - (f.scanAt or 0) > 0.5 then
      f.scanAt = t
      for _, o in ipairs(Find.actors(f.classPath, p)) do
        if fromOurSpawner(o, f) then f.bossAddr = Find.keep(o); break end
      end
    end
    if f.bossAddr then S.ours[f.bossAddr] = f.row end
    if f.bossAddr then
      local b = live(f.cls, f.bossAddr)
      if b then
        if not protectBoss(b) then log('boss record exclusion failed for ' .. f.row) end
        if f.row == S.outlaw.row then
          f.openingUntil = t + 2
          S.outlaw.fill(f, b, healthOf, setHealth, scaleBoss)
        else
          pcall(scaleBoss, b)
        end
        if f.row == S.entourage.xue and f.targets and f.targets.hp then
          S.entourage.begin(f, b, healthOf, S.sizeXueBody)
        end
        pcall(allowExecution, b)
        handleLoot(b, f, f)
        -- facing your arrival spot: some spawners face away from where you stand (you arrived
        -- behind Xue, Qiu Feng, Wu Lengshuang)
        if tr and not tr.cut then
          local s = tr.settle or tr.startSpot
          if s then pcall(function()
            local l = b:K2_GetActorLocation()
            b:K2_SetActorRotation({ Pitch = 0, Yaw = math.deg(math.atan(s.y - l.Y, s.x - l.X)), Roll = 0 }, true)
          end) end
        end
        if tr and tr.cutInfo then startCutscene(tr, f, b, p) end
      end
    elseif t - f.startedAt > 30 then
      if tr and tr.idx == 1 and not tr.engagedAt and S.retryRushTravel(tr, 'spawn timeout') then return end
      endTrip(string.format(L().fail, 'spawn timeout'))
    end
    return
  end

  local boss = live(f.cls, f.bossAddr)
  -- Catch late streaming and reactivation before the next full arena sweep.
  -- The replay pawn alone owns both the summoning waves and the final duel.
  if boss and p and tr and tr.startRow == 'BP_Monster_LengTu' and f.row == tr.startRow
    and f.classPath and t >= (f.lengCheck or 0) then
    f.lengCheck = t + 0.25
    local a = f.arena or tr.arena
    for _, other in ipairs(Find.actors(f.classPath, p)) do
      pcall(function()
        if other:GetAddress() == f.bossAddr or other:GetClass():GetFName():ToString() ~= f.cls then return end
        local l = other:K2_GetActorLocation()
        if math.abs(l.Z - a.z) < 8000 and (l.X - a.x)^2 + (l.Y - a.y)^2 < 8000^2 then
          Arena.holdLengTu(other)
        end
      end)
    end
  end
  if boss and tr and tr.pendingIntro and tr.phase == 'fight' and not tr.cut then
    tr.cutInfo, tr.pendingIntro, tr.introPlayed = tr.pendingIntro, nil, true
    startCutscene(tr, f, boss, p)
    if not tr.cut and tr.row == 'BP_Monster_MBossVariants' and tr.startRow == 'BP_Monster_MBoss'
      and not tr.arenaRow and tr.settle and tr.settle.ready then
      -- A loaded sequence can still fail to create a player. Reuse the finished
      -- landing and keep the AI asleep until the camera reveal completes.
      tr.phase, tr.mountainMove = 'settle', true
      log('Huangxing: transition playback failed, using arena camera')
      return
    end
  end
  if boss and f.scaleAt and t >= f.scaleAt and not f.body and not (tr and tr.cut) then
    scaleBoss(boss, f)
  end
  if boss and f.dormant then pcall(tickDormant, f, boss, p) end
  if boss and not f.dormant and f.wokeAt and t - f.wokeAt < 12 and t - (f.wakeCheckAt or 0) > 0.5 and not (tr and tr.cut) then
    f.wakeCheckAt = t
    pcall(releaseIntroWait, f, boss, aiComponent(f, boss), true)
  end
  -- A boss that falls out of its arena (Hunt walked off the edge of his waterfall) is put back on its
  -- spawn point instead of dying down there, which counted as a win.
  if boss and tr and not f.dormant and not tr.cut and not f.diedEvent
    and t >= (f.groundCheckAt or 0) and t - (f.fellAt or 0) > 1 then
    f.groundCheckAt = t + 0.25
    local a = f.arena or tr.arena
    local ok, l = pcall(function() return boss:K2_GetActorLocation() end)
    local floor = math.min(a.z, tr.floorZ or a.z)
    local belowFloor = ok and l and l.Z < floor - 800
    local hp
    if belowFloor then pcall(function() hp = attrSetOf(boss).Health.CurrentValue end) end
    if belowFloor and not (hp and hp <= 0) then -- (a dying boss's body is moved away: not a fall)
      f.fellAt = t
      f.falls = (f.falls or 0) + 1
      local gb = groundZ(a.x, a.y, a.z) or a.z
      local bx, by = a.x, a.y
      -- (falling again: its spawn point is over a hole, Huangxing's floor; next to you instead)
      local s = tr.startSpot
      if f.falls >= 2 and s then
        local dx, dy = a.x - s.x, a.y - s.y; local d = math.max(1, math.sqrt(dx * dx + dy * dy))
        bx, by = s.x + dx / d * 500, s.y + dy / d * 500
        gb = groundZ(bx, by, s.z) or s.z
      end
      pcall(function() boss.CharacterMovement:StopMovementImmediately() end)
      pcall(function() boss:K2_SetActorLocation({ X = bx, Y = by, Z = gb + 120 }, false, {}, true) end)
      log(string.format('%s fell out of the arena (%.0f m down): put back on its spawn point', f.row, (floor - l.Z) / 100))
    elseif ok and l and not belowFloor and f.row == 'BP_Monster_QiShu_Bing' then
      S.checkHansui(tr, f, boss, p, l, t)
    end
  end
  if boss and tr and tr.phase == 'fight' and not tr.cut and not tr.pendingIntro and not S.crew and C.CrewSpawn and C.CrewSpawn[f.row] then pcall(crewSpawn, true, f) end
  if tr and boss and (f.row == S.entourage.jade or f.row == S.entourage.xue) and tr.phase == 'fight'
    and not tr.cut and not tr.pendingIntro and not f.diedEvent and not f.deadAt and not tr.playerDead
    and (f.row == S.entourage.jade or not f.dormant) then
    S.crew = S.crew or {}
    local ok, err = pcall(S.entourage.update, f, boss, ASL, t, S.crew, function(row, i, count)
      return makeSpawner(row, false, nil, S.entourage.spot(f.arena, i, count, groundZ))
    end, function(actor, member)
      S.ours[member.bossAddr] = member.row
      protectBoss(actor)
      local loot = lootComponent(actor)
      if loot then pcall(function() loot:K2_DestroyComponent(actor) end) end
      pcall(scaleBoss, actor, member)
      pcall(releaseIntroWait, member, actor, aiComponent(member, actor))
    end, S.removeHelper, healthOf, deathState, log)
    if not ok and not f.crewWarning then f.crewWarning = true; log('encounter helpers: ' .. tostring(err)) end
  end
  -- the phase's partner boss: spawned after the cutscene, protected and scaled like the boss,
  -- woken with it
  if boss and f.mateRows and not f.mates and not (tr and (tr.cut or tr.phaseLayerAt)) then
    f.mates = {}
    for _, r in ipairs(f.mateRows) do
      local ok, m = pcall(makeSpawner, r, true)
      if ok then f.mates[#f.mates + 1] = m; log('partner joins: ' .. r) else log('partner failed: ' .. tostring(m)) end
    end
  end
  for _, m in ipairs(f.mates or {}) do
    if not m.bossAddr then
      local msp = live('BP_AISpawner_C', m.spawnerAddr)
      pcall(function() local ai = msp.SpawnedAI; if valid(ai) and ai:GetClass():GetFName():ToString() == m.cls then m.bossAddr = Find.keep(ai) end end)
      local mb = m.bossAddr and live(m.cls, m.bossAddr)
      if mb then
        S.ours[m.bossAddr] = m.row
        protectBoss(mb); pcall(scaleBoss, mb, m); pcall(allowExecution, mb); handleLoot(mb, f, m)
        if m.row == S.encounters.redRow then pcall(S.encounters.redEntrance, K, playerASC(mb)) end
      end
    end
    if m.bossAddr and m.scaleAt and t >= m.scaleAt and not m.down and not m.diedEvent then
      local mb = live(m.cls, m.bossAddr)
      if mb then scaleBoss(mb, m) end
    end
    if m.bossAddr and m.dormant and not f.dormant and not (tr and tr.cut) then
      local mb = live(m.cls, m.bossAddr)
      if mb then
        local ai; pcall(function() local x = mb.Controller:GetComponentByClass(Find.class(AI_CLASS)); if valid(x) then ai = x end end)
        pcall(releaseIntroWait, m, mb, ai)
        if ai then pcall(function() ai:StartAI() end) end
      end
      m.dormant, m.wokeAt = false, t
    end
    if m.row == S.encounters.redRow and m.wokeAt and t - m.wokeAt < 8
      and not m.down and not m.diedEvent and t >= (m.waitCheck or 0) then
      m.waitCheck = t + 0.5
      local mb = live(m.cls, m.bossAddr)
      if mb then pcall(releaseIntroWait, m, mb, aiComponent(m, mb), true) end
    end
    -- (a dead partner can lose every tag instead of getting the Dead one: the three Yucong, where
    -- the fight went on against a body that was already dead, and never ended)
    if m.bossAddr and not m.down and t - (m.tagAt or 0) > 0.5 then
      m.tagAt = t
      local mb = live(m.cls, m.bossAddr)
      if mb then
        local tags = ownedTags(mb)
        if tags['CharacterState.Dead'] then m.down = true
        elseif next(tags) then m.hadTags = true
        elseif S.encounters.clearedOnDeath(m, mb, healthOf) then m.down = true end
      else
        m.down = true
      end
    end
  end

  -- down: the game's own death event, its Dead tag, its ability state wiped by death, or gone
  local why
  -- Keep the confirmed transition even if the Dead tag clears during the 0.3 s handoff.
  if f.row == S.entourage.xue and f.deadAt then why = 'shared health depleted'
  elseif f.row == 'BP_Monster_LeiDang' and f.deadAt then why = 'phase complete'
  elseif not boss then why = 'gone'
  elseif f.diedEvent then why = 'death event'
  else
    local tags = ownedTags(boss)
    if tags['CharacterState.Dead'] then why = 'CharacterState.Dead'
    elseif f.row == 'BP_Monster_LeiDang' and tr and S.leiDangDodged(f, tr, boss, p, tags, t) then
      why = 'red-eye attack dodged'
    elseif next(tags) then f.hadTags = true
    elseif S.encounters.clearedOnDeath(f, boss, healthOf) then why = 'state cleared' end
  end
  -- Some story fights end in a scene at a tiny positive HP floor (Jin: 0.01).
  -- Without the scene, the replay has to finish those bosses after a timeout.
  if not why and boss and not f.redEye and not f.floorKilled and t - (f.floorCheckAt or 0) > 0.25 then
    f.floorCheckAt = t
    local h = healthOf(boss)
    -- Inanis temporarily locks Meng Hua's HP partway through the battle.
    -- Leave that lock to the native ability and start a fresh timer only at
    -- a terminal floor (at most 1 HP), independent of difficulty or max HP.
    local inanisLock = f.row == 'BP_Monster_MengHua' and h and h.min and h.min > 1
    if inanisLock then
      if not f.inanisLock then
        log(string.format('Meng Hua: waiting for the mid-fight HP lock to clear (minimum %.1f HP)', h.min))
      end
      f.inanisLock, f.floorAt = true, nil
    elseif h and h.min and h.min > 0 and h.health and h.health <= h.min + 1 then
      f.inanisLock = nil
      f.floorAt = f.floorAt or t
      -- (12 s: several bosses wait at their floor for the player's finisher or interaction, Peng
      -- Meng's throw, Mo Yuan's, Bi Feng's and Blaze's endings, Jin's execution; 4.2.0 killed them
      -- after 1 s and the ending never came)
      -- (and never while it waits for your QTE, interaction or execution: Peng Meng sits at his floor
      -- in his "QTESpeak" state until you press Y; 30 s at most, in case nothing ever comes)
      local waits = false
      if t - f.floorAt > 12 then
        for k in pairs(ownedTags(boss)) do
          -- (Jin at his floor: CharacterState.CanWeakExecute.LowHealth, the game's execution prompt)
          if k:find('QTE') or k:find('Interact') or k:find('CanBeExecuted') or k:find('Executable')
            or k:find('^CharacterState%.CanWeakExecute') then waits = true; break end
        end
      end
      -- (a phase with a next phase goes on after 2 s, as the story's transition would: Hunt's and
      -- Lei Dang's first phases wait at their floor too)
      local nextP = nextPhaseOf(f.row)
      if (nextP and t - f.floorAt > 2) or (not nextP and t - f.floorAt > 12 and (not waits or t - f.floorAt > 30)) then
        f.floorKilled = true
        if f.row == 'BP_Monster_LeiDang' and nextP and tr and not tr.cut then
          -- The replay owns his transformation. Don't also trigger the story's death sequence.
          why = 'phase health floor'
        else
          log(f.row .. ' held at its health floor by the story: killed')
          pcall(function() boss:Kill(1) end) -- EPBZDieReason::Damaged
        end
      end
    else
      f.inanisLock, f.floorAt = nil, nil
    end
  end
  if tr and f.row == YUCONG_PHASES[3] then
    local ok, err = pcall(S.tickGuardians, tr, f, p, boss, t, why)
    if not ok and not f.guardiansWarned then
      f.guardiansWarned = true
      log('Yu Cong allies: ' .. tostring(err))
    end
  end
  if f.row == S.entourage.xue and tr and tr.phase == 'fight' and not tr.cut and not tr.pendingIntro
    and not tr.playerDead and not f.deadAt then
    if not f.body and boss and not why and f.targets and f.targets.hp then
      S.entourage.begin(f, boss, healthOf, S.sizeXueBody)
    end
    if why and not f.body then
      log('Xue lost before shared health initialized, returning without a win')
      returnToBell()
      return
    end
    local fraction = S.entourage.damage(f, boss and healthOf(boss), why)
    if fraction == 0 and not why then
      why = 'shared health depleted'
      f.diedEvent = true
      S.entourage.stop(f, ASL, boss)
      if boss then Arena.removeActor(boss, true) end
    elseif why and fraction and fraction > 0 then
      despawnFight()
      local ok, nextBody = pcall(makeSpawner, f.row, true)
      if not ok then log('Xue respawn failed: ' .. tostring(nextBody)); returnToBell(); return end
      nextBody.pool, nextBody.replacement = f.pool, true
      S.fight = nextBody
      log(string.format('Xue respawn: %.1f%% remaining', fraction*100))
      return
    end
  end
  if not why then return end

  -- A boss that goes down during its intro cutscene or right after it, before the fight really
  -- started (some intros drop the boss out of its arena), is respawned without the intro.
  if tr and not f.replacement and (tr.idx or 1) == 1 and tr.introPlayed and not tr.introRetried and (not tr.clock or tr.clock.acc < 2)
    and (f.row ~= 'BP_Monster_LeiDang' or tr.cut or tr.postCut) then
    tr.introRetried = true
    log(string.format('%s went down during its intro (%s): respawned without it', f.row, why))
    local ok, e = pcall(retryInPlace, tr)
    if not ok then log('respawn failed: ' .. tostring(e)); returnToBell() end
    return
  end

  -- Same for a later phase that goes down during its transition cutscene or right after it (Chang
  -- Hong's cutscene kills the phase-2 boss it binds): that phase is respawned without the cutscene.
  if tr and (tr.idx or 1) > 1 and not (tr.phaseFixed and tr.phaseFixed[tr.idx])
    and (tr.cut or (tr.clock and tr.clock.acc - (tr.phaseStartAcc or 0) < 2)) then
    tr.phaseFixed = tr.phaseFixed or {}
    tr.phaseFixed[tr.idx] = true
    log(string.format('%s went down during its cutscene (%s): respawned without it', f.row, why))
    if tr.cut then pcall(Cut.cleanup, tr.cut); tr.cut = nil; pcall(afterCutscene, tr) end
    S.fight = nil
    local b = live(f.cls, f.bossAddr); if b then Arena.removeActor(b, true) end
    local sp = live('BP_AISpawner_C', f.spawnerAddr); if sp then pcall(function() sp:K2_DestroyActor() end) end
    local ok, e = pcall(spawnBoss, f.row, true)
    if not ok then log('respawn failed: ' .. tostring(e)); returnToBell() end
    return
  end

  -- one of the bosses of the phase is down: the fight goes on against one still standing
  if f.mates then
    local keep, next1 = {}, nil
    for _, m in ipairs(f.mates) do
      if not m.bossAddr and now() - m.startedAt < 10 then return end -- (a partner is still spawning)
      local mb = m.bossAddr and live(m.cls, m.bossAddr)
      if mb and not m.down and not m.diedEvent and not deathState(mb) then
        if not next1 then next1 = m else keep[#keep + 1] = m end
      elseif m.row == S.encounters.redRow then
        local sp = live('BP_AISpawner_C', m.spawnerAddr)
        if sp then pcall(function() sp:K2_DestroyActor() end) end
      end
    end
    if next1 then
      log(string.format('%s down, %s fights on', f.cls, next1.cls))
      local sp0 = live('BP_AISpawner_C', f.spawnerAddr); if sp0 then pcall(function() sp0:K2_DestroyActor() end) end
      f.cls, f.bossAddr, f.spawnerAddr, f.aiAddr = next1.cls, next1.bossAddr, next1.spawnerAddr, nil
      f.base, f.targets, f.scaleAt, f.story = next1.base, next1.targets, next1.scaleAt, false
      f.gauges, f.scaled = next1.gauges, next1.scaled
      if next1.row == S.encounters.redRow then
        -- If the Chief fell during her entrance, keep releasing Red's intro wait.
        f.wokeAt, f.wakeCheckAt, f.aiTries = next1.wokeAt, nil, nil
        f.floorAt, f.floorKilled = nil, nil
      end
      f.lootLevel = next1.lootLevel
      f.diedEvent, f.hadTags, f.deadAt, f.testKilled = nil, next1.hadTags, nil, nil
      f.mates = keep
      return
    end
  end

  -- boss down
  if not f.deadAt then
    log(string.format('%s down (%s) after %.0f s', f.row, why, t - f.startedAt)); f.deadAt = t
    -- phase split: the clock time of this phase (cutscenes do not count)
    if tr and tr.clock then
      clockTick(tr, p)
      local i = tr.idx or 1
      tr.splitBase = tr.splitBase or { 0 }
      tr.splits = tr.splits or {}
      tr.splits[i] = tr.clock.acc - (tr.splitBase[i] or 0)
      tr.splitBase[i + 1] = tr.clock.acc
    end
  end
  if why ~= 'red-eye attack dodged' and t - f.deadAt < 0.3 then return end
  -- Retire Lei Dang while his own spawner is still available, even with scenes disabled.
  if f.row == 'BP_Monster_LeiDang' and boss then Arena.removeActor(boss, true) end
  S.fight = nil
  codexRestore(S.codexSnap)
  local sp = live('BP_AISpawner_C', f.spawnerAddr); if sp then pcall(function() sp:K2_DestroyActor() end) end
  if C.GiveCurrency then giveDust(dustFor(f.cls, f.lootLevel)) end
  if not tr then return end
  if tr.dropSources then
    for row, source in pairs(f.dropSources or {}) do tr.dropSources[row] = source end
  end
  if C.CrewSpawn and C.CrewSpawn[f.row] then pcall(crewSpawn, false) end
  local nxt = nextPhaseOf(f.row)
  if nxt == YUCONG_PHASES[3] then
    local split = S.blazingEdgeEquipped()
    tr.total = split and 3 or 2
    if not split then nxt = nil end
  end
  if nxt then
    tr.nextRow, tr.nextAt = nxt, t + (C.NextPhaseDelay or 0.3)
    tr.cutInfo = tr.cutFor and tr.cutFor[nxt] or nil
    if tr.cutInfo and nxt == 'BP_Monster_LeiDang_P2' then
      -- Play the transformation with its cinematic doubles only. The queued phase
      -- starts once after normal completion, skip, or a failed playback attempt.
      startCutscene(tr, f, nil, p)
    elseif tr.cutInfo then
      tr.prevBoss = { cls = f.cls, addr = f.bossAddr }
      tr.nextAt = t
    else
      toast(L().phase, 3)
    end
  else
    pcall(crewSpawn, false)
    pcall(bossMusic, tr, f, true)
    tr.phase = 'won'
    if tr.dropSources then
      local ok, err = pcall(S.rewards.grant, tr.dropSources, f.row, lootRowFor, log)
      if not ok then log('replay item drops failed: ' .. tostring(err)) end
    end
    -- the boss's own ending cutscene first (Hunt, Gu Wanyue, Chang Hong, Flame...), then the dialog
    local oi = (tr.endingRow == f.row and tr.endingScene) or S.outroFor(tr, f.row)
    local body = live(f.cls, f.bossAddr)
    if oi and p then
      if body then pcall(function() body:SetActorHiddenInGame(true) end) end
      tr.pendingVictory = true
      while oi do
        tr.cutInfo = oi
        startCutscene(tr, f, body, p)
        if tr.cut then
          tr.cut.nextEnding, tr.outroPlayed = oi.nextEnding, oi.path
          log('ending cutscene: ' .. oi.path)
          return
        end
        oi = oi.nextEnding
      end
      tr.pendingVictory = nil
      if body then pcall(function() body:SetActorHiddenInGame(false) end) end
    end
    showVictory(tr)
  end
end

----------------------------------------------------------------------------- wiring
Bell.labels = L()
Bell.onOpen = function() refreshLang(); Bell.labels = L() end
Bell.busy = function() return S.trip ~= nil end
Bell.context = controller
Cut.controller = function() local _, pc = player(); return pc end
-- The finale visits the physical summit while the hidden pawn stays in the
-- duel world. Use a separate source so the arena stays loaded for the return.
Cut.streamSummit = function()
  local a = Arenas.BP_Monster_MengHua
  return newStreamer(a.x, a.y, a.z)
end
Cut.qteText = function(kind) return L()[kind == 'A' and 'qteA' or 'qteY'] end
Cut.finaleQteText = function(keys, pressed, count)
  if count == 1 then return string.format(L().qtePress, keys) end
  return string.format(L().qteRepeat, keys, pressed, count)
end
Cut.UI = UI
Bell.perPage = C.BossesPerPage
Bell.catalogue = catalogue
Bell.bossEntries = bossEntries
Bell.onFocus = function(e)
  if e and e.arena then showPreview(e, L().arenaPick); return end -- arena picker: whose arena it is
  local extra
  if e then
    local rec = Records.get(Records.key(e.start, diffKey()))
    if rec and (rec.best or (rec.tries or 0) > 0) then
      local lines = {}
      if rec.best then lines[#lines + 1] = string.format(L().prevBest, Records.fmt(rec.best), diffName(currentDiff())) end
      if (rec.medal or 0) > 0 then lines[#lines + 1] = string.format(L().medal, L()['m_' .. rec.medal]) end
      lines[#lines + 1] = string.format(L().stats, rec.wins or 0, math.max(rec.tries or 0, rec.wins or 0))
      if (rec.nohit or 0) > 0 then lines[#lines + 1] = string.format(L().nohitWins, rec.nohit) end
      extra = table.concat(lines, string.char(10))
    end
  end
  local mods = { diffName(currentDiff()) }
  if OPT.hitless then mods[#mods + 1] = L().modHitless end
  if OPT.exec then mods[#mods + 1] = L().modExec end
  if OPT.arena ~= 'own' then mods[#mods + 1] = string.format(L().optArena, L()['arena_' .. OPT.arena]) end
  extra = table.concat(mods, '   ·   ') .. (extra and (string.char(10) .. extra) or '')
  showPreview(e, extra)
end
-- Records page: every boss with a best time at the current difficulty, fastest first
Bell.recordItems = function()
  local items = {}
  local dk = diffKey()
  local seen = {}
  for _, r in ipairs(catalogue().regions) do
    for _, e in ipairs(bossEntries(r)) do
      local rec = not seen[e.start] and Records.get(Records.key(e.start, dk))
      seen[e.start] = true
      if rec and rec.best then
        local text = string.format(L().recLine, e.name, Records.fmt(rec.best), rec.wins or 0)
        if (rec.medal or 0) > 0 then text = text .. '   ' .. L()['m_' .. rec.medal] end
        items[#items + 1] = { best = rec.best, text = text,
          fn = function(bm) Bell.onPick(e.start, bm, true) end }
      end
    end
  end
  table.sort(items, function(a, b) return a.best < b.best end)
  if #items == 0 then items[1] = { text = L().noRecs, fn = function() end } end
  return items
end
-- Challenges page: daily challenge, random boss, boss rush with every boss
Bell.challengeItems = function()
  local items = {}
  local d = dailyPick()
  if d then
    local text = string.format(L().daily, bossName(d.row), diffName(d.diff))
    local rec = Records.get(Records.key('daily:' .. d.date, d.diff.id))
    if rec and rec.best then text = text .. '   ' .. string.format(L().best, Records.fmt(rec.best)) end
    items[#items + 1] = { text = text, fn = function(bm) UI.hidePreview(); startDaily(bm) end }
  end
  items[#items + 1] = { text = L().random, fn = function(bm) UI.hidePreview(); startRandom(bm) end }
  local r = Bell.rushItem(nil)
  if r then items[#items + 1] = r end
  items[#items + 1] = { text = L().endless, fn = function()
    UI.hidePreview()
    local function choice(label, refill)
      local rec = Records.get(Records.key('endless', diffKey() .. (refill and '+refill' or '')))
      if rec and rec.best then label = label .. string.format(L().endlessItemBest, math.floor(rec.best)) end
      return { text = label, fn = function(bm) startEndless(bm, refill) end }
    end
    Bell.showPaged({choice(L().keepMeds, false), choice(L().refillMeds, true)}, Bell.showChallenges)
  end }
  items[#items + 1] = { text = L().recs, fn = function() Bell.showRecords(1) end }
  return items
end
-- Arena option "chosen each time": after the boss, pick where to fight it: its own arena, a random
-- one, or any boss's arena by region (the preview shows that arena's boss).
local function chooseArena(row, support, back)
  local function go(arenaRow)
    return function(bm) UI.hidePreview(); startTrip(row, bm, nil, arenaRow, nil, nil, support) end
  end
  local byRegion, regions = {}, {}
  for _, it in ipairs(arenaList()) do
    local rid = it.region.id
    if not byRegion[rid] then byRegion[rid] = {}; regions[#regions + 1] = it.region end
    table.insert(byRegion[rid], it)
  end
  local root
  local function regionPage(r)
    local items = {}
    for _, it in ipairs(byRegion[r.id]) do
      items[#items + 1] = { text = it.name, fn = go(it.row),
        entry = { row = it.row, start = it.row, name = it.name, region = r.name, phases = 1, arena = true } }
    end
    Bell.showPaged(items, root, 1, 'arenas')
  end
  root = function()
    UI.hidePreview()
    local items = {
      { text = L().arenaOwn, fn = go(nil) },
      { text = L().arenaRandom, fn = function(bm) go(randomArena(row))(bm) end },
    }
    for _, r in ipairs(regions) do
      items[#items + 1] = { text = string.format('%s  (%d)', r.name, #byRegion[r.id]), fn = function() regionPage(r) end }
    end
    Bell.showPaged(items, back or Bell.showBosses, 1, 'paged')
  end
  toast(string.format(L().arenaChoose, bossName(row)), 5)
  root()
end

Bell.onPick = function(row, bm, fromRecords)
  UI.hidePreview()
  local function play(menu)
    local chief = row == 'BP_Monster_HuaShan_Blue'
    local meng = row == 'BP_Monster_MengHua'
    local function enter(bell, support)
      if not fromRecords and row ~= YUCONG_PHASES[1] and OPT.arena == 'choose' then
        chooseArena(row, support, support ~= nil and play or nil)
      else
        startTrip(row, bell, nil, nil, nil, nil, support)
      end
    end
    if S.encounters.hasChoice(row) then
      local labels = L()
      Bell.showPaged({
        { text = chief and labels.chiefAlone or labels.solo, fn = function(bell) enter(bell, false) end },
        { text = chief and labels.chiefRed or meng and labels.inanis or row == YUCONG_PHASES[1] and labels.puppets or labels.allies,
          fn = function(bell) enter(bell, true) end },
      }, fromRecords and Bell.showRecords or Bell.showBosses)
    else
      enter(menu)
    end
  end
  -- Consent is per pick. Never change the quest tags or include an unmet boss in challenges.
  if (fromRecords and not Bosses.keepStoryActor(row)) or metInStory(row) then
    play(bm)
  elseif row == Bosses.IRONMASK then
    Bell.confirmRisk(L().ironPlay, play)
  else
    toast(string.format(L().notMetToast, bossName(row)), 6)
  end
end
Bell.entryLabel = function(e)
  if metInStory(e.start) then return e.label end
  return e.label .. '   ·   ' .. (e.start == Bosses.IRONMASK and L().ironRisk or L().notMet)
end
-- boss rush: region = nil for every boss
Bell.rushItem = function(region)
  local n = #rushRows(region)
  if n < 2 then return nil end
  local text = region and string.format(L().rushRegion, region.name, n) or string.format(L().rushAll, n)
  return { text = text, fn = function()
    UI.hidePreview()
    local function choice(label, refill)
      local key = Records.key('rush:' .. (region and region.id or 'all'), diffKey() .. (refill and '+refill' or ''))
      local rec = Records.get(key)
      if rec and rec.best then label = label .. '   ' .. string.format(L().best, Records.fmt(rec.best)) end
      return { text = label, fn = function(bm) startRush(region, bm, refill) end }
    end
    Bell.showPaged({choice(L().keepMeds, false), choice(L().refillMeds, true)},
      region and Bell.showBosses or Bell.showChallenges)
  end }
end
-- Options and its Fight HUD submenu.
Bell.optionItems = function(section)
  local function onoff(v) return v and L().on or L().off end
  local function toggle(k) return function() OPT[k] = not OPT[k]; saveOptions(); log('option ' .. k .. ' = ' .. tostring(OPT[k])) end end
  if section == 'hud' then
    return {
      { text = string.format(L().optTimer, onoff(OPT.timer)), fn = toggle('timer') },
      { text = string.format(L().optHits, onoff(OPT.hits)), fn = toggle('hits') },
    }
  end
  return {
    { text = string.format(L().optIntro, onoff(OPT.intro)), fn = toggle('intro') },
    { text = L().optHUD, section = 'hud' },
    { text = string.format(L().optExec, onoff(OPT.exec)), fn = toggle('exec') },
    { text = string.format(L().optHitless, onoff(OPT.hitless)), fn = toggle('hitless') },
    { text = string.format(L().optCheckpoint, onoff(OPT.checkpoint)), fn = toggle('checkpoint') },
    { text = string.format(L().optDrops, onoff(OPT.drops)), fn = toggle('drops') },
    { text = string.format(L().optArena, L()['arena_' .. OPT.arena]), fn = function()
      OPT.arena = ({ own = 'random', random = 'choose', choose = 'own' })[OPT.arena] or 'own'
      saveOptions(); log('option arena = ' .. OPT.arena)
    end },
  }
end
Bell.difficultyItem = function()
  local d = currentDiff()
  local text = string.format(L().diff, diffName(d))
  if (d.hp or 1) ~= 1 or (d.dmg or 1) ~= 1 then text = text .. string.format(L().diffMult, fmtMult(d.hp or 1), fmtMult(d.dmg or 1)) end
  return { text = text, fn = cycleDiff }
end

-- The game's death event for codex-tracked enemies (every boss): the moment a replay boss dies.
do
  local ok, e = pcall(function()
    RegisterHook('/Script/ProjectPBZ.PBZCodexSubsystem:OnCodexTrackedEnemyDied', function(self, ch)
      local okA, addr, cpath = pcall(function()
        local c = ch:get()
        if c and c:IsValid() then return c:GetAddress(), c:GetClass():GetFullName():match('^%S+%s+(.+)$') end
      end)
      if not (okA and addr) then return end
      local f = S.fight
      if f and f.bossAddr and addr == f.bossAddr then f.diedEvent = true; return end
      for _, m in ipairs(f and f.mates or {}) do if m.bossAddr == addr then m.diedEvent = true; return end end
      -- an enemy that is not a replay boss died: a real kill, its codex entry is yours again
      if not S.ours[addr] and not S.trip and cpath and hidden[cpath] then
        hidden[cpath] = nil; saveHidden()
        log('codex: ' .. cpath:match('([^%.]+)$') .. ' killed in your playthrough, entry kept')
      end
    end)
  end)
  if not ok then log('death event hook unavailable: ' .. tostring(e)) end
end

S.encounters.install(S, log)

-- Latch combat events between the 100 ms updates. Spawn and advance on the game tick.
do
  local ok, err = pcall(RegisterHook, '/Script/SGameAI.SGameAIComponent:OnGameplayEventReceived', function(self, payload)
    local f, tr = S.fight, S.trip
    if not (f and tr and tr.phase == 'fight' and not tr.cut and not S.mapBusy) then return end
    pcall(function()
      local event = payload:get()
      local tag = event.EventTag.TagName:ToString()
      if tag == 'GameplayEvent.Damage.Taken' then
        S.hits.taken(tr, event.OptionalObject)
        return
      end
      if tag == 'GameplayEvent.Ability.JianOu.TrySummon' then
        S.encounters.onSummon(tr, f, self:get())
        return
      end
      if f.row == 'BP_Monster_LengTu' and tag:find('GameplayEvent.SelfSummon.LengTu.', 1, true) == 1
        and self:get().Pawn:GetAddress() == f.bossAddr then
        local wave = tag:match('[^.]+$')
        S.encounters.lengSummon(tr, f, wave)
        log('Leng Tu summon: ' .. wave)
      end
      if not f.redEye or self:get().Pawn:GetAddress() ~= f.bossAddr then return end
      if tag == 'GameplayEvent.Actor.HitDodge.Attacker' or tag == 'GameplayEvent.Actor.HitDodge.Attacker.Perfect' then
        local target = event.Target
        if not valid(target) or target:GetAddress() == S.trip.pawnAddr then f.redEye.confirmed = true end
      end
    end)
  end)
  if not ok then log('Combat event hook unavailable: ' .. tostring(err)) end
end

do
  local ok, err = pcall(RegisterHook, '/Script/ProjectPBZ.PBZCharacter:OnDamage', S.onReplayDamage)
  if not ok then log('damage event hook unavailable: ' .. tostring(err)) end
end

-- The answer of our confirmation dialogs, whatever input the player used: the dialog closes
-- itself through one of these (called by the game's dialog script).
for fn, answer in pairs({ CloseWindowByConfirmation = 'yes', CloseWindowByDeclined = 'no', CloseWindowByCancel = 'no' }) do
  pcall(function()
    RegisterHook('/Script/ProjectPBZ.PBZConfirmationScreen:' .. fn, function(self)
      pcall(function()
        local d = self:get()
        if d and d:IsValid() then Dialog.onClosed(d:GetAddress(), answer) end
      end)
    end)
  end)
end

RegisterHook('/Script/CommonUI.CommonButtonBase:HandleButtonClicked', function(self)
  local ok, b = pcall(function() return self:get() end)
  if ok and b then
    local a = b:GetAddress()
    Bell.onClicked(a)
    Dialog.onClicked(a)
  end
end)

do
-- Back at the bell: for a few seconds a fall through its floor (collision still loading) puts you
-- back on the bell's spot, held a moment, instead of leaving you under the map.
local function tickLanding()
  local g = S.landing; if not g then return end
  local t = now()
  local p = player()
  if p and not g.init then
    -- no death while you land (a fall into the lake under Bell_LYZ_010 cost a remaining day)
    g.init = true
    -- (the days come from the trip's start: right after a level load the character still shows the
    -- game's default 66 for a moment, and 4.2 test builds "restored" 39 days to 66)
    if C.NoDeathInReplay ~= false then g.lock = setHealthLock(p, true) end
  end
  if S.trip or t > g.untilT then
    if g.held then holdPlayer(false) end
    if p and g.lock then setHealthLock(p, false) end
    if p and g.days0 then
      pcall(function()
        local d = p.RemainingDays
        if d and d > 0 and d < g.days0 then p.RemainingDays = g.days0; log(string.format('remaining days restored %d -> %d', d, g.days0)) end
      end)
    end
    S.landing = nil
    return
  end
  if not p then return end
  if g.held then
    -- held in the air until the floor under the bell is one a character can stand on (its
    -- collision can stream in seconds after the rest of the area: 4.1 let go after 0.7 s, you fell
    -- again, and after six tries you fell for good)
    local solid
    pcall(function() libs(); solid = traceDown(p, g.x, g.y, g.z + 150, g.z - 400, 'Pawn') end)
    if (solid and math.abs(solid - g.z) < 250 and t - g.at > 0.7 and streamingDone()) or t - g.at > 20 then
      holdPlayer(false); g.held = false
      g.untilT = math.max(g.untilT, t + 4)
    elseif not solid and t - g.at > 4 and g.bell and g.bell ~= 'None' and g.lvl and not g.gameTravel then
      -- still no floor a character can stand on (only the area's far-away proxy has streamed in):
      -- the game's own travel to that bell places you, behind its loading screen
      g.gameTravel = true
      local ok, e = pcall(function()
        if g.lock then setHealthLock(p, false); g.lock = false end
        Find.first('PBZSaveLoadSubsystem'):TeleportTo(FName(g.lvl), xform(g.x, g.y, g.z + 95, g.yaw), FName(g.bell))
      end)
      log('the floor at the bell did not load: ' .. (ok and 'travelling to it with the game' or ('travel failed: ' .. tostring(e))))
      if ok then S.landing = nil end
    end
    return
  end
  local ok, l = pcall(function() return p:K2_GetActorLocation() end)
  if ok and l and l.Z < g.z - 300 and t - (g.at or 0) > 0.5 then
    g.tries, g.at, g.held = (g.tries or 0) + 1, t, true
    teleportPlayer(g.x, g.y, g.z + 95, g.yaw)
    holdPlayer(true)
    g.untilT = math.max(g.untilT, t + 25)
    log(string.format('fell through the floor at the bell (%.0f m): held there until its floor is solid (%d)', (g.z - l.Z) / 100, g.tries))
  end
end

-- After a trip the codex keeps being checked for 30 s (the game can register a kill late).
local function tickCodexLinger()
  local g = S.codexLinger; if not g then return end
  local t = now()
  if t - g.at >= 1 then
    g.at = t
    if codexRestore(g.snap) > 0 then g.dirty = true end
  end
  if t > g.untilT then
    S.codexLinger = nil
  end
end

-- Nothing runs while a map loads, and for a moment after: the old world's objects are being torn
-- down then, and looking them up (FindAllOf / calls on them) is where UE4SS can crash.
S.mapBusy, S.mapReadyAt = false, 0
S.checkReturn = MOD_DIR and now() + 2
pcall(function() RegisterLoadMapPreHook(function() S.mapBusy = now() end) end)

-- The gauge belongs to the encounter, including gaps between replacement
-- bodies. Keep it independent of the optional timer and pawn death handling.
local function tickXueBar()
  local tr, f = S.trip, S.fight
  if not (tr and f and f.row == S.entourage.xue and tr.phase == 'fight'
      and not tr.pendingIntro and not tr.cut and not tr.playerDead) then
    if S.xueBar then UI.xueBar(nil); S.xueBar = nil end
    return
  end
  local p, pc = player()
  if not p or not pc then return end
  local ok, mode = pcall(S.entourage.display, f, p, pc, UI, bossName(f.row), now())
  if not ok then
    if not f.barWarning then log('Xue boss bar: ' .. tostring(mode)); f.barWarning = true end
    return
  end
  if S.xueBar ~= mode then log('Xue boss bar: ' .. mode) end
  S.xueBar = mode
end

local TICKS = { { 'bell', Bell.tick }, { 'trip', tickTrip }, { 'fight', tickFight }, { 'defeat', tickDefeat },
  { 'Xue boss bar', tickXueBar },
  { 'Mo Yuan', function() S.moyuan.tick(S.trip, S.fight, player, lang, now(), log) end },
  { 'codexLinger', tickCodexLinger }, { 'codexHidden', tickCodexHidden }, { 'ui', UI.tick }, { 'landing', tickLanding },
  { 'repair', function() if S.repairTick then S.repairTick() end end } }
LoopInGameThreadWithDelay(100, function()
  if S.mapBusy then
    if now() - S.mapBusy < 90 then return end
    S.mapBusy = false -- a missing post hook must not permanently suspend the tick loop
  end
  if now() < S.mapReadyAt then return end
  local prof = S.prof -- (developer timing, off unless the dev harness sets it)
  local t0 = prof and now()
  Find.beginTick()
  for _, e in ipairs(TICKS) do
    local t1 = prof and now()
    trace('tick ' .. e[1])
    local ok, err = pcall(e[2])
    if not ok then log('tick error: ' .. tostring(err)) end
    if prof then prof.add(e[1], now() - t1) end
    -- Travel can start during tickTrip, including both map hooks in one call.
    if S.mapBusy or now() < S.mapReadyAt then break end
  end
  Find.endTick()
  if prof then prof.add('total', now() - t0) end
end)
end -- (tick functions: scoped, the main chunk is at Lua's limit of 200 locals)

-- A performance request file captures one replay. Frame sampling uses the clock only,
-- so it does not add Unreal object lookups to each rendered frame.
do
local function startPerformanceCapture()
  local requestPath = MOD_DIR and (MOD_DIR .. '/performance.request')
  local request = requestPath and io.open(requestPath, 'rb')
  local once = request ~= nil
  if request then request:close() end
  if once or C.PerfLog then
    local perFrame = EngineTickAvailable and type(LoopInGameThreadAfterFrames) == 'function'
    local function inCombat(tr)
      return tr and tr.phase == 'fight' and not tr.cut and not tr.phaseLayerAt and S.fight and not S.fight.dormant
    end
    local function addWork(work, name, dt)
      local r = work[name]
      if not r then r = { n = 0, sum = 0, max = 0, slow = 0 }; work[name] = r end
      r.n, r.sum, r.max = r.n + 1, r.sum + dt, math.max(r.max, dt)
      if dt >= 0.003 then r.slow = r.slow + 1 end
    end
    local function newProf()
      local p = { work = {}, combatWork = {}, frames = {}, t0 = now() }
      function p.add(name, dt)
        addWork(p.work, name, dt)
        if inCombat(S.trip) then addWork(p.combatWork, name, dt) end
        if name == 'total' then p.lastTick, p.lastCost = now(), dt end
      end
      return p
    end
    S.prof = newProf()
    local previous
    local function sample()
      local p = S.prof; if not p then return true end
      local t, from = now(), previous
      previous = t
      if not from or not pcAddr or S.mapBusy or t < S.mapReadyAt then return false end
      local dt = t - from
      if dt <= 0 or dt >= 1 then return false end
      local tr = S.trip
      local kind = 'outside replay'
      if tr then
        kind = tr.cut and 'cutscene' or tr.phase
        if kind == 'fight' and not inCombat(tr) then kind = 'fight setup' end
        p.boss = tr.row or p.boss
      end
      local r = p.frames[kind]
      if not r then r = { n = 0, sum = 0, max = 0, slow = 0, overlap = 0 }; p.frames[kind] = r end
      r.n, r.sum, r.max = r.n + 1, r.sum + dt, math.max(r.max, dt)
      if dt >= 0.025 then
        r.slow = r.slow + 1
        if p.lastTick and p.lastTick >= from and p.lastCost >= 0.003 then r.overlap = r.overlap + 1 end
      end
      return false
    end
    if perFrame then LoopInGameThreadAfterFrames(1, sample)
    else LoopInGameThreadWithDelay(16, sample) end
    LoopInGameThreadWithDelay(5000, function()
      local p = S.prof; if not p then return true end
      local combat = p.frames.fight
      local ready = combat and (combat.sum >= 20 or (not S.trip and combat.sum >= 3))
      if not (once and ready) and not (C.PerfLog and now() - p.t0 >= 60) then return false end
      local lines = { string.format('%s | %s | %s', os.date('%Y-%m-%d %H:%M:%S'), p.boss or 'outside replay',
        perFrame and 'engine frame intervals' or 'timer samples') }
      for kind, r in pairs(p.frames) do
        lines[#lines + 1] = string.format('%s | %d samples | %.1f ms avg | %.1f ms max | %d over 25 ms | %d with Lua work over 3 ms',
          kind, r.n, 1000 * r.sum / r.n, 1000 * r.max, r.slow, r.overlap)
      end
      for name, r in pairs(p.work) do
        lines[#lines + 1] = string.format('%s | %d updates | %.2f ms avg | %.1f ms max | %d over 3 ms',
          name, r.n, 1000 * r.sum / r.n, 1000 * r.max, r.slow)
      end
      for name, r in pairs(p.combatWork) do
        lines[#lines + 1] = string.format('in combat %s | %d updates | %.2f ms avg | %.1f ms max | %d over 3 ms',
          name, r.n, 1000 * r.sum / r.n, 1000 * r.max, r.slow)
      end
      table.sort(lines)
      if once and ready then
        local file = io.open(MOD_DIR .. '/performance.txt', 'wb')
        if not file then return false end
        local written = file:write(table.concat(lines, '\n'), '\n')
        if not (file:close() and written) then return false end
        os.remove(requestPath)
        once = false
      end
      if C.PerfLog then for _, line in ipairs(lines) do log('perf ' .. line) end end
      S.prof = (once or C.PerfLog) and newProf() or nil
      return not S.prof
    end)
  end
end
startPerformanceCapture()
end

local function onKey(name, default, fn)
  local k = Key[C[name] or default]
  if not k then log('invalid key for ' .. name .. ', using ' .. default); k = Key[default] end
  RegisterKeyBind(k, function()
    ExecuteInGameThread(function()
      local ok, e = pcall(fn); if not ok then log(name .. ' error: ' .. tostring(e)) end
    end)
  end)
end

onKey('AbandonKey', 'F7', function()
  local tr = S.trip
  if tr and tr.phase == 'rush-retry' then
    if tr.travelDialog then Dialog.close(tr.travelDialog) end
    tr.autoRetryAt, tr.travelDialog = nil, nil
    returnToBell()
    return
  end
  if tr and (IN_ARENA[tr.phase] or tr.mountainShot or tr.phase == 'mountain-fade'
    or (tr.mountainMove and tr.phase == 'streaming')) then returnToBell() end
end)

onKey('RestartKey', 'F8', function() restartFight() end)

do
  S.altLeft, S.altRight = {KeyName=FName('LeftAlt')}, {KeyName=FName('RightAlt')}
  local read = S.rescue.reader()
  local function recover()
    if S.mapBusy or now() < S.mapReadyAt then read(nil); return end
    local pc = controller()
    local action = read(pc)
    if not action or S.defeat or gamePaused(pc) then return end
    local p, tr = player(), S.trip
    if not p or not playerAlive(p) or (tr and (tr.playerDead or tr.phase == 'loading'
      or tr.phase:find('^return%-'))) then return end
    libs()
    if action == 'restore' then
      if tr and tr.cut then return end
      local restored = S.rescue.restore(p, Find.first('EventPipelineManager'), function(path)
        local c = StaticFindObject(path)
        if valid(c) then return c end
        return K:LoadClassAsset_Blocking(K:Conv_SoftClassPathToSoftClassRef(K:MakeSoftClassPath(path)))
      end)
      if restored and tr then
        tr.pawnAddr, tr.lastHP, tr.revives = restored:GetAddress(), nil, nil
        tr.floorGrace = now() + 1
        if S.lockOn then S.lockOn = setHealthLock(restored, true) end
      end
      return
    end
    local dest = S.rescue.destination(Find.first('BellManager'), tr and tr.origin, bellTarget)
    if not dest then return end
    if S.landing then
      if S.landing.lock then setHealthLock(p, false) end
      if S.landing.held then holdPlayer(false) end
      S.landing = nil
    end
    if tr then
      for _, name in ipairs({'travelDialog','victory','lost'}) do
        if tr[name] then pcall(Dialog.close, tr[name]); tr[name] = nil end
      end
      tr.origin, tr.nextRow, tr.pendingIntro, tr.postCut = dest, nil, nil, nil
      returnToBell(true)
    end
    if dest.lvl ~= levelName() or dest.crossed then
      if not tr then goBackTo(dest); S.trip.t = now() - 1 end
      return
    end
    -- Place immediately even during combat. Let the regular collision
    -- guard release the pawn when the destination has streamed in.
    if teleportPlayer(dest.x, dest.y, dest.z + 95, dest.yaw) == false then
      if not tr then goBackTo(dest) end
      return
    end
    holdPlayer(true)
    if tr then
      endTrip(nil)
      S.bellReturn.clear(dest)
      fade(false, 0.1)
    end
    S.landing = {x=dest.x, y=dest.y, z=dest.z, yaw=dest.yaw, bell=dest.bell, lvl=dest.lvl,
      at=now(), untilT=now()+25, held=true, days0=tr and tr.days0, init=not tr}
  end
  LoopInGameThreadWithDelay(30, function()
    local ok, err = pcall(recover)
    if not ok and not S.rescueWarning then S.rescueWarning = true; log('recovery unavailable: ' .. tostring(err)) end
    return false
  end)
end

-- Tester mode: no damage taken in replays (the game's own GE_IgnoreAllDamage), bosses with
-- TesterBossHealth of their health, no records written.
S.tester = C.TesterMode == true
do
  -- (few locals here: the main chunk is at Lua's limit of 200)
  local function immune(on)
    local GE_PATH = '/PBZCombatAsset/Prototypes/GameplayEffects/GE_IgnoreAllDamage.GE_IgnoreAllDamage_C'
    local p = player(); if not p then return end
    local ge = StaticFindObject(GE_PATH)
    if not valid(ge) then libs(); pcall(function() ge = K:LoadClassAsset_Blocking(K:Conv_SoftClassPathToSoftClassRef(K:MakeSoftClassPath(GE_PATH))) end) end
    local asc = playerASC(p)
    if not (valid(ge) and asc) then return end
    pcall(function()
      if on then asc:BP_ApplyGameplayEffectToSelf(ge, 1.0, asc:MakeEffectContext())
      else asc:RemoveActiveGameplayEffectBySourceEffect(ge, nil, -1) end
    end)
    S.testerImmune = on and p:GetAddress() or nil
  end
  S.testerImmuneOff = function() if S.testerImmune then pcall(immune, false); S.testerImmune = nil end end
  -- applied while you are in a replay arena, taken off everywhere else
  LoopInGameThreadWithDelay(500, function()
    local tr = S.trip
    local want = S.tester and tr and IN_ARENA[tr.phase] and true or false
    if not (want or S.testerImmune) then return false end
    local p = player()
    local have = S.testerImmune ~= nil and p ~= nil and S.testerImmune == p:GetAddress()
    if want and not have then pcall(immune, true)
    elseif not want and S.testerImmune then pcall(immune, false); S.testerImmune = nil end
    return false
  end)
  local real = { submit = Records.submit, attempt = Records.attempt, submitScore = Records.submitScore }
  Records.submit = function(...) if S.tester then return { medal = 1, new = false, prevSplits = {}, medalNew = false } end return real.submit(...) end
  Records.attempt = function(...) if S.tester then return end return real.attempt(...) end
  Records.submitScore = function(...) if S.tester then return false, nil end return real.submitScore(...) end
  onKey('TesterKey', 'F9', function()
    S.tester = not S.tester
    toast(S.tester and L().testerOn or L().testerOff, 4)
  end)
end


RegisterLoadMapPostHook(function()
  S.mapBusy, S.mapReadyAt = false, now() + 0.5
  Find.reset()
  Bell.reset()
  Cut.reset()
  pcAddr, pcScanAt, S.trigSeen, S.refined = nil, nil, nil, nil
  S.cat, entriesCache = nil, {}
  S.ours, S.trig, S.arenaClassNames = {}, {}, nil
  S.hiddenNPC = nil -- (a new world: its NPCs are new)
  S.fight, S.streamAddr, S.crew = nil, nil, nil
  Arena.forgetWalls()
  Arena.forgetLayers()
  Arena.resetRemovals()
  S.codexLinger = nil -- new world, its codex comes from the save
  S.codexHideUntil = now() + 60
  UI.reset()
  S.xueBar = nil
  S.returnDeadline = nil
  S.checkReturn = MOD_DIR and now() + 2
  local tr = S.trip
  if tr then tr.hiddenHorses = nil end -- the old world's actors are gone
  if tr then tr.soulrend = nil end
  if tr and (tr.phase == 'loading' or tr.phase == 'return-loading') then
    S.checkReturn = nil
    tr.t = now() -- allow the new controller and pawn to initialize after a slow load
  elseif tr then
    -- left the game world mid-replay (quit to menu, reload): never leave saves locked
    S.trip, S.rush = nil, nil
    local pl = player(); if pl and S.lockOn then setHealthLock(pl, false) end
    S.daily = nil
    S.lockOn = false
    if not S.defeat then saveVeto(false) end
  end
end)

math.randomseed(os.time())

-- Developer harness: only when BossReplay\dev.txt exists (never shipped).
do
  local modDir = (debug.getinfo(1, 'S').source or ''):gsub('^@', ''):gsub(string.char(92), '/'):match('^(.*)/Scripts/[^/]*$')
  local f = modDir and io.open(modDir .. '/dev.txt', 'rb')
  if f then
    f:close()
    local ok, e = pcall(function()
      require('dev').init({ S = S, C = C, Cut = Cut, Dialog = Dialog, Arenas = Arenas, Bosses = Bosses, UI = UI,
        log = log, live = live, player = player, levelName = levelName, deathState = deathState, groundZ = groundZ,
        bellTarget = bellTarget, catalogue = catalogue, bossEntries = bossEntries, startTrip = startTrip,
        endTrip = endTrip, returnToBell = returnToBell, healthOf = healthOf, setHealthLock = setHealthLock,
        ownedTags = ownedTags, Arena = Arena, overrideAttr = overrideAttr, restartFight = restartFight,
        startRush = startRush, Records = Records, OPT = OPT, Bell = Bell, withAttributes = withAttributes,
        isolate = isolate, clearArena = clearArena, disableTriggers = disableTriggers, removeStoryBosses = removeStoryBosses,
        sweepArena = sweepArena, afterCutscene = afterCutscene, Find = Find,
        arenaList = arenaList, randomArena = randomArena, chooseArena = chooseArena, startEndless = startEndless,
        bossMusicEntry = bossMusicEntry }, modDir)
    end)
    if not ok then log('dev harness failed: ' .. tostring(e)) end
  end
end
log('Loaded v' .. VERSION .. ' - rest at a bell and choose "' .. L().entry .. '".')
