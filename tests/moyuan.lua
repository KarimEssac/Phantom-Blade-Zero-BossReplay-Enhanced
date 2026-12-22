-- Simulate the replay actor, without starting a story quest or a game save.
local current, hints, flashes, attached, equipped, reveals
local function valid(o) return o and o.valid end
local ui = {lesson = function(_, lines, colors)
  hints = lines and table.concat(lines, ' ')
  flashes = colors
end}
local find = {valid = valid, get = function(_, addr) if addr == 7 then return current end end}
local function player() return {}, {} end
local bosses = assert(loadfile('Scripts/bosses.lua'))()
local env = setmetatable({require = function(name) return ({ui=ui,find=find,bosses=bosses})[name] end}, {__index=_G})
local mod = assert(loadfile('Scripts/moyuan.lua', 't', env))()
local base = {valid=true}
local function blade(id, className)
  local class = {
    GetFName = function() return {ToString=function() return className or 'BP_Weapon_MoTian_C' end} end,
    GetCDO = function() return {WeaponMesh={GetMaterial=function() return base end}} end,
  }
  local mesh = {valid=true, bHiddenInGame=true, visible=false,
    GetAddress=function() return id end,
    SetMaterial=function(self, _, mat) self.material=mat end,
    IsVisible=function(self) return self.visible end,
    SetVisibility=function(self, state) self.visible=state end,
    SetHiddenInGame=function(self, state) self.bHiddenInGame=state end}
  return {valid=true, bHidden=true, WeaponMesh=mesh, GetClass=function() return class end,
    SetActorHiddenInGame=function(self,state) self.bHidden=state end}
end
local tr = {phase='fight'}
local function tick(f,t) mod.tick(tr,f,player,'en',t,error) end
local expected = {'blue-flash','switch weapons','Keep attacking','Power Surge'}
for i,variant in ipairs({1,3,2,4,5}) do
  local f = {row=i==5 and 'BP_Monster_MoTian' or 'BP_Monster_MoTian_LongZhu_0'..variant, bossAddr=7}
  local other, sword = blade(8,'BP_Weapon_Hun_C'), blade(9)
  attached, equipped, reveals = {}, {other}, 0
  current = {
    GetCurrentWeapons=function() return equipped end,
    GetAttachedActors=function(_, out) for j,w in ipairs(attached) do out[j]=w end end,
    ShowWeaponEffect=function() reveals=reveals+1 end,
  }
  tr.pendingIntro=true
  tick(f,0)
  assert(not hints)
  tr.pendingIntro, tr.cut = nil, {}
  tick(f,1)
  assert(not hints and reveals==0)
  tr.cut=nil
  tick(f,2)
  if i<5 then
    assert(hints:find(expected[i],1,true) and flashes==(i==1))
  else assert(not hints) end
  if i==3 then attached[1]={get=function() return sword end} else equipped[2]=sword end
  tick(f,3)
  assert(other.bHidden and not other.WeaponMesh.visible)
  if i==1 then
    assert(sword.bHidden and reveals==0)
  else
    assert(not sword.bHidden and not sword.WeaponMesh.bHiddenInGame and sword.WeaponMesh.visible)
    assert(sword.WeaponMesh.material==base and reveals==(i==5 and 0 or 1))
    sword.WeaponMesh.visible=false
    sword.WeaponMesh.material='attack'
    tick(f,4)
    assert(sword.WeaponMesh.visible and sword.WeaponMesh.material=='attack' and reveals==(i==5 and 0 or 1))
  end
  f.deadAt=5
  tick(f,5)
  assert(not hints)
end
tick({row='BP_Monster_JingYe',bossAddr=7},6)
assert(not hints)
print('PASS four masked lessons, no final hint, late weapons, isolated sword reveal and cleanup')
