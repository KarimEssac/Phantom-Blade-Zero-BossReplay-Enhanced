-- Lua 5.4, no game state or on-disk markers needed.
local files = {}
local function open(path, mode)
  if mode == 'rb' and not files[path] then return end
  if mode == 'wb' then files[path] = '' end
  return {
    close=function() return true end,
    write=function(self, ...) files[path]=(files[path] or '')..table.concat({...}); return self end,
    lines=function() return files[path]:gmatch('[^\n]+') end,
  }
end
local function journal()
  return assert(loadfile('Scripts/bellreturn.lua','t',setmetatable({
    io={open=open}, os={remove=function(path) files[path]=nil;return true end}
  }, {__index=_G})))()
end
local function str(v) return {ToString=function() return v end} end
local slot, lineage, level = 'slot1', 'run1', 'East'
local position = {X=50000,Y=10000,Z=0}
local sls = {
  GetContinueSlotName=function() return str(slot) end,
  GetSaveSlotSummary=function() return {bValid=true, LevelName=str(level),
    PlayerLocation=position, NightmareLineageId=str(lineage)} end,
}
local origin = {bell='Bell_A',lvl='West'}
local function target(id) assert(id == 'Bell_A'); return {lvl='West'} end
local function resume()
  return journal().lookup('mock', sls, level, position, target)
end
journal().arm('mock', sls, origin, {lvl='East',x=50000,y=10000,z=0}, {x=60000,y=9000,z=0})
slot = 'slot2'; assert(not resume())
slot, lineage = 'slot1', 'run2'; assert(not resume())
lineage = 'run1'; assert(resume().bell == origin.bell)
local distant = {X=20000,Y=10000,Z=0}
local function nearest() return {x=20000,y=10000,z=0} end
assert(not journal().lookup('mock',sls,level,distant,target))
assert(journal().lookup('mock',sls,level,distant,target,nearest).bell == origin.bell)
journal().arm('mock', sls, origin, {lvl='North',x=-30000,y=0,z=0})
assert(resume().lvl == 'West') -- interruption before the second transfer commits
level, position = 'North', {X=-30000,Y=0,Z=0}
local recovered = assert(resume())
assert(recovered.bell == origin.bell and recovered.crossed)
journal().clear(recovered)
assert(not resume() and not next(files))
journal().arm('mock', sls, origin, {lvl='North',x=80000,y=0,z=0})
assert(not resume() and not next(files))
print('PASS restart, slot and lineage isolation, interrupted transfers, successful return and stale location')

local function noop() end
local function actor(hp)
  return { hp=hp, IsValid=function() return true end, GetAddress=function(self) return self end }
end
local boss, chosen = actor(1000), actor(100)
local ga = {SelectedActor=chosen, GetAvatarActorFromActorInfo=function() return boss end,
  GetFullName=function() return 'replay passive' end}
local shown, summons, members, made, removed = nil, 0, {}, 0, 0
local bar = {Character=boss, hpbar={IsVisible=function() return true end,GetRenderOpacity=function() return 1 end},
  ForSeq_UpdateHealth=function(_,v) shown=v end,
  IsVisible=function() return true end, GetRenderOpacity=function() return 1 end,
  GetParent=noop, IsInViewport=function() return true end}
local find = {get=function(_,o) return o end,keep=function(o) return o end,
  valid=function(o) return o~=nil end, widgets=function() return {bar} end}
local env = setmetatable({require=function() return find end, FName=function(n) return n end,
  FindAllOf=function() return ga and {ga} or {} end},{__index=_G})
local M = assert(loadfile('Scripts/entourage.lua','t',env))()
local function health(o) return {health=o.hp,max=o.max or o.hp} end
local function size(o,v) o.max,o.hp = v,v end
local lib = { SendGameplayEventToActor=function(_,o,tag,payload)
  assert(o == boss and tag.TagName=='GameplayEvent.SelfSummon' and payload.EventMagnitude==4)
  summons = summons+1
end }
local function update(f,t)
  M.update(f,boss,lib,t,members,function(row,i,n)
    local pos=M.spot({x=0,y=0,z=0,yaw=0},i,n,function() return 0 end)
    made=made+1
    return {row=row,spawnerAddr={SpawnedAI=actor(30)},startedAt=t,pos=pos}
  end,noop,function() removed=removed+1 end,health,function(o) return o.hp<=0 end,noop)
end
local f = {row=M.jade}
update(f,1); update(f,2)
assert(made==2 and members[1].row=='BP_Monster_GoldMaskMan' and members[2].row=='BP_Monster_IronMaskMan')
assert(members[1].pos.y*members[2].pos.y<0)
members[1].bossAddr.hp=0
update(f,3); update(f,10)
assert(made==2 and removed==1 and #members==1 and not f.mates)
print('PASS Jade-Face gets two distinct flanking masks, no respawns or extra phases')

members, made = {}, 0
f = {row=M.xue, bossAddr=boss, wokeAt=1}
M.begin(f,boss,health,size)
assert(boss.hp==100)
update(f,1)
chosen.hp,boss.hp=75,75
update(f,1.2)
local fraction=M.damage(f,health(boss))
local fallback, pc = nil, {}
local ui = {xueBar=function(controller,name,hp,poise)
  fallback = controller and {name=name,hp=hp,poise=poise}
end}
assert(M.display(f,{},pc,ui,'Xue',1)=='native')
assert(shown==0.975 and fraction==shown and f.native and summons==1 and made==0 and not fallback)
boss.AttributeSetBase = {Shachi={CurrentValue=35},Shachi_Max={CurrentValue=100}}
bar.IsVisible=function() return false end
assert(M.display(f,{},pc,ui,'Xue',2)=='replay')
assert(fallback.hp==0.975 and fallback.poise==0.35 and fallback.name=='Xue')
local gap = {pool=f.pool}
assert(M.display(gap,{},pc,ui,'Xue',3)=='replay' and fallback.hp==0.975)
bar.IsVisible=function() return true end
bar.Character=chosen
assert(M.display(f,{},pc,ui,'Xue',4)=='replay')
bar.Character=boss
assert(M.display(f,{},pc,ui,'Xue',5)=='native' and not fallback)
print('PASS missing, hidden, stale, returning Xue bars and shared health during replacement')
chosen.hp=65; update(f,1.4)
assert(M.damage(f,health(boss))==0.965)
assert(M.damage(f,nil,true)==0.89)
local pool = f.pool
ga=nil
f={row=M.xue,bossAddr=boss,pool=pool,wokeAt=10}
boss=actor(1000)
M.begin(f,boss,health,size)
update(f,10);update(f,16);update(f,16.1)
assert(f.fallback and #members==4)
local rows={}
for _,m in ipairs(members) do assert(not rows[m.row]); rows[m.row]=true end
members[1].bossAddr.hp=0; update(f,17)
assert(M.damage(f,health(boss))==0.86)
update(f,19);update(f,19.1)
assert(#members==4 and made==5)
for i=1,9 do
  local left=M.damage(f,nil,true)
  if i<9 then
    assert(left>0)
    f={pool=pool}; M.begin(f,actor(1000),health,size)
  else assert(left==0) end
end
print('PASS Xue native event, relay, HUD, replacement bodies, detached respawns and aggregate victory')
