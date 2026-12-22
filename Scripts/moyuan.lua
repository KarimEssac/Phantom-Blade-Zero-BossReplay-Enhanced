-- The pillar quest normally owns both the hint and the sword reveal.
-- Detached replays must not start that quest or write its progress tags.
local Find = require('find')
local UI = require('ui')
local Bosses = require('bosses')
local M = {}

local lessons = {
  en = {
    { 'Parry blue-flash attacks.', 'Perfect Dodge red-flash attacks.' },
    { 'If he drains your Sha-Chi, switch', 'weapons to refill it completely.' },
    { 'Keep attacking. His Sha-Chi recovers', 'quickly when you let up.' },
    { 'Interrupt powerful skills with a Power Surge.', 'Use Sha-Chi Attacks to build', 'Sha-Chi Essence faster.' },
  },
  fr = {
    { 'Parez les attaques à éclat bleu.', 'Esquivez parfaitement les éclats rouges.' },
    { 'Quand il épuise votre Sha-Chi, changez', 'd’arme pour le récupérer entièrement.' },
    { 'Attaquez sans relâche. Son Sha-Chi', 'se régénère vite dès que vous arrêtez.' },
    { 'Interrompez ses techniques avec une', 'décharge de puissance. Les attaques de', 'Sha-Chi génèrent plus vite de l’essence.' },
  },
  ['zh-Hans'] = {
    { '招架蓝光攻击。', '用完美闪避躲开红光攻击。' },
    { '杀气耗尽时，切换武器即可回满杀气。' },
    { '连续进攻！一旦停手，', '对手的杀气就会迅速恢复。' },
    { '用爆气打断对手的强力招式。', '使用杀气攻击可更快积攒杀气精华。' },
  },
  ['zh-Hant'] = {
    { '招架藍光攻擊。', '用完美閃避躲開紅光攻擊。' },
    { '殺氣耗盡時，切換武器即可回滿殺氣。' },
    { '連續進攻！一旦停手，', '對手的殺氣就會迅速恢復。' },
    { '用爆氣打斷對手的強力招式。', '使用殺氣攻擊可更快積攢殺氣精華。' },
  },
}

local function unwrap(entry)
  local wrapped, value = pcall(function() return entry:get() end)
  return wrapped and value or entry
end

local function swordOf(boss)
  local function find(list)
    for _, entry in ipairs(list or {}) do
      local w = unwrap(entry)
      if Find.valid(w) and w:GetClass():GetFName():ToString() == 'BP_Weapon_MoTian_C'
        and Find.valid(w.WeaponMesh) then return w end
    end
  end
  local ok, sword = pcall(function() return find(boss:GetCurrentWeapons()) end)
  if ok and sword then return sword end
  -- The sword can attach before the active weapon slot is populated.
  local attached = {}
  boss:GetAttachedActors(attached, true, true)
  return find(attached)
end

local function reveal(f, boss, trial)
  local sword = swordOf(boss)
  if not sword then return end
  local mesh = sword.WeaponMesh
  local addr = mesh:GetAddress()
  if f.shownBlade ~= addr then
    -- Restore the base blade independently of the temporary flash effects.
    -- Only the masked variants have the reveal effect configured.
    pcall(function()
      local material = sword:GetClass():GetCDO().WeaponMesh:GetMaterial(0)
      if Find.valid(material) then mesh:SetMaterial(0, material) end
    end)
    if trial then pcall(function() boss:ShowWeaponEffect() end) end
    f.shownBlade = addr
  end
  if sword.bHidden then sword:SetActorHiddenInGame(false) end
  if mesh.bHiddenInGame then mesh:SetHiddenInGame(false, false) end
  if not mesh:IsVisible() then mesh:SetVisibility(true, false) end
end

function M.tick(tr, f, player, lang, t, log)
  local active = tr and tr.phase == 'fight' and f and f.bossAddr and not (tr.cut or tr.pendingIntro
    or tr.phaseLayerAt or tr.playerDead or f.deadAt or f.diedEvent)
  local row = active and f.row
  local trial = row and Bosses.maskedTrial(row)
  local final = row == 'BP_Monster_MoTian'
  local boss = (trial or final) and Find.get(f.cls, f.bossAddr)
  if not (trial and boss) then UI.lesson(nil) end
  if not boss then return end
  if trial ~= 1 and t >= (f.bladeCheck or 0) then
    f.bladeCheck = t + (f.shownBlade and 0.5 or 0.15)
    local ok, err = pcall(reveal, f, boss, trial)
    if not ok and not f.bladeWarning then
      f.bladeWarning = true
      log('Mo Yuan sword: ' .. tostring(err))
    end
  end
  if trial then
    local _, pc = player()
    if pc then UI.lesson(pc, (lessons[lang] or lessons.en)[trial], trial == 1) end
  end
end

return M
