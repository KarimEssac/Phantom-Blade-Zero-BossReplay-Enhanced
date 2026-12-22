-- Run with Lua 5.4 from BossReplay. Only visual operations are exposed.
local function valid() return true end
local function actor(x,y,z)
  return {
    IsValid=valid, bHidden=false,
    K2_GetActorLocation=function() return {X=x,Y=y,Z=z} end,
    SetActorHiddenInGame=function(self,v) self.bHidden=v end,
  }
end
local map = 'PBZ_Duanhun_WP'
local pawn = actor(-193300,-112600,62000)
local source = actor(-191991.4,-115733.6,62638.5)
local dead = actor(-192601.7,-116789.5,62841.1)
local distant = actor(-194000,-105000,61500)
local function thread(on)
  return {
    IsValid=valid, bVisible=on, bRenderingEnabled=on,
    SetVisibility=function(self,v) self.bVisible=v end,
    SetRenderingEnabled=function(self,v) self.bRenderingEnabled=v end,
  }
end
source.NS_HuXinMiJing_Energy_002=thread(true)
dead.NS_HuXinMiJing_Energy_002=thread(false)
dead.IsFxDeactivated=true
distant.NS_HuXinMiJing_Energy_002=thread(true)
local bodies={source,dead,distant}
local doors={}
local flower=actor(-185743.2,-142377.9,76868.1)
local other=actor(0,0,0)
local animated=actor(-185743.2,-142377.9,76868.1)
local function class(name)
  return function() return {GetFName=function() return {ToString=function()return name end} end} end
end
flower.GetClass,other.GetClass=class('BP_Flower_Broken_C'),class('BP_Flower_Broken_C')
animated.GetClass=class('BP_Flower_Broken_SEQ022_C')
local cast={}
flower.SetActorEnableCollision=function(self,v) assert(not v);self.visualOnly=true end
local initial={Flower_Intact=1,Flower_Broken=0,NoRedNight=2}
local layers, spawned = {}, {}
for key,n in pairs(initial) do layers[key]={value=n,IsValid=valid} end
local manager={
  GetFullName=function()return 'DataLayerManager /Game/Maps/B08_09_12_13/'..map..'.'..map..':PersistentLevel.WorldSettings.WorldPartition_0.DataLayerManager' end,
  GetDataLayerInstanceFromAsset=function(_,asset) return layers[asset.path:match('LD_GP_DuanHunYa_([%w_]+)%.')] end,
  GetDataLayerInstanceRuntimeState=function(_,d) return d.value end,
  SetDataLayerInstanceRuntimeState=function(_,d,value,recursive) assert(not recursive);d.value=value;return true end,
}
local find={
  keep=function(o) return o end, get=function(_,o) if o and not o.destroyed then return o end end,
  valid=function(o) return o and o:IsValid() end,
  actors=function(cls,ctx)
    assert(ctx==pawn)
    if cls:find('ZhiGaoZhe_01') then return bodies end
    if cls:find('MagicDoor') then return doors end
    if cls:find('BP_Flower_Broken_SEQ022') then return cast end
    if cls:find('BP_Flower_Broken') then return {flower,other,animated} end
    error('unexpected actor lookup '..cls)
  end,
}
local env=setmetatable({
  require=function(key) assert(key=='find');return find end,
  StaticFindObject=function(path) return {path=path,IsValid=valid} end,
  FindAllOf=function(key) assert(key=='DataLayerManager');return {manager} end,
  print=function(s) assert(not s:find('failed') and not s:find('lua:'),s) end,
},{__index=_G})
local visual=assert(loadfile('Scripts/soulrend.lua','t',env))()
local function spawn(cls,x,y,z,yaw,setup)
  local o=actor(x,y,z)
  o.SetActorEnableCollision=function(_,on) assert(not on) end
  o.K2_DestroyActor=function(self)self.destroyed=true end
  o.CharacterMovement={DisableMovement=function()o.still=true end}
  o.Mesh={PlayAnimation=function(_,anim,loop)assert(loop);o.anim=anim.path end}
  o.RootComponent={SetAsset=function(_,fx)o.fx=fx.path end,Activate=function()o.active=true end}
  setup(o)
  spawned[#spawned+1]=o
  return o
end
local tr={startRow='BP_Monster_LengTu',phase='fight'}
local t=0
local function update(p,level)
  t=t+1
  visual.update(tr,p or pawn,level or map,t,spawn)
end
local function restored()
  assert(not tr.soulrend and not source.bHidden and not dead.bHidden)
  assert(source.NS_HuXinMiJing_Energy_002.bVisible and source.NS_HuXinMiJing_Energy_002.bRenderingEnabled)
  assert(dead.IsFxDeactivated and not dead.NS_HuXinMiJing_Energy_002.bVisible)
  for key,n in pairs(initial) do assert(layers[key].value==n,key) end
  for _,o in ipairs(spawned)do assert(o.destroyed and o.bHidden) end
end
tr.arenaRow='other';update();restored()
tr.arenaRow=nil;update(pawn,'PBZ_Xigu_WP');restored()
update(actor(-193300,-112600,4499905));restored()
tr.phase='streaming';update();restored()
assert(#spawned==0)
tr.phase='settle';tr.pendingIntro={};update()
assert(layers.Flower_Broken.value==2 and layers.Flower_Intact.value==0 and layers.NoRedNight.value==0)
assert(flower.visualOnly and not flower.bHidden)
assert(source.bHidden and not source.NS_HuXinMiJing_Energy_002.bVisible and not source.NS_HuXinMiJing_Energy_002.bRenderingEnabled)
assert(not dead.bHidden and not distant.bHidden and distant.NS_HuXinMiJing_Energy_002.bVisible)
assert(#spawned==1 and spawned[1].anim:find('ZhiGaoZhe_deadpose'))
tr.phase='fight';tr.pendingIntro=nil;tr.cut={};update()
assert(#spawned==1)
tr.cut=nil;update();update()
assert(#spawned==2 and spawned[2].anim:find('Menghua_preseq146N_idle') and spawned[2].still)
assert(math.abs(spawned[2]:K2_GetActorLocation().Z-64609.7)<0.01)
update(actor(-193300,-90000,62000));restored()
assert(flower.bHidden and not other.bHidden)
tr.startRow='BP_Monster_MengHua';update()
assert(not tr.soulrend.created.lady and layers.Flower_Broken.value==2)
tr.phase='won';tr.cut={path='/Game/Seq148/Seqs/Seq148.Seq148'};tr.pendingVictory=true;update()
assert(layers.Flower_Broken.value==2 and not flower.bHidden)
source.NS_HuXinMiJing_Energy_002.bVisible=true
tr.cut={path='/Game/Seqs022/Seqs/Seqs022.Seqs022',flowerStart=30,flowerEnd=39,flowerTime=8}
cast={animated}
update()
assert(layers.Flower_Broken.value==2 and not flower.bHidden)
assert(not source.NS_HuXinMiJing_Energy_002.bVisible)
tr.cut.flowerTime=30
animated.bHidden=true;update()
assert(not flower.bHidden)
animated.bHidden=false;update()
assert(layers.Flower_Broken.value==0 and flower.bHidden and not animated.bHidden)
assert(layers.NoRedNight.value==0 and not tr.soulrend.created.beam)
cast={};tr.cut.flowerTime=34;update()
assert(flower.bHidden and layers.Flower_Broken.value==0)
tr.cut.flowerTime=39;update()
assert(layers.NoRedNight.value==2 and not tr.soulrend.created.beam)
tr.cut=nil;tr.pendingVictory=nil;update()
local beam=tr.soulrend.created.beam
assert(beam.active and beam.fx:find('NS_ZuoshangTelePort'))
local door=actor(-191164,-120499,63653)
door.Niagara={IsValid=valid,IsActive=valid,IsVisible=valid}
doors[1]=door;update()
assert(beam.destroyed and not tr.soulrend.created.beam and not door.bHidden)
tr.phase='fight';update()
assert(layers.Flower_Broken.value==2 and layers.NoRedNight.value==0)
assert(not flower.bHidden)
tr.phase='won';tr.pendingVictory=true;tr.cut={path='/Game/Seqs022/Seqs/Seqs022.Seqs022'}
update()
assert(not flower.bHidden)
cast={animated};update()
assert(flower.bHidden and not animated.bHidden)
tr.cut=nil;tr.pendingVictory=nil;update()
assert(layers.NoRedNight.value==2 and flower.bHidden)
tr.phase='fight';update()
tr.phase='won';tr.cut={path='/Game/Seq148/Seqs/Seq148.Seq148'};tr.pendingVictory=true;update()
assert(not flower.bHidden)
tr.cut=nil;tr.pendingVictory=nil;update()
assert(flower.bHidden and layers.NoRedNight.value==2)
tr.phase='return-fade';update();restored()
tr.phase='fight';update();visual.close(tr);visual.close(tr);restored()
initial.Flower_Broken, layers.Flower_Broken.value = 2, 2
flower.bHidden, flower.visualOnly = false, nil
update();visual.close(tr);restored()
assert(not flower.bHidden and not flower.visualOnly)
print('PASS Soulrend visual stages, true-ending threads, actor isolation, retries and restoration')
