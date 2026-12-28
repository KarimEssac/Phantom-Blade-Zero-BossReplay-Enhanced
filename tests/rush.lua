-- Run from the mod root with Lua 5.4. Simulate UE4SS travel and fight
-- completion while using the mod's real menu, queue, map hooks and ticks.
package.path = 'Scripts/?.lua;' .. package.path
local function noop() end
local function valid() return true end
local function upvalue(fn, name)
  for i = 1, 100 do
    local k, v = debug.getupvalue(fn, i)
    if k == name then return v end
    if not k then break end
  end
  error('missing upvalue ' .. name)
end

local time, level = 10, 'PBZ_Xigu_WP'
local tick, pre, post, answer, veto, deferred, refused, transferCount, uiTicks, healthLock
local keys, hooks, results = {}, {}, {}
local held, rescueKeys = {}, nil
local pawn = {
  IsValid = valid, GetAddress = function() return 1 end,
  GetFullName = function() return 'BP_Renewal_Hun /Game/Test.' .. level .. ':PersistentLevel.Player' end,
  K2_GetActorLocation = function() return { X = 1, Y = 2, Z = 3 } end,
  K2_GetActorRotation = function() return { Yaw = 4 } end,
  CharacterMovement = { StopMovementImmediately = noop, SetMovementMode = noop },
}
local pc = { Pawn = pawn, Player = pawn, IsValid = valid, GetFullName = function() return 'test pc' end }
function pc:IsInputKeyDown(key) return held[key.KeyName] == true end
local effects = {
  IsValid = valid, MakeEffectContext = noop,
  BP_ApplyGameplayEffectToSelf = function() healthLock = true end,
  RemoveActiveGameplayEffectBySourceEffect = function() healthLock = false end,
  GetAbilitySystemComponent = function(self) return self end,
}
local sls = {
  IsValid = valid,
  EnterSaveVeto = function() veto = true end, ExitSaveVeto = function() veto = false end,
  TeleportTo = function(_, target)
    assert(not veto and not healthLock)
    assert(target ~= 'PBZ_WP_ZhuLinGuWu')
    if refused then return false end
    transferCount = transferCount + 1
    pre()
    level = target
    if not deferred then post() end
  end,
}
local function mock(methods) return setmetatable(methods, { __index = function() return noop end }) end
local C, bosses, arenas = require('config'), require('bosses'), require('arenas')
C.AllowUnmetBosses, C.Language = true, 'en'
local cat = { regions = {}, byRow = {} }
bosses.build = function() return cat end
local function region(id, rows)
  local r = { id = id, name = id, bosses = {} }
  for _, row in ipairs(rows) do
    local b = { name = row, row = row }
    r.bosses[#r.bosses + 1], cat.byRow[row] = b, b
  end
  return r
end
local chief, leng, meng = 'BP_Monster_HuaShan_Blue', 'BP_Monster_LengTu', 'BP_Monster_MengHua'
local first = region('first', { 'BP_Monster_PengMeng_Axe', 'BP_Monster_AHua_GuiTouDao' })
local second = region('second', { 'BP_Monster_HuaQianXIao', 'BP_Monster_JingYe' })
local mandate = region('mandate', { 'BP_Monster_BiYuan', chief })
local soulrend = region('soulrend', { leng, meng })
local young, adult = 'BP_Monster_ZuoShang_Young_Tutorial', 'BP_Monster_ZuoShang'
local home = region('ZhuLinGuWu', { young, adult })
-- Fill the rest of the simulated unlocked catalogue with distinct starting rows.
local rest, later = {}, {}
for _, row in pairs(C.ExtraPhases) do later[row] = true end
for row in pairs(arenas) do
  if not (cat.byRow[row] or later[row] or C.Unplayable[row] or row:match('_P2$')) then
    rest[#rest + 1] = row
  end
end
table.sort(rest)
assert(#rest >= 48)
cat.regions = { first, home, second, mandate, soulrend, region('rest', {table.unpack(rest, 1, 48)}) }
local modules = {
  find = mock({
    valid = function(o) return o and o:IsValid() end,
    first = function(name) if name == 'PBZSaveLoadSubsystem' then return sls end end,
    actors = function() return {} end, keep = function(o) return o end,
    get = function(_, o) return o end,
  }),
  arena = mock({ restoreLayers = function() return 0 end, activateLayers = function() return 0 end,
    setMirrorwoodFlowers = function() return 4 end }),
  bellmenu = mock({}), ui = mock({ tick = function() uiTicks = uiTicks + 1 end }),
  dialog = mock({ show = function() return {} end, poll = function() return answer end }),
  cutscene = mock({}),
  records = mock({
    fmt = tostring, key = function(k) return k end,
    submit = function(key, seconds, hits)
      results[#results + 1] = { key, seconds, hits }
      return { medal = 1 }
    end,
  }),
}
local env = setmetatable({
  os = { clock = function() return time end, time = os.time, date = os.date }, io = { open = noop },
  require = function(name) return modules[name] or require(name) end,
  print = function(s) if s:find('tick error', 1, true) then error(s) end end,
  StaticFindObject = function(path)
    if path:find('AbilitySystemBlueprintLibrary') or path:find('GE_LockHealth') then return effects end
  end,
  FindAllOf = function(name) return name == 'BP_PlayerController_C' and {pc} or {} end,
  FName = function(s) return s end, Key = { F7 = 'F7', F8 = 'F8', F9 = 'F9' },
  RegisterKeyBind = function(key, fn) keys[key] = fn end,
  ExecuteInGameThread = function(fn) fn() end,
  RegisterHook = function(path, fn) hooks[path] = fn end,
  RegisterLoadMapPreHook = function(fn) pre = fn end, RegisterLoadMapPostHook = function(fn) post = fn end,
  LoopInGameThreadWithDelay = function(ms, fn) if ms == 100 then tick = fn elseif ms == 30 then rescueKeys = fn end end,
}, { __index = _G })
-- The assistance hooks live in a separate module with its own environment.
modules.rescue = assert(loadfile('Scripts/rescue.lua', 't', env))()
modules.encounters = assert(loadfile('Scripts/encounters.lua', 't', env))()
modules.outlaw = assert(loadfile('Scripts/outlaw.lua', 't', env))()
modules.guardians = assert(loadfile('Scripts/guardians.lua', 't', env))()
assert(loadfile('Scripts/main.lua', 't', env))()
local S = upvalue(post, 'S')
local finishArena = S.finishArena
local victory = upvalue(upvalue(tick, 'TICKS')[2][2], 'showVictory')
local bell = modules.bellmenu
local function step(seconds)
  time = time + seconds
  tick()
end
local function win()
  local tr = S.trip
  tr.phase, tr.clock, tr.hits = 'won', { acc = 2 }, 1
  victory(tr)
end
local function advance()
  win()
  assert(S.trip.phase == 'rush-next')
  step(3.1)
end

local choices, back, refills
bell.showPaged = function(items, onBack) choices, back = items, onBack end
local function chooseRush(region, refill)
  choices, back = nil, nil
  bell.rushItem(region).fn()
  assert(choices and #choices == 2 and not S.rush)
  assert(choices[1].text:find('Keep remaining') and choices[2].text:find('Refill medicines'))
  assert(back == (region and bell.showBosses or bell.showChallenges))
  choices[refill and 2 or 1].fn()
  assert(S.rush.refill == (refill == true))
end
local originalRefill = S.recovery.refillMedicine
refills = 0
S.recovery.refillMedicine = function() refills = refills + 1; return true end
transferCount, uiTicks = 0, 0
chooseRush(nil)
local rush = S.rush
assert(#rush.rows == 56, #rush.rows)
assert(#bell.bossEntries(home) == 0)
for _, row in ipairs(rush.rows) do assert(row ~= young and row ~= adult) end
for i = 1, 56 do
  local tr = S.trip
  assert(tr.phase == 'closing' and tr.startRow == rush.rows[i] and rush.i == i)
  assert(tr.support == nil and tr.origin == rush.origin and veto)
  step(0.7)
  deferred = transferCount % 2 == 1
  local cross, before = level ~= tr.arena.lvl, uiTicks
  step(0.6)
  if cross then
    assert(S.trip == tr and S.rush == rush and tr.phase == 'loading', 'lost run on map transfer ' .. i)
    assert(uiTicks == before and not veto, 'old world tick after transfer')
    if deferred then step(1); assert(uiTicks == before); post() end
    step(1.2)
  end
  assert(tr.phase == 'streaming' and level == tr.arena.lvl and veto)
  if i < 56 then advance() else win() end
  assert(rush.acc == 2 * i and rush.hits == i)
  assert(#results == (i == 56 and 1 or 0))
end
assert(transferCount >= 2 and S.trip.rushDone and results[1][1] == 'rush:all')
assert(results[1][2] == 112 and results[1][3] == 56)
answer, deferred = 'ok', false
step(2.9)
assert(S.trip.resultPrompt and not S.trip.victory)
step(0.2)
assert(not S.trip.resultPrompt and S.trip.victory)
step(0.1)
assert(not S.rush and S.trip.phase == 'return-fade')
step(0.6)
assert(S.trip.phase == 'return-loading')
step(2.1)
step(11) -- landing protection expires ten seconds after returning
assert(not S.trip and not veto and not healthLock and level == 'PBZ_Xigu_WP')
print('PASS 56 simulated wins, ' .. transferCount .. ' transfers, original bell, one record')

assert(refills == 0)
chooseRush(mandate, true)
assert(S.trip.support == nil)
advance()
assert(S.trip.support and S.trip.startRow == chief and refills == 1)
local f = { row = 'BP_Monster_HuaShan_JianOu', bossAddr = 1 }
S.encounters.onSummon(S.trip, f, { Pawn = pawn })
assert(f.mateRows[1] == S.encounters.redRow)
post()
assert(not S.rush and not S.trip and not veto)
chooseRush(soulrend)
local query = hooks['/Script/ProjectPBZ.EventPipelineManager:HasTagWithOutSource']
for _, row in ipairs({ leng, meng }) do
  assert(S.trip.support and S.trip.startRow == row)
  S.trip.phase, S.fight = 'fight', { row = row, bossAddr = 2 }
  local tag = { TagName = { ToString = function() return 'dhy.结局条件.湖心秘密' end } }
  assert(query(nil, { get = function() return tag end }) == true)
  S.fight = nil
  if row == leng then advance() end
end
post()
print('PASS regional Red, Leng Tu allies and Lady Inanis, unrelated boss unchanged')

do
  local real, cleared = S.bellReturn, false
  local origin = {bell='Bell_A',lvl='PBZ_Xigu_WP',x=1,y=2,z=3,yaw=4,returnPath='mock'}
  S.bellReturn = {
    lookup = function(_, subsystem, current)
      assert(subsystem==sls and current=='PBZ_Fujizhilin_WP')
      return origin
    end,
    clear = function(o) assert(o==origin); cleared=true end,
  }
  level, S.checkReturn = 'PBZ_Fujizhilin_WP', time
  step(1)
  assert(S.trip.origin==origin and S.trip.phase=='return-fade' and veto and not cleared)
  step(0.7)
  assert(S.trip.phase=='return-loading' and level==origin.lvl and not cleared)
  step(2.2)
  assert(not S.trip and not veto and cleared)
  step(11)
  S.bellReturn = real
  print('PASS automatic load recovery uses return-only transfer and clears after arrival')
end

level, refused, answer = 'PBZ_Xigu_WP', true, nil
chooseRush(nil)
advance(); advance()
local tr = S.trip
step(0.7); step(0.6)
assert(tr.phase == 'rush-retry' and veto and tr.autoRetryAt)
step(1.1); step(0.6)
assert(tr.travelDialog and not tr.autoRetryAt and S.rush.i == 3)
answer, refused = 'yes', false
step(0.1); step(0.6); step(1.2)
assert(S.trip == tr and tr.phase == 'streaming' and S.rush.acc == 4 and S.rush.hits == 2)
tr.pulled, answer = true, nil
step(50)
assert(tr.travelDialog and tr.phase == 'rush-retry')
answer = 'no'
step(0.1)
assert(not S.rush and tr.phase == 'return-fade' and #results == 1)
print('PASS failed transfer, automatic and manual retry, streaming timeout and decline')
post()

answer, level = nil, 'PBZ_Xigu_WP'
chooseRush(first)
local nextRow = S.rush.rows[2]
local original = arenas[nextRow]
arenas[nextRow] = nil
advance()
assert(S.trip.phase == 'rush-retry' and S.rush.i == 1 and S.rush.acc == 2)
arenas[nextRow] = original
step(1.1); step(0.1)
assert(S.rush.i == 2 and S.trip.startRow == nextRow and S.rush.acc == 2)
post()

chooseRush(first)
step(0.7); step(0.6)
S.trip.phase, S.trip.landed = 'settle', time - 10
S.finishArena = function() return nil end
step(0.1)
assert(S.trip.phase == 'rush-retry' and S.trip.autoRetryAt)
step(1.1); step(0.6)
S.trip.phase, S.fight = 'fight', { startedAt = time - 31, row = S.trip.row }
step(0.1)
assert(S.trip.travelDialog and not S.fight and S.rush.i == 1)
answer = 'timeout'
step(0.1)
keys.F8()
assert(S.trip.phase == 'fading')
step(0.6)
S.trip.pulled = true
step(50)
keys.F7()
assert(not S.rush and S.trip.phase == 'return-fade' and not healthLock)
post()
print('PASS preparation, placement, spawn timeout and keyboard recovery')
assert(refills == 1)
local priorKey = modules.records.key
modules.records.key = function(id, diff) return id .. '|' .. diff end
chooseRush(nil, true)
assert(S.rush.diff:find('+refill', 1, true))
advance()
assert(refills == 2 and S.rush.i == 2)
S.rush.i = #S.rush.rows
win()
assert(refills == 3 and S.trip.rushDone)
assert(results[#results][1] == 'rush:all|story+refill')
modules.records.key = priorKey
post()
do
  local score, count
  modules.records.submitScore = function(key, n) score, count = key, n end
  modules.records.key = function(id, diff) return id .. '|' .. diff end
  for i=1,2 do
    local menu = bell.challengeItems()
    menu[#menu-1].fn()
    assert(#choices == 2 and back == bell.showChallenges and not S.rush)
    local before = refills
    choices[i].fn()
    local r = S.rush
    assert(r.endless and r.refill == (i == 2))
    for _, row in ipairs(r.rows) do assert(row ~= young and row ~= adult) end
    advance()
    assert(refills == before+i-1 and r.i == 2)
    r.i = #r.rows
    win()
    assert(score == (i == 2 and 'endless|story+refill' or 'endless|story') and count == #r.rows)
    assert(refills == before+2*(i-1))
    post()
  end
  modules.records.key, modules.records.submitScore = priorKey, nil
  print('PASS Endless medicine choices, score separation and roster')
end
S.recovery.refillMedicine = originalRefill
print('PASS optional regional and All Bosses refills, final victory and unchanged carry-over mode')

do
  local charges, display, limits = {0,1}, {0,1}, {5,3}
  local backpack = {}
  function backpack:GetMedicineByIndex(slot) return {ToString=function() return tostring(slot+1) end} end
  function backpack:GetMedicineTotalMaxUsage(id) return limits[tonumber(id)] end
  function backpack:GetCurrentMedicineNum(id, current, _, shown)
    current.CurrentNum, shown.DisplayTime = charges[tonumber(id)], display[tonumber(id)]
    return true
  end
  function backpack:RestoreQuickItems() charges[1] = limits[1] end -- stale HUD and a missed slot
  function backpack:AddMedicineAmount(id, count)
    local k = tonumber(id)
    charges[k] = math.min(limits[k], charges[k] + count)
  end
  function backpack:UseMedicine(id, cost)
    assert(cost == 0)
    display[tonumber(id)] = charges[tonumber(id)]
  end
  local oldFirst, oldRecovery = modules.find.first, S.recovery
  modules.find.first = function(name)
    if name == 'PBZBackPackSubsystem' then return backpack end
    return oldFirst(name)
  end
  S.recovery = assert(loadfile('Scripts/recovery.lua','t',env))()
  chooseRush(first, true)
  assert(charges[1] == 0 and charges[2] == 1)
  advance()
  assert(charges[1]==5 and charges[2]==3 and display[1]==5 and display[2]==3)
  post()
  modules.find.first, S.recovery = oldFirst, oldRecovery
  print('PASS regional rush restores both equipped medicine slots and their HUD counts')
end

for _, row in ipairs({ chief, leng, meng }) do
  for index = 1, 2 do
    choices = nil
    bell.onPick(row)
    assert(choices and #choices == 2)
    choices[index].fn()
    assert(S.trip.support == (index == 2))
    post()
  end
end
print('PASS individual encounter options')

-- Exercise the post-gate placement code with the replay boss already spawned.
local a = arenas.BP_Monster_Scavenger
local boss = { CapsuleComponent = { GetScaledCapsuleRadius = function() return 250 end } }
local scene, destination, ignored
local collision = { IsValid = valid }
local function radius(v) return math.sqrt((v.X - a.x)^2 + (v.Y - a.y)^2) end
local function floorHit(from, to, hit, solid)
  local z = a.z
  if solid and scene == 'water' then z = z - 160 end
  if solid and scene == 'void' then return false end
  if not solid and scene == 'invisible' then return false end
  if z > from.Z or z < to.Z then return false end
  hit.bBlockingHit, hit.ImpactPoint = true, { Z = z }
  return true
end
function collision:LineTraceSingle(_, from, to, _, _, _, _, hit)
  return floorHit(from, to, hit, false)
end
function collision:LineTraceSingleByProfile(_, from, to, _, _, skip, _, hit)
  if from.X == to.X and from.Y == to.Y then return floorHit(from, to, hit, true) end
  if scene == 'wall' then return true end
  if scene == 'body' and skip[1] == boss then ignored = true; return false end
  return scene ~= 'clear' and radius(to) < 300
end
function collision:PBZActorTeleportTo(_, location) destination = location end
local originalFind = env.StaticFindObject
env.StaticFindObject = function(path)
  if path:find('KismetSystemLibrary') or path:find('PBZBlueprintFunctionLibrary') then return collision end
  return originalFind(path)
end
modules.arena.gateOnPath = function() return scene == 'gate' end
modules.arena.measureFogDoors = function() return 1500 end
modules.arena.buildWalls = function() return 24 end
local function place(mode, row)
  scene, destination, ignored = mode, nil, false
  S.fight = { row = row or 'BP_Monster_Scavenger', bossAddr = boss }
  local attempt = { arena = a, floorZ = a.z, settle = { checkAt = time - 4 } }
  local ready = finishArena(attempt, time, pawn)
  assert((destination ~= nil) == (ready == true))
  return ready
end
assert(place('body') and ignored and math.abs(radius(destination) - 1500) < 1)
assert(place('parts') and radius(destination) > 400)
assert(place('invisible') and destination.Z == a.z + 95)
for _, mode in ipairs({ 'gate', 'water', 'wall', 'void' }) do assert(not place(mode), mode) end
assert(not place('body', chief) and not ignored)
print('PASS Scavenger body, separate collision, walkable floor, gate, water, wall and void')

S.finishArena = finishArena
local tripTick = upvalue(tick, 'TICKS')[2][2]
local row = 'BP_Monster_Scavenger'
pawn.K2_GetActorLocation = function() return destination end
for _, rushMode in ipairs({ false, true }) do
  scene = 'parts'
  local intro = { path = 'Seq101' }
  S.rush = rushMode and { id = 'all', i = 6, rows = { [6] = row }, acc = 17, hits = 2 } or nil
  S.trip = { phase = 'settle', landed = time - 1, row = row, startRow = row, arena = a,
    floorZ = a.z, settle = { checkAt = time - 4 }, pendingIntro = intro, idx = 1 }
  S.fight = { row = row, bossAddr = boss }
  tripTick()
  assert(S.trip and S.trip.phase == 'fight' and S.trip.pendingIntro == intro)
  assert(S.trip.startSpot.x == destination.X and S.fight.bossAddr == boss)
  if rushMode then assert(S.rush.i == 6 and S.rush.acc == 17 and S.rush.hits == 2) end
end
print('PASS Scavenger starts in individual replay and rush with intro and progress intact')

-- Run the real combat tick against the ice arena and a borrowed arena.
local fightTick = upvalue(tick, 'TICKS')[3][2]
do
  local getBar = upvalue(tick, 'TICKS')[5][2]
  local oldUI, oldEnc = modules.ui.xueBar, S.entourage
  local display, hidden
  modules.ui.xueBar = function(controller, name, hp)
    if controller then display=hp else hidden=true end
  end
  S.entourage = assert(loadfile('Scripts/entourage.lua','t',env))()
  local oldTrip, oldFight = S.trip, S.fight
  S.trip, S.fight = {phase='fight',pendingIntro=true}, {row=S.entourage.xue}
  getBar()
  assert(not display)
  S.trip.pendingIntro = nil
  getBar()
  assert(display==1)
  S.fight={row=S.entourage.xue,pool={left=678,max=1000},replacement=true}
  getBar()
  assert(display==0.678 and not hidden)
  S.fight=nil
  getBar()
  assert(hidden and not S.xueBar)
  modules.ui.xueBar, S.entourage, S.trip, S.fight = oldUI, oldEnc, oldTrip, oldFight
  print('PASS Xue encounter bar opens after intro, survives body gaps and closes on exit')
end
local ice = 'BP_Monster_QiShu_Bing'
a, scene = arenas[ice], 'clear'
local function at(x, y) return { X = a.x + x, Y = a.y + y, Z = a.z + 100 } end
local pos, resets, stops, hp = at(0, 0), 0, 0, 71
local hansui = {
  IsValid = valid, GetHealth = function() return hp end,
  K2_GetActorLocation = function() return pos end,
  Controller = { StopMovement = function() stops = stops + 1 end },
  CharacterMovement = { StopMovementImmediately = noop },
  K2_SetActorLocation = function(_, point, sweep, _, teleport)
    assert(not sweep and teleport and point.Z == a.z + 120)
    resets, pos = resets + 1, point
    return true
  end,
  K2_SetActorRotation = noop,
}
local iceTrip = { phase = 'fight', arena = a, row = ice, startRow = ice, floorZ = a.z,
  wallC = { x = a.x, y = a.y }, wallR = 5000, startSpot = { x = a.x + 1500, y = a.y, z = a.z } }
local iceFight = { row = ice, arena = a, bossAddr = hansui, startedAt = time }
S.trip, S.fight, destination = iceTrip, iceFight, at(1500, 0)
local function combat(dt) time = time + dt; fightTick() end
pos = at(2000, 0)
combat(1); combat(1)
assert(resets == 0)
pos = at(0, 5100)
combat(1)
assert(resets == 1 and pos.X == a.x and pos.Y == a.y, 'Hansui escaped the outer ring')
pos = at(-2700, 0)
combat(1)
pos = at(-1200, 0)
combat(0.35)
assert(resets == 1, 'brief dash interrupted')
pos, destination = at(-2700, 0), at(0, 0)
combat(1); combat(0.7)
assert(resets == 2 and pos.X == iceTrip.startSpot.x, 'occupied center')
assert(stops == 2 and hp == 71 and S.fight == iceFight and S.rush.acc == 17 and S.rush.hits == 2)
pos, destination = at(2700, 0), at(2500, 0)
combat(1); combat(1)
assert(resets == 2, 'close combat interrupted')
iceTrip.arenaRow, destination = 'custom', at(1500, 0)
combat(1); combat(1)
assert(resets == 2, 'native radius applied in borrowed arena')
modules.arena.gateOnPath = function(_, x) return x > a.x + 2000 end
combat(1)
assert(resets == 3 and pos.X == a.x, 'closed gate bypassed')
modules.arena.gateOnPath = function() return false end
pos, scene = at(5500, 0), 'void'
combat(1)
scene, hp = 'clear', 0
combat(1)
hp, iceTrip.cut = 71, {}
combat(1)
iceTrip.cut, iceFight.row = nil, 'BP_Monster_QiShu_Huo'
combat(1)
assert(resets == 3, 'unsafe or unrelated correction')
print('PASS Hansui ring, gate, sustained retreat, dash, melee, occupied spawn, floor and combat state')

post()
do
  local clear = upvalue(tripTick, 'clearArena')
  local oldActors, oldKeep, oldGet = modules.find.actors, modules.find.keep, modules.find.get
  local registry, cast, removed = {}, {}, {}
  local function makeActor(id, cls, distance)
    local ai = { IsValid=valid, bAIStarted=true, StopAI=function(self) self.bAIStarted=false end,
      StartAI=function(self) self.bAIStarted=true end }
    local class = { GetAddress=function()return cls end, GetFName=function()return {ToString=function()return cls end} end }
    local o = { IsValid=valid, GetAddress=function()return id end, GetClass=function()return class end,
      GetFullName=function()return cls..' Test.'..id end,
      Vanish=function(self) self.vanished=(self.vanished or 0)+1 end,
      K2_GetActorLocation=function()return at(distance,0) end, Controller={GetComponentByClass=function()return ai end},
      ai=ai, bHidden=false, collision=true, CustomTimeDilation=0.75,
      SetActorHiddenInGame=function(self,v) self.bHidden=v end,
      GetActorEnableCollision=function(self)return self.collision end,
      SetActorEnableCollision=function(self,v)self.collision=v end }
    registry[id], cast[#cast+1] = o, o
    return o
  end
  modules.find.get = function(_,addr) return registry[addr] end
  modules.find.keep = function(o) return o.GetAddress and o:GetAddress() or oldKeep(o) end
  modules.find.actors = function() return cast end
  local arena = assert(loadfile('Scripts/arena.lua','t',env))()
  modules.arena.holdLengTu = arena.holdLengTu
  modules.arena.removeActor = function(actor) removed[actor]=true end
  local savedCrew = C.Crew[leng]
  a = arenas[leng]
  local tr = {row=leng,startRow=leng,arena=a,phase='fight',floorZ=a.z,idx=1}
  local summoner = makeActor(701, leng..'_C', 0)
  local story = makeActor(702, leng..'_C', 380)
  local puppet = makeActor(703, 'BP_Monster_Scavenger_LengTu_C', 4700)
  local distant = makeActor(704, leng..'_C', 10000)
  local sp = {IsValid=valid, SpawnedAI=summoner, GetAddress=function() return 705 end}
  registry[705] = sp
  summoner.GetAddress = function() return summoner end
  local fi = {row=leng, cls=leng..'_C', classPath='test.LengTu_C', bossAddr=summoner, spawnerAddr=sp, arena=a, startedAt=time-30}
  S.trip, S.fight, S.ours[summoner] = tr, fi, leng
  -- Existing installations can retain the old overly broad crew pattern.
  C.Crew[leng] = { '_LengTu_C$' }
  clear(tr)
  assert(story.bHidden and not story.collision and not story.ai.bAIStarted and story.CustomTimeDilation==0)
  assert(not summoner.bHidden and summoner.ai.bAIStarted and not puppet.bHidden and not removed[puppet])
  assert(not removed[story] and not distant.bHidden)
  C.Crew[leng] = savedCrew
  local late = makeActor(706, leng..'_C', 500)
  late.ai.bAIStarted,late.collision=false,false
  story.bHidden,story.ai.bAIStarted=false,true
  combat(0.3)
  assert(late.bHidden and story.bHidden and not story.ai.bAIStarted)
  assert(S.fight == fi and not summoner.bHidden and not puppet.bHidden and not distant.bHidden)
  do
    modules.arena.dismissHelper = arena.dismissHelper
    local function summon(name, owner)
      local tag = 'GameplayEvent.SelfSummon.LengTu.'..name
      hooks['/Script/SGameAI.SGameAIComponent:OnGameplayEventReceived'](
        {get=function()return {Pawn=owner or summoner} end},
        {get=function()return {EventTag={TagName={ToString=function()return tag end}}} end})
    end
    local function ally(id, name, x) return makeActor(id, 'BP_Monster_'..name..'_NPC_C', x or 4300) end
    local function leave(o)
      for i, actor in ipairs(cast) do if actor==o then table.remove(cast,i); return end end
    end
    tr.support=false
    summon('Scavenger')
    tr.support=true
    summon('Scavenger',story)
    assert(not fi.lengWave)
    summon('Scavenger')
    local peng=ally(707,'PengMeng_Axe')
    local spectator=ally(708,'EMei_Sword')
    tr.preChars={[708]=true}
    local far=ally(709,'HuaShan_Blue',15000)
    clear(tr)
    leave(puppet)
    summon('GuiChai')
    local lion=ally(710,'LionDancer_P2')
    clear(tr);clear(tr)
    assert(not lion.vanished, 'before puppets arrive')
    local one=makeActor(711,'BP_Monster_GuiChai_Red_LengTu_C',1800)
    local two=makeActor(712,'BP_Monster_GuiChai_Yellow_LengTu_C',2700)
    clear(tr)
    leave(one)
    summon('GuiChai')
    clear(tr);clear(tr)
    assert(not lion.vanished and not peng.vanished, 'one puppet is still alive')
    leave(two)
    clear(tr)
    local latePuppet=makeActor(713,'BP_Monster_GuiChai_Cyan_LengTu_C',1800)
    clear(tr)
    assert(not lion.vanished,'brief gap between puppets')
    leave(latePuppet)
    clear(tr);clear(tr)
    assert(lion.vanished==1 and not lion.ai.bAIStarted and not lion.collision)
    summon('YuBi')
    local red,blue=ally(714,'EMei_Sword'),ally(715,'HuaShan_Blue')
    local yu=makeActor(716,'BP_Monster_YuBi_LengTu_C',1000)
    clear(tr)
    summon('GuiChai')
    clear(tr)
    assert(not red.vanished and not blue.vanished)
    summon('FemaleDolls')
    local blizzard,li=ally(717,'FengXueDaoKe'),ally(718,'LeiDang')
    local gone=ally(719,'EMei_Sword')
    tr.cut={}
    clear(tr)
    assert(not red.vanished)
    tr.cut=nil
    clear(tr)
    assert(red.vanished==1 and blue.vanished==1 and not gone.vanished)
    leave(gone)
    summon('LeiDang')
    clear(tr)
    for _,o in ipairs({peng,blizzard,li,spectator,far,gone,one,two,yu,summoner,story}) do
      assert(not o.vanished and not removed[o], o:GetFullName())
    end
    assert(lion.vanished==1 and blue.vanished==1 and red.vanished==1)
    local attempt={row=leng,bossAddr=summoner}
    S.fight=attempt
    summon('Scavenger')
    assert(attempt.lengWave.index==1 and not next(attempt.lengWave.members))
    S.fight=fi
    modules.arena.dismissHelper=nil
    print('PASS Leng Tu helper exits, staggered waves, fallback, native departures, story actors and retry isolation')
  end
  arena.releaseFrozen()
  assert(not story.bHidden and story.ai.bAIStarted and story.collision and story.CustomTimeDilation==0.75)
  assert(not late.bHidden and not late.ai.bAIStarted and not late.collision)
  print('PASS Leng Tu story copy, late spawn, reactivation, summoner, puppets and restoration')

  -- Flame's disciples can cross the 40 m summon cutoff during the final dance.
  -- Use real removal so a hidden, collisionless survivor fails the test.
  post()
  local flame = 'BP_Monster_LionDancer'
  local dance = flame .. '_P2'
  a, cast, registry = arenas[flame], {}, {}
  modules.find.actors = function(cls) return cls == '/Script/ProjectPBZ.PBZCharacter' and cast or {} end
  modules.arena.removeActor = arena.removeActor
  local trip = {startRow=flame, row=dance, arena=a, phase='fight', engagedAt=time-100, wallR=7870, preChars={}}
  local master = { K2_GetActorLocation=function() return at(0,0) end }
  S.trip, S.fight = trip, {row=dance, cls=dance..'_C', startedAt=time-100, bossAddr=master}
  local disciples = {}
  for i, variant in ipairs({'HouHouHou','HaHaHa_Sword','HeiHeiHei_LingGu','HengHengHeng_FengChe','WuWuWu_Special','WaWaWa_Ice'}) do
    disciples[i] = makeActor(801+i, 'BP_Monster_DaTouWaWa_'..variant..'_C', 4500)
  end
  local bystander = makeActor(808, 'BP_Monster_DaTouWaWa_HouHouHou_C', 4500)
  trip.preChars[808] = true
  local stray = makeActor(809, 'BP_Monster_Dog_C', 4500)
  clear(trip)
  assert(bystander.bHidden and stray.bHidden)
  for _, o in ipairs(disciples) do
    assert(not o.bHidden and o.collision and o.ai.bAIStarted, o:GetFullName())
  end
  cast = {disciples[1]}
  clear(trip)
  assert(not cast[1].bHidden and cast[1].collision, 'last disciple must stay executable')
  upvalue(clear, 'sweepArena')(a, trip, true)
  assert(cast[1].bHidden and not cast[1].collision, 'retry must clear old disciples')
  trip.row, S.fight.row, S.fight.cls = flame, flame, flame..'_C'
  local outsider = makeActor(810, 'BP_Monster_DaTouWaWa_HouHouHou_C', 4500)
  clear(trip)
  assert(outsider.bHidden, 'phase one must still clear unrelated enemies')
  a = arenas[leng]
  modules.find.actors, modules.find.keep, modules.find.get = oldActors, oldKeep, oldGet
  modules.arena.holdLengTu, modules.arena.removeActor = nil, nil
end
print('PASS Final Dance disciples, last survivor, story enemies and retry cleanup')

post()
cat.byRow.BP_Monster_ZuoShang_P2 = { row = 'BP_Monster_ZuoShang_P2' }
modules.arena.closeFogDoors = function() return 0 end
local bellSpot = { X = 1000, Y = 2000, Z = 300 }
destination = bellSpot
local oldStatic = env.StaticFindObject
env.StaticFindObject = function(path)
  if path:find('GameplayStatics') or path:find('BP_AISpawner') or path:find('BP_StreamingActor') then return collision end
  return oldStatic(path)
end
function collision:BeginDeferredActorSpawnFromClass()
  return { IsValid = valid, K2_DestroyActor = noop, BeginAsyncSpawn = noop }
end
collision.FinishSpawningActor = noop
bosses.enemyClassRef = function(r) return r end
function collision:Conv_SoftClassReferenceToString(ref)
  return { ToString = function() return 'Test.' .. ref .. '_C' end }
end
local function tripStep(dt) time = time + dt; tripTick() end
do
  local originalFirst, originalStatic, previousLevel = modules.find.first, env.StaticFindObject, level
  local function text(v) return {ToString=function() return v end} end
  local active, switches = true, 0
  local manager = {RecentlyInteractedBellID=text('Bell_A'), SaveBellID=text('Bell_A'),
    IsBellActivated=function(_,name) return active and name=='Bell_A' end,
    GetLevelNameFromBellID=function() return text('PBZ_Xigu_WP') end}
  local dt = {IsValid=valid, ForEachRow=function(_,fn)
    fn('A',{BellID=text('Bell_A'), TeleportTransform={Translation=bellSpot,Rotation={X=0,Y=0,Z=0,W=1}}})
  end}
  local function class(name)
    return {IsValid=valid,GetFName=function() return text(name) end,GetAddress=function() return name end}
  end
  local current, adultClass = class('BP_Renewal_Hun_Young_C'), class('BP_Renewal_Hun_C')
  local roles = {SwitchRole=function(_, old, new)
    assert(old==pawn and new==adultClass)
    switches, current = switches+1, new
    return pawn
  end, SetCurrentPlayerClass=function(_,new) assert(new==adultClass) end}
  pawn.GetClass = function() return current end
  modules.find.first=function(n)
    if n=='BellManager' then return manager end
    if n=='EventPipelineManager' then return roles end
    return originalFirst(n)
  end
  env.StaticFindObject=function(path)
    if path:find('DT_BellData') then return dt end
    if path:find('BP_Renewal_Hun%.BP_Renewal_Hun_C') then return adultClass end
    return originalStatic(path)
  end
  level, time = 'PBZ_Xigu_WP', time+1
  held = {}; rescueKeys()
  held = {RightAlt=true,K=true,N=true}; rescueKeys(); rescueKeys()
  assert(switches==1 and not S.rescueWarning)
  held = {}; rescueKeys()
  held = {LeftAlt=true,K=true,N=true}; rescueKeys()
  assert(switches==1)
  held = {}; rescueKeys()
  destination, active = {X=50,Y=20,Z=30}, false
  held = {LeftAlt=true,K=true,L=true}; rescueKeys()
  assert(destination.X==50 and not S.landing)
  active, held = true, {}; rescueKeys()
  chooseRush(first)
  S.trip.phase = 'fight'
  S.fight = {row=S.trip.row, bossAddr=nil}
  held = {LeftAlt=true,K=true,L=true}; rescueKeys()
  assert(not S.rescueWarning and not S.trip and not S.fight and not S.rush and not veto)
  assert(destination.X==bellSpot.X and destination.Z==bellSpot.Z+95 and S.landing.held)
  S.landing, held = nil, {}
  rescueKeys()
  level='PBZ_Fujizhilin_WP'
  held = {RightAlt=true,K=true,L=true}; rescueKeys()
  assert(S.trip.phase=='return-fade')
  step(0.1); step(2.1); step(11)
  assert(level=='PBZ_Xigu_WP' and not S.trip and not S.rescueWarning)
  held, modules.find.first, env.StaticFindObject, level = {}, originalFirst, originalStatic, previousLevel
  pawn.GetClass = nil
  post()
  print('PASS role restoration, activation check, immediate rush exit and cross-region rescue')
end
do
  local oldRefill, oldStatic = S.refillMedicine, env.StaticFindObject
  local oldSpawn = collision.BeginDeferredActorSpawnFromClass
  local oldLevels = C.DifficultyLevels
  C.DifficultyLevels = {{id='story',hp=1,poise=1,dmg=1},{id='inferno',hp=12,poise=8,dmg=6}}
  S.refillMedicine = noop
  local wu = 'BP_Monster_WuLengShuang'
  local testRegion = {id='test',name='test',bosses={{row=wu,name='Wu'},{row=chief,name='Chief'}}}
  local function attributes()
    local values = {IsValid=valid}
    for name,value in pairs({Health_Max=40000,Health=40000,Health_Min=0,Attack=250,Shachi_Max=1000,Shachi=1000,ShachiAttack=200}) do
      values[name]={CurrentValue=value}
    end
    return values
  end
  local enemy, ready, writes = nil, false, 0
  function collision:BeginDeferredActorSpawnFromClass()
    return {IsValid=valid,K2_DestroyActor=noop,BeginAsyncSpawn=function(self,ref)
      enemy={IsValid=valid, GetAddress=function(obj) return obj end, AttributeSetBase=attributes(),
        GetClass=function() return {GetFName=function() return {ToString=function() return ref..'_C' end} end} end,
        K2_GetActorLocation=function() return {X=a.x,Y=a.y,Z=a.z} end}
      self.SpawnedAI=enemy
    end}
  end
  env.StaticFindObject=function(path)
    if ready then
      if path:find('Default__AttributeUtils') then
        return {IsValid=valid, ModifyCharacterAttributeValue=function(_,actor,attr,op,value)
          assert(actor==enemy and op==3)
          writes = writes+1
          actor.AttributeSetBase[attr].CurrentValue=value
        end}
      end
      local attr = path:match('GE_MA_(.-)_1_Override')
      if attr then return {IsValid=valid,Modifiers={ForEach=function(_,cb)
        cb(1,{get=function() return {Attribute=attr} end})
      end}} end
    end
    return oldStatic(path)
  end
  time, a, scene = time+2, arenas[wu], 'clear'
  bell.difficultyItem().fn()
  chooseRush(testRegion)
  local r = S.rush
  assert(r.difficulty.id=='inferno')
  S.trip.phase='fight'
  keys.F8()
  assert(S.fight and S.fight.row==wu and S.rush==r)
  combat(0.2)
  assert(enemy.AttributeSetBase.Health_Max.CurrentValue==40000 and not S.fight.scaled)
  ready=true
  combat(0.3)
  local att=enemy.AttributeSetBase
  assert(S.fight.scaled and att.Health_Max.CurrentValue==480000 and att.Health.CurrentValue==480000)
  assert(att.Shachi_Max.CurrentValue==8000 and att.Attack.CurrentValue==1500 and att.ShachiAttack.CurrentValue==1200)
  att.Health.CurrentValue=240000
  local count = writes
  combat(0.8)
  assert(writes==count and att.Health.CurrentValue==240000)
  enemy.AttributeSetBase=attributes()
  combat(0.8)
  assert(enemy.AttributeSetBase.Health_Max.CurrentValue==480000 and enemy.AttributeSetBase.Health.CurrentValue==240000)
  local sample = attributes()
  sample.Health_Max.CurrentValue=200000
  S.captureStory(wu,{AttributeSetBase=sample})
  assert(enemy.AttributeSetBase.Health_Max.CurrentValue==2400000)
  assert(enemy.AttributeSetBase.Health.CurrentValue==1200000)
  combat(0.8)
  assert(enemy.AttributeSetBase.Health.CurrentValue==1200000)
  S.fight=nil
  advance()
  assert(S.rush==r and r.i==2 and S.trip.startRow==chief and r.difficulty.id=='inferno')
  S.trip.phase='fight'
  keys.F8(); combat(0.2)
  assert(enemy.AttributeSetBase.Health_Max.CurrentValue==480000)
  post()
  bell.difficultyItem().fn()
  S.storyStats[wu]=nil
  S.refillMedicine, env.StaticFindObject, collision.BeginDeferredActorSpawnFromClass, C.DifficultyLevels = oldRefill, oldStatic, oldSpawn, oldLevels
  print('PASS F8 rush scaling with missing config, late resets, preserved damage and next boss')
end
for _, row in ipairs({young, adult}) do
  bell.onPick(row)
  assert(not S.trip and not arenas[row])
end
bell.onPick('BP_Monster_ChiLian')
assert(S.trip.arena.id == 'ChiLian_Seq034')
post()
bell.onPick('BP_Monster_ZuoShang_Ending')
assert(S.trip.arena.lvl == 'PBZ_Duanhun_WP' and S.trip.total == 2)
print('PASS prologue removed, Bai Chilian and finale')

post()
local outlaw = 'BP_Monster_JingYe'
local function array(values)
  function values:ForEach(fn)
    for i, value in ipairs(self) do fn(i, { get = function() return value end }) end
  end
  return values
end
local function tag(name) return { TagName = { ToString = function() return name end } } end
local function script(name)
  return { IsValid = valid, IsA = valid, GetClass = function()
    return { GetFName = function() return { ToString = function() return name end } end }
  end }
end
local template = script('TestRider_C')
local source = { IsValid = valid, SpawnerID = {ToString = function() return 'JingYe' end}, SpawnInfo = {
  DefaultGameplayTags = {GameplayTags = array({tag('AI.Riding'),tag('Quest.Horse'),tag('AI.Dismount')})},
  ExtraScripts = array({template, script('TestQuest_C')}), bAutoStartAI = true,
} }
local available, replay = false, nil
local originalActors = modules.find.actors
modules.find.actors = function(class, ctx)
  if available and class:find('BP_AISpawner') then return {source} end
  return originalActors(class, ctx)
end
env.StaticConstructObject = function(_, outer, _, _, _, _, _, original)
  assert(original == template and outer ~= source)
  return { IsValid = valid, owner = outer }
end
local findBeforeOutlaw = env.StaticFindObject
env.StaticFindObject = function(path)
  if path == '/Script/SGameAI.AIScript' then return collision end
  return findBeforeOutlaw(path)
end
function collision:BeginDeferredActorSpawnFromClass()
  return { IsValid = valid, K2_DestroyActor = noop, SpawnInfo = {
    DefaultGameplayTags = {GameplayTags = array({})}, ExtraScripts = array({}),
  }, BeginAsyncSpawn = function(self, ref)
    if ref == outlaw then replay = self end
  end }
end
level, a, scene = arenas[outlaw].lvl, arenas[outlaw], 'clear'
bell.onPick(outlaw)
tripStep(0.7); tripStep(0.6); tripStep(2)
assert(S.trip.waitOutlaw and not replay and not S.fight)
available = true
tripStep(1)
assert(replay and replay.SpawnInfo.bAutoStartAI == false and not replay.SpawnerID)
assert(#replay.SpawnInfo.ExtraScripts == 1 and replay.SpawnInfo.ExtraScripts[1].owner == replay)
local defaults = replay.SpawnInfo.DefaultGameplayTags.GameplayTags
assert(#defaults == 1 and defaults[1].TagName == 'AI.Riding')
assert(source.SpawnInfo.bAutoStartAI and source.SpawnInfo.ExtraScripts[1] == template)
local function stats(h)
  return { IsValid = valid, Health = {CurrentValue = h/2}, Health_Max = {CurrentValue = h}, Health_Min = {CurrentValue = 0},
    Shachi_Max = {CurrentValue = 300}, Attack = {CurrentValue = 200}, ShachiAttack = {CurrentValue = 100} }
end
local rider = { IsValid = valid, AttributeSetBase = stats(2000) }
rider.GetAddress = function() return rider end
local horse = { IsValid = valid, GetAddress = function() return 8 end }
rider.GetAttachParentActor = function() return horse end
assert(S.outlaw.linked(horse, rider) and not S.outlaw.linked(hansui, rider))
S.fight.bossAddr, S.fight.base = rider, S.statsOf(rider)
tripStep(1)
assert(S.trip.phase == 'fight' and rider.AttributeSetBase.Health.CurrentValue == 2000 and S.fight.hp0 == 2000)
local applied = 0
local originalWrite = S.writeStat
S.writeStat = function() applied = applied + 1 end
S.fight.dormant = false
rider.AttributeSetBase.Health.CurrentValue = 850
S.captureStory(outlaw, { AttributeSetBase = stats(0) })
S.captureStory(outlaw, { AttributeSetBase = stats(600) })
assert(not S.storyStats[outlaw])
S.captureStory(outlaw, { AttributeSetBase = stats(2200) })
assert(S.storyStats[outlaw].hp == 2200 and applied == 0 and rider.AttributeSetBase.Health.CurrentValue == 850)
S.writeStat = originalWrite
local firstSpawn = replay
S.refillMedicine = noop
available = false
keys.F8()
assert(replay ~= firstSpawn and replay.SpawnInfo.ExtraScripts[1].owner == replay)
assert(replay.SpawnInfo.ExtraScripts[1] ~= firstSpawn.SpawnInfo.ExtraScripts[1])
assert(replay.SpawnInfo.DefaultGameplayTags.GameplayTags[1].TagName == 'AI.Riding')
local replacement = { IsValid = valid, AttributeSetBase = stats(0),
  GetClass = function() return { GetFName = function() return { ToString = function() return outlaw .. '_C' end } end } end,
  K2_GetActorLocation = function() return { X = a.x, Y = a.y, Z = a.z + 95 } end }
replacement.GetAddress = function() return replacement end
replay.SpawnedAI = replacement
combat(0.1)
assert(S.fight.bossAddr == replacement and not S.fight.openingFilled and not S.fight.openingScaled)
replacement.AttributeSetBase = stats(2000)
combat(0.1)
assert(S.fight.openingFilled and S.fight.base.hp == 2000 and replacement.AttributeSetBase.Health.CurrentValue == 2000)
replacement.AttributeSetBase.Health.CurrentValue = 880
combat(0.1)
assert(replacement.AttributeSetBase.Health.CurrentValue == 880 and not S.fight.dormant)
post()
replay = nil
bell.onPick(outlaw)
tripStep(0.7); tripStep(0.6); tripStep(2)
assert(S.trip.waitOutlaw and not S.trip.outlawOpening and not replay)
tripStep(5.1)
assert(replay and not S.trip.waitOutlaw and S.fight.row == outlaw)
assert(#replay.SpawnInfo.ExtraScripts == 0 and #replay.SpawnInfo.DefaultGameplayTags.GameplayTags == 0)
print('PASS Jing Ye mounted setup, isolated retries, delayed HP, real damage, late stats and missing spawner')

-- An unattached horse can predate the replay pawn. Keep it even if it is
-- outside the ordinary summon radius, but still clear stray monsters.
post()
do
  local clear = upvalue(tripTick, 'clearArena')
  local removed = {}
  local function monster(name, addr)
    local cls = { GetAddress = function() return addr + 100 end, GetFName = function()
      return { ToString = function() return name end }
    end }
    return { GetAddress = function() return addr end, GetClass = function() return cls end,
      K2_GetActorLocation = function() return {X = a.x + 4500, Y = a.y, Z = a.z} end }
  end
  local mount = monster('BP_Monster_Horse_JingYe_C', 555)
  local spare = monster('BP_Monster_Horse_JingYe_C', 557)
  local dog = monster('BP_Monster_Dog_C', 556)
  local originalKeep, originalGet = modules.find.keep, modules.find.get
  local horses = {}
  for _, horse in ipairs({mount, spare}) do
    horses[horse:GetAddress()] = horse
    horse.IsValid = valid
    horse.bHidden, horse.collision = false, true
    function horse:GetActorEnableCollision() return self.collision end
    function horse:SetActorEnableCollision(on) self.collision = on end
    function horse:SetActorHiddenInGame(on) self.bHidden = on end
  end
  modules.find.keep = function(o) return o:GetAddress() end
  modules.find.get = function(cls, addr) return horses[addr] or originalGet(cls, addr) end
  local attached
  replacement.GetAttachParentActor = function() return attached end
  local oldRemove = modules.arena.removeActor
  modules.find.actors = function() return {mount, dog} end
  modules.arena.removeActor = function(o) removed[o] = true; return 'despawn' end
  S.fight = {row = outlaw, cls = outlaw .. '_C', bossAddr = replacement, startedAt = time - 30}
  local encounter = {arena = a, startRow = outlaw, preChars = {[555] = true, [556] = true}}
  clear(encounter)
  assert(removed[dog] and not removed[mount])
  -- Same position, spare first. Neither actor is disposable during setup.
  modules.find.actors = function() return {spare, mount} end
  clear(encounter)
  assert(not mount.bHidden and not spare.bHidden and not removed[spare])
  attached = mount
  clear(encounter)
  assert(not mount.bHidden and mount.collision and spare.bHidden and not spare.collision)
  modules.find.actors = function() return {mount, spare} end
  clear(encounter)
  assert(not mount.bHidden and spare.bHidden and not removed[spare])
  attached = nil
  clear(encounter)
  assert(not mount.bHidden and spare.bHidden)
  -- The game can reuse a different horse after an in-place retry.
  attached = spare
  mount.collision = false
  clear(encounter)
  assert(not spare.bHidden and spare.collision and mount.bHidden and not mount.collision)
  S.outlaw.restoreHorses(encounter)
  assert(not mount.bHidden and not mount.collision and not encounter.hiddenHorses)
  assert(not removed[mount] and not removed[spare])
  encounter.startRow = chief
  clear(encounter)
  assert(removed[mount])
  modules.find.keep, modules.find.get = originalKeep, originalGet
  modules.find.actors, modules.arena.removeActor = originalActors, oldRemove
end
print('PASS Jing Ye mount selection, idle horse removal, dismount, mount swap and collision restoration')

-- Exercise the actual result checks after Red joins. A bad sample must not
-- despawn both actors, promote Red early, or record a victory.
post()
do
  local sword, red = 'BP_Monster_HuaShan_JianOu', S.encounters.redRow
  local options = upvalue(upvalue(fightTick, 'checkFloor'), 'OPT')
  local oldHitless, oldAttrs, oldRemove = options.hitless, pawn.AttributeSetBase, modules.arena.removeActor
  local oldLock, oldTester = S.lockOn, S.tester
  local function attributes()
    return {IsValid=valid, Health={CurrentValue=700}, Health_Min={CurrentValue=1}, Health_Max={CurrentValue=1000}}
  end
  local function start()
    post()
    options.hitless, S.lockOn, S.tester = false, true, false
    pawn.AttributeSetBase = attributes()
    local tr = {row=sword, startRow=chief, support=true, phase='fight', idx=2, pawnAddr=1,
      arena=arenas[sword], clock={acc=33}, phaseStartAcc=30, hits=0}
    local function entry(row)
      local actor = {IsValid=valid, AttributeSetBase=attributes()}
      return {row=row, cls=row..'_C', bossAddr=actor, startedAt=time-3}
    end
    local leader, partner = entry(sword), entry(red)
    leader.mates = {partner}
    S.trip, S.fight = tr, leader
    return tr, leader, partner, pawn.AttributeSetBase
  end
  modules.arena.removeActor = function(actor) actor.removed = true end
  local tr, leader, partner, hp = start()
  combat(0.1)
  hp.Health_Min.CurrentValue = 700
  combat(0.1); combat(0.6); combat(1.4)
  assert(S.fight == leader and not tr.resultPrompt and not leader.bossAddr.removed and not partner.bossAddr.removed,
    'a raised minimum at 700 HP ended Seven-Stars')
  hp.Health_Min.CurrentValue, hp.Health.CurrentValue = 0.01, 0.01
  combat(0.1)
  pawn.AttributeSetBase = nil
  combat(0.6)
  pawn.AttributeSetBase = hp
  combat(0.1)
  assert(S.fight == leader, 'premature defeat')
  combat(0.5)
  assert(tr.phase == 'lost' and tr.resultPrompt and leader.bossAddr.removed and partner.bossAddr.removed)
  tr, leader, partner, hp = start()
  -- The mock ability component has no tag reader, as on a failed UE4SS read.
  leader.hadTags, partner.hadTags = true, true
  combat(0.1); combat(0.6); combat(1.4)
  assert(S.fight == leader and not leader.deadAt and not partner.down and not tr.resultPrompt,
    'missing combat tags ended Seven-Stars with both bosses alive')
  leader.diedEvent = true
  combat(0.1); combat(0.6)
  assert(S.fight == leader and leader.bossAddr == partner.bossAddr and not leader.deadAt, 'Red should fight on')
  leader.diedEvent = true
  combat(0.1); combat(0.4)
  assert(tr.phase == 'won' and tr.resultPrompt and not S.fight)
  tr, leader, partner, hp = start()
  partner.hadTags = true
  partner.bossAddr.AttributeSetBase.Health.CurrentValue = 0
  combat(0.1); combat(0.6)
  assert(partner.down and S.fight == leader and not tr.resultPrompt, 'Chief should fight on without Red')
  leader.diedEvent = true
  combat(0.1); combat(0.4)
  assert(tr.phase == 'won' and tr.resultPrompt and not S.fight)
  tr, leader, partner, hp = start()
  options.hitless = true
  combat(0.1)
  tr.impactDamage, hp.Health.CurrentValue = true, 600
  combat(0.1)
  assert(tr.phase == 'lost' and tr.hits == 1 and tr.resultPrompt)
  post()
  options.hitless, pawn.AttributeSetBase, modules.arena.removeActor = oldHitless, oldAttrs, oldRemove
  S.lockOn, S.tester = oldLock, oldTester
end
print('PASS Seven-Stars raised HP floor, missing tags, Red handoff, victory, defeat and Hitless')

post()
do
  local lose = upvalue(upvalue(fightTick, 'checkFloor'), 'loseFight')
  local oldShow, shown = modules.dialog.show, {}
  modules.dialog.show = function(_, _, title) shown[#shown + 1] = title; return {} end
  for _, outcome in ipairs({'Victory', 'Defeat', 'Hitless', 'Endless'}) do
    local tr = {row = chief, startRow = chief, phase = 'fight', hits = 0, clock = {acc = 1}}
    S.trip, S.rush, answer, shown = tr, nil, nil, {}
    if outcome == 'Endless' then S.rush = {endless = true, i = 2, acc = 1, diff = 'story'} end
    if outcome == 'Victory' then win() else lose(tr, outcome == 'Hitless' and 'hitless' or 'health floor') end
    tripStep(2.9)
    assert(#shown == 0 and tr.resultPrompt)
    tripStep(0.11)
    assert(#shown == 1 and not tr.resultPrompt)
    assert(shown[1] == (outcome == 'Endless' and 'Endless rush over' or outcome == 'Victory' and 'Victory' or 'Defeat'))
    tripStep(0.3)
    assert(#shown == 1)
    post()
  end
  modules.dialog.show = oldShow
end
print('PASS identical delayed victory, defeat, Hitless and endless result dialogs')

do
  local names = { 'YanQianSui', 'YouLong_Harpoon', 'DuYanBoss', 'QiShu_Du', 'HuaShan_RedTroop_BigBro',
    'GuiChai_Cyan_ShuangYue', 'FengXueDaoKe' }
  local function value(s) return {ToString = function() return s end} end
  local maps = { IsValid = valid, ForEachRow = function(_, visit)
    for i, id in ipairs({'LakeMain', 'LakeExtra'}) do
      visit(id, {MapID = value(id), MapName = {ValueCache = value('Meigu Lake')}, MapOrder = i})
    end
  end }
  local enemies = { IsValid = valid, ForEachRow = function(_, visit)
    for i, name in ipairs(names) do
      visit('BP_Monster_' .. name, {bIsBoss = true, OwnMapID = value(i == 7 and 'LakeExtra' or 'LakeMain'),
        EnemyName = {ValueCache = value(name)}, DisplayOrder = i % 7})
    end
  end }
  local build = assert(loadfile('Scripts/bosses.lua', 't', setmetatable({
    StaticFindObject = function(path) return path:find('DT_MapData') and maps or enemies end,
  }, {__index = env})))().build
  local result = build('en')
  local lake = result.regions[1]
  assert(#result.regions == 1 and lake.id == 'LakeMain' and #lake.bosses == 7)
  assert(lake.bosses[7] == result.byRow.BP_Monster_FengXueDaoKe and lake.bosses[7].map == lake.id)
  assert(#bell.bossEntries(lake) == 7)
  chooseRush(lake)
  assert(S.rush.id == lake.id and #S.rush.rows == 7 and S.rush.rows[7] == 'BP_Monster_FengXueDaoKe')
  post()
end
print('PASS one Meigu Lake roster and regional rush of seven bosses')

-- Mo Yuan's five appearances are independent fights. Exercise the menu and
-- All Bosses in both orders so the chapter cache cannot leak between them.
do
  local rows = {'BP_Monster_MoTian_LongZhu_01', 'BP_Monster_MoTian_LongZhu_03',
    'BP_Monster_MoTian_LongZhu_02', 'BP_Monster_MoTian_LongZhu_04', 'BP_Monster_MoTian'}
  local areas = {'Weeping Creek Valley', 'Crimson Forest', 'Meigu Lake', 'Meigu Lake Ice Land', 'Mirage Estate'}
  local chapters = {
    {'XiGu', 'BP_Monster_PengMeng_Axe', rows[1], rows[5]},
    {'FuJiZhiLin', 'BP_Monster_JingYe'},
    {'MeiGuHu', 'BP_Monster_YanQianSui', 'BP_Monster_FengXueDaoKe'},
    {'XiMeng', 'BP_Monster_LeiDang', 'BP_Monster_LeiDang_P2'},
    {'DuanHunYa', 'BP_Monster_LengTu', 'BP_Monster_ZuoShang_Ending', 'BP_Monster_ZuoShang_P2'},
    {'ZhuLinGuWu', young, adult},
  }
  local function value(s) return {ToString = function() return s end} end
  local maps = {IsValid = valid, ForEachRow = function(_, visit)
    for i, c in ipairs(chapters) do visit(c[1], {MapID=value(c[1]), MapOrder=i}) end
  end}
  local enemies = {IsValid = valid, ForEachRow = function(_, visit)
    for _, c in ipairs(chapters) do
      for i = 2, #c do
        visit(c[i], {bIsBoss=true, OwnMapID=value(c[1]), DisplayOrder=i,
          EnemyName={ValueCache=value(c[i] == rows[1] and 'The Gold-Masked One' or c[i])}})
      end
    end
  end, FindRow = function(_, row) return {EnemyClass=row, key=row} end}
  local function identity(_, x) return x end
  local k = {Conv_SoftClassPathToSoftClassRef=identity, MakeSoftClassPath=identity}
  local real = assert(loadfile('Scripts/bosses.lua', 't', setmetatable({
    StaticFindObject = function(path)
      if path:find('KismetSystemLibrary') then return k end
      return path:find('DT_MapData') and maps or enemies
    end,
  }, {__index = env})))()
  local previous = cat
  local queue = upvalue(bell.rushItem, 'rushRows')
  local expected = {chapters[1][2], rows[1], chapters[2][2], rows[2], chapters[3][2], rows[3],
    chapters[3][3], rows[4], chapters[4][2], rows[5], chapters[5][2], 'BP_Monster_ZuoShang_Ending'}
  for _, rushFirst in ipairs({false, true}) do
    post()
    cat = real.build('en')
    local group = cat.regions[#cat.regions]
    assert(group.name == 'Mo Yuan, The Bastion of Mo' and #group.bosses == 5)
    if rushFirst then assert(table.concat(queue()) == table.concat(expected)) end
    local menu = bell.bossEntries(group)
    for i, row in ipairs(rows) do
      assert(menu[i].start == row and menu[i].phases == 1 and menu[i].name:find(areas[i],1,true))
      assert(cat.byRow[row] == group.bosses[i])
      if i > 1 and i < 5 then
        assert(real.enemyClassRef(row) == '/PBZCombatAsset/ActorData/Mobs/067_MoTian/'..row..'.'..row..'_C')
        assert(real.codexRow(row).key == rows[1] and real.keepStoryActor(row))
        assert(real.maskedTrial(row) == i)
        assert(arenas[row].id == 'MoTian'..row:sub(-1) and arenas[row].cell == arenas[rows[1]].cell)
      end
    end
    assert(table.concat(queue(group)) == table.concat(rows))
    assert(#cat.regions == 6 and group == cat.regions[6] and not cat.byRow[young] and not cat.byRow[adult])
    for i = 1, #chapters - 1 do
      for _, e in ipairs(bell.bossEntries(cat.regions[i])) do assert(not e.start:find('MoTian')) end
    end
    assert(table.concat(queue()) == table.concat(expected))
  end
  local oldFirst = modules.find.first
  local flags = {['lz.龙柱.龙柱试炼完成2']=true}
  local manager = {IsValid=valid, HasTagWithOutSource=function(_, tag) return flags[tag.TagName] end}
  modules.find.first = function(name)
    if name == 'EventPipelineManager' then return manager end
    return oldFirst(name)
  end
  C.AllowUnmetBosses = false
  S.discAt, S.discSet = time, {['Test.'..rows[1]..'_C']=true}
  local group = cat.regions[#cat.regions]
  assert(table.concat(queue(group)) == table.concat(rows,'',1,2))
  flags['lz.龙柱.龙柱试炼开启3'] = true
  assert(table.concat(queue(group)) == table.concat(rows,'',1,3))
  S.discSet['Test.'..rows[5]..'_C'] = true
  assert(table.concat(queue(group)) == table.concat(rows))
  C.AllowUnmetBosses, modules.find.first, S.discSet, cat = true, oldFirst, nil, previous
  post()
end
print('PASS Mo Yuan menu, native classes, individual unlocks, chapter placement and separate five-fight rush')

do
  local firstRow, split = 'BP_Monster_YuCong_P1', 'BP_Monster_YuCong_Bing'
  local equipped = false
  S.blazingEdgeEquipped = function() return equipped end
  bell.onPick(firstRow)
  assert(choices[2].text:find('phase 3') and choices[2].text:find('Iron Fiend'))
  choices[2].fn()
  assert(S.trip.support and S.trip.total == 2 and not S.trip.arenaRow)
  assert(not S.guardians.requested(S.trip, {row = split}))
  post()
  equipped = true
  bell.onPick(firstRow)
  choices[1].fn()
  assert(S.trip.support == false and S.trip.total == 3)
  S.trip.idx = 3
  assert(not S.guardians.requested(S.trip, {row = split}))
  post()
  bell.onPick(firstRow)
  choices[2].fn()
  local tr = S.trip
  assert(tr.support and tr.total == 3)
  local checkpoint = {idx = 3, row = split}
  assert(S.yucongAttempt(checkpoint) == split)
  equipped = false
  assert(S.yucongAttempt(checkpoint) == 'BP_Monster_YuCong')
  equipped = true
  local function faction(name)
    return { IsValid = valid, name = name, GetCurrnetFaction = function(self) return tag(self.name) end,
      SetFaction = function(self, value) self.name = value.TagName end }
  end
  pawn.FactionComponent = faction('Player')
  local puppet = { FactionComponent = faction('Enemy') }
  local function mate(id)
    return {arena = arenas[id], bossAddr = {IsValid = valid}, row = id}
  end
  local fight = {row = split, mates = {mate('BP_Monster_YuCong_WuLi'),mate('BP_Monster_YuCong_HunDun')}}
  local joined, removed, spawnedAllies = 0, 0, {}
  local previousSpawn = collision.BeginDeferredActorSpawnFromClass
  function collision:BeginDeferredActorSpawnFromClass()
    return {IsValid = valid, SpawnInfo = {}, K2_DestroyActor = function(self) self.destroyed = true end,
      BeginAsyncSpawn = function(self, ref, transform)
        assert(self.SpawnInfo.bAutoStartAI == false and not self.ShouldSpawn)
        if ref == split then return end
        local ally = {IsValid = valid, FactionComponent = faction('Enemy'), row = ref, point = transform.Translation}
        local ai = { IsValid = valid, StopAI = noop, StartAI = function()
          assert(ally.FactionComponent.name == 'Player')
          joined = joined + 1
        end }
        ally.Controller = { GetComponentByClass = function() return ai end,
          K2_SetFocus = function(_, target) ally.focus = target end }
        self.SpawnedAI = ally
        spawnedAllies[#spawnedAllies + 1] = ally
      end}
  end
  local oldRemove = modules.arena.removeActor
  modules.arena.removeActor = function(o) removed = removed + 1; o.removed = true end
  S.fight, a, scene = fight, arenas[firstRow], 'clear'
  tr.phase, tr.idx = 'fight', 2
  tr.startSpot = { x = a.x + 1200, y = a.y, z = a.z, yaw = 180 }
  local function update() S.tickGuardians(tr, fight, pawn, puppet, time) end
  update()
  tr.idx, tr.cut = 3, {}
  update()
  assert(not fight.guardians)
  tr.cut = nil
  update(); update()
  assert(joined == 2 and #fight.mates == 2 and #spawnedAllies == 2)
  assert(spawnedAllies[1].row == 'BP_Monster_TieGui' and spawnedAllies[2].row == 'BP_Monster_Yuu')
  assert(spawnedAllies[1].point.Y ~= spawnedAllies[2].point.Y)
  for i, ally in ipairs(spawnedAllies) do
    assert(ally.focus == fight.mates[i].bossAddr and S.ours[ally] == ally.row)
  end
  fight.mates[2].diedEvent = true
  update(); update()
  assert(removed == 2 and not S.crew and not fight.guardians and fight.guardiansDone)
  for _, ally in ipairs(spawnedAllies) do assert(ally.removed and not S.ours[ally]) end
  assert(not S.guardians.friendly({}, pawn, puppet, false))
  assert(not S.guardians.friendly({}, pawn, puppet, true))
  local hostile = {BlueprintGetTeamAttitudeTowards = function() return 2 end}
  assert(not S.guardians.friendly(hostile, pawn, puppet, true))
  local function team(n)
    return { team = n, BlueprintGetGenericTeamId = function(self) return self.team end,
      BlueprintSetGenericTeamId = function(self, value) self.team = value end }
  end
  local friend = team(2)
  assert(S.guardians.friendly(friend, team(0), team(2), false) and friend.team == 0)
  local normal = '/Game/Mobs/Yuu/BP_Monster_Yuu.BP_Monster_Yuu_C'
  local function identity(_, value) return value end
  local k = { Conv_SoftClassReferenceToString = function() return {ToString = function() return normal end} end,
    MakeSoftClassPath = identity, Conv_SoftClassPathToSoftClassRef = identity,
    LoadClassAsset_Blocking = function(_, ref) if ref:find('_NPC%.') then return {IsValid = valid} end end }
  local ref, npc = S.guardians.classRef(k, normal, 'BP_Monster_Yuu')
  assert(npc and ref == '/Game/Mobs/Yuu/BP_Monster_Yuu_NPC.BP_Monster_Yuu_NPC_C')
  -- Retry the split from its checkpoint, then abandon with both helpers active.
  modules.arena.applyMirrorwoodWeather = valid
  S.fight, tr.phase, tr.lost, tr.defeatCheckpoint, answer = nil, 'lost', {}, checkpoint, 'yes'
  tripStep(0.1)
  assert(tr.phase == 'fight' and tr.idx == 3 and tr.support and S.fight.row == split)
  fight = S.fight
  fight.dormant, fight.mates = false, {mate('BP_Monster_YuCong_WuLi'),mate('BP_Monster_YuCong_HunDun')}
  update()
  assert(joined == 4 and #fight.guardians == 2)
  keys.F7()
  assert(not S.crew and spawnedAllies[3].removed and spawnedAllies[4].removed)
  modules.arena.removeActor = oldRemove
  collision.BeginDeferredActorSpawnFromClass = previousSpawn
  post()
  chooseRush(region('mirrorwood', {firstRow, 'BP_Monster_ChiLian'}))
  assert(S.trip.support and S.trip.total == 3)
  print('PASS Yu Cong ally choice, eligibility, checkpoints, friendly targeting, one pair, withdrawal and regional rush')
end

-- Exercise the actual cinematic sampling and trip handoff. Simulate the
-- engine retiring its doubles before the mod sees the end of playback.
post()
do
  local cut = assert(loadfile('Scripts/cutscene.lua', 't', env))()
  local begin = upvalue(fightTick, 'startCutscene')
  local playing, paused, frame, cast, angle, mode, teleports
  local settings, view, releasedAt, blend, cutAt, hiddenAtMove
  local followX, firstView, stopX, controlYaw, updates
  local nbClass = {}
  local oldClass = modules.find.class
  modules.find.class = function(path)
    if path == '/Script/NBCamera.NBCameraComponent' then return nbClass end
    return oldClass(path)
  end
  local follow = {
    IsValid = valid, IsA = function(_, cls) return cls == nbClass end,
    NotifyTeleported = function() followX = destination.X end,
  }
  function pawn:GetComponentByClass(cls)
    if cls == nbClass and mode ~= 'lateCamera' then return follow end
  end
  local camera = {IsValid = valid, GetAddress = function() return 70 end}
  local priorView = {IsValid = valid, GetAddress = function() return 71 end}
  function pawn:SetActorHiddenInGame(hidden) self.bHidden = hidden end
  function pc:GetViewTarget() return view end
  function pc:SetViewTargetWithBlend(target, duration)
    view, blend = target, duration
  end
  function pc:SetControlRotation(rot) controlYaw = rot.Yaw end
  function pc:ForceUpdateCameraView()
    if view == pawn and cutAt == destination.X and controlYaw == angle then
      updates = updates + 1
      firstView = firstView or followX
    end
  end
  pc.PlayerCameraManager = {
    GetCurrentActivateCameraComponent = function() if view == pawn then return follow end end,
    SetGameCameraCutThisFrame = function() cutAt = destination.X end,
  }
  local function qualified(n)
    return { Time = {FrameNumber = {Value = n}, SubFrame = 0}, Rate = {Numerator = 30, Denominator = 1} }
  end
  local sequence = {
    IsValid = valid,
    Play = function() view, playing = camera, true end,
    Stop = function()
      -- Sequencer may restore gameplay before the mod explicitly resets the view.
      stopX, controlYaw = followX, -100
      releasedAt, view, cast, playing, paused = destination.X, pawn, {}, false, false
    end,
    GetEndTime = function() return qualified(300) end,
    GetCurrentTime = function() return qualified(frame) end,
    IsPlaying = function() return playing end, IsPaused = function() return paused end,
    SetPlaybackPosition = function(_, position)
      assert(position.UpdateMethod == 0)
      frame = position.Frame.FrameNumber.Value + position.Frame.SubFrame
    end,
  }
  -- The blossom handoff follows the authored shots even with no subtitles.
  do
    local original = env.StaticFindObject
    local extensions = {IsValid = valid, GetStartFrameSeconds = function(_, s) return s.start end,
      GetEndFrameSeconds = function(_, s) return s.stop end, GetPlaybackStartSeconds = function() return 0 end}
    env.StaticFindObject = function() return extensions end
    local function shot(number, start, stop)
      return { IsValid = valid, start = start, stop = stop, SubSequence = { IsValid = valid,
        GetFullName = function() return 'LevelSequence /Game/Seqs022/cam' .. number .. '/Shot' end } }
    end
    local track = {IsValid=valid, GetClass=function() return {GetFName=function()
      return {ToString=function() return 'MovieSceneCinematicShotTrack' end} end} end,
      Sections=array({shot('03',2,5),shot('08',12,15),shot('11',18,21)})}
    local h = {path='/Game/Seqs022/Seqs/Seqs022.Seqs022',player=sequence,started=time}
    cut.buildSubtitles(h, {IsValid=valid, MovieScene={IsValid=valid, Tracks=array({track})}})
    assert(h.flowerStart == 12 and h.flowerEnd == 18)
    frame=405
    cut.tick(h)
    assert(h.flowerTime==13.5)
    env.StaticFindObject=original
    print('PASS Meng Hua cinematic shot boundaries and subtitle-independent playback timing')
  end
  modules.cutscene.tick, modules.cutscene.isPlaying = cut.tick, cut.isPlaying
  modules.cutscene.pendingToast = false
  modules.cutscene.play, modules.cutscene.cleanup = cut.play, cut.cleanup
  modules.cutscene.snapCamera = cut.snapCamera
  local factory = {IsValid = valid, CreateLevelSequencePlayer = function(_, _, _, opts, out)
    settings, out.OutActor = opts, {IsValid = valid, K2_DestroyActor = noop}
    return sequence
  end}
  local original = env.StaticFindObject
  env.StaticFindObject = function(path)
    if path == 'test' then return {IsValid = valid} end
    if path == '/Script/LevelSequence.Default__LevelSequencePlayer' then return factory end
    return original(path)
  end
  local function double(id, x, y, z)
    return { IsValid = valid, GetAddress = function() return id end,
      GetFullName = function() return id == 90 and 'old' or 'new' end,
      K2_GetActorLocation = function() return {X=x, Y=y, Z=z} end,
      K2_GetActorRotation = function() return {Yaw=170} end,
      Mesh = {IsValid = valid, IsVisible = valid} }
  end
  modules.find.actors = function(class) return class:find('BP_Seq_Hun') and cast or {} end
  -- Only the interactive ending may compensate for a slow clock carried
  -- across the kill or a completed prompt. Never change the world's speed.
  do
    local oldStatic, oldLoop = env.StaticFindObject, env.LoopInGameThreadWithDelay
    local scale, rate, input, writes, worldWrites
    local clock = {IsValid = valid, GetGlobalTimeDilation = function() return scale end,
      SetGlobalTimeDilation = function() worldWrites = true end}
    local section = {QTEData = {Type = 1}}
    local track = {IsValid = valid, Sections = array({section}), GetClass = function()
      return {GetFName = function() return {ToString = function() return 'QTETrack' end} end}
    end}
    local seq = {IsValid = valid, MovieScene = {Tracks = array({track})}}
    env.StaticFindObject = function(path)
      if path:find('Seqs024%-Goal') then return seq end
      if path:find('Default__GameplayStatics') then return clock end
      if path:find('MovieSceneSectionExtensions') then
        return {IsValid = valid, GetStartFrameSeconds = function() return 3 end,
          GetEndFrameSeconds = function() return 4 end}
      end
      return oldStatic(path)
    end
    env.LoopInGameThreadWithDelay = function(_, fn) input = fn end
    function sequence:GetPlayRate() return rate end
    function sequence:SetPlayRate(value) rate, writes = value, writes + 1 end
    local function start(dilation, info)
      cast, view, destination, frame, paused = {}, pawn, {X=0}, 0, false
      scale, rate, writes, input = dilation, 1, 0, nil
      return assert(cut.play(info or cut.byNumber('s024-Goal'), nil, pawn))
    end
    local function advance(h, seconds)
      for i = 1, math.floor(seconds * 10) do
        time = time + 0.1
        if not paused then frame = frame + 3 * scale * rate end
        cut.tick(h)
      end
    end
    local h = start(0.5)
    advance(h, 1.5)
    assert(rate == 2 and scale == 0.5 and writes == 1, 'inherited slowdown not compensated')
    scale = 1
    advance(h, 0.1)
    assert(rate == 1 and writes == 2, 'compensation survived combat slowdown')
    cut.cleanup(h)
    h = start(0.5)
    advance(h, 0.3)
    scale = 1
    advance(h, 1)
    assert(writes == 0, 'corrected a brief hit stop')
    cut.cleanup(h)
    h = start(0.5)
    paused = true
    advance(h, 1)
    assert(writes == 0 and paused, 'resumed a pause')
    cut.cleanup(h)
    h = start(0.5)
    frame = 12 -- the player has already accounted for the slower clock
    advance(h, 0.8)
    assert(writes == 0, 'accelerated real-time playback')
    cut.cleanup(h)
    h = start(0.5)
    advance(h, 1)
    rate, scale = 0.75, 1
    advance(h, 0.2)
    assert(rate == 0.75 and writes == 1, 'overwrote a new native rate')
    cut.cleanup(h)
    h = start(1)
    advance(h, 1.5)
    assert(writes == 0)
    frame, rate = 96, 0.25
    assert(not input() and h.qte)
    advance(h, 1.5)
    assert(rate == 0.25 and writes == 0, 'changed active prompt')
    held.LeftMouseButton = true
    assert(not input() and not h.qte and h.finaleIndex == 2)
    held.LeftMouseButton = nil
    advance(h, 1.5)
    assert(rate == 1 and writes == 1, 'slow prompt rate survived success')
    scale = 0.5
    advance(h, 2)
    assert(writes == 1, 'changed a later cinematic time effect')
    cut.cleanup(h)
    h = start(0.5)
    cut.skip(h)
    advance(h, 0.1)
    assert(h.skipped and writes == 0)
    cut.cleanup(h)
    h = start(0.5, {path='test', ending=true})
    advance(h, 1.5)
    assert(writes == 0 and not worldWrites, 'changed another ending or the game clock')
    cut.cleanup(h)
    env.StaticFindObject, env.LoopInGameThreadWithDelay = oldStatic, oldLoop
    print('PASS Zuo Shang finale speed, prompt handoff, skip and other endings')
  end
  modules.arena.gateOnPath = function(_, x) return mode == 'gate' and x == a.x + 800 end
  local lineTrace = collision.LineTraceSingleByProfile
  function collision:LineTraceSingleByProfile(p, from, to, ...)
    if mode == 'ledge' and from.X > a.x + 810 and from.X == to.X then return false end
    return lineTrace(self, p, from, to, ...)
  end
  function collision:CapsuleTraceSingleByProfile(_, _, _, _, _, _, _, ignore)
    if mode == 'exception' then error('trace unavailable') end
    if cast[2] and ignore[1] ~= cast[2] then return true end
    return mode == 'occupied'
  end
  function collision:PBZActorTeleportTo(_, location, rotation)
    teleports = teleports + 1
    hiddenAtMove = pawn.bHidden
    if mode == 'refused' and location.X == a.x + 800 then return false end
    destination, angle = location, rotation.Yaw
    return true
  end
  local function prepare(idx, kind)
    a, mode, frame, playing = arenas.BP_Monster_HookMan, kind, 30, true
    scene = (kind == 'wall' or kind == 'void' or kind == 'water') and kind or 'clear'
    destination = {X = a.x - 950, Y = a.y, Z = a.z + 95}
    followX, firstView, stopX, updates = destination.X, nil, nil, 0
    local row = idx == 3 and 'BP_Monster_Yuu' or idx == 2 and 'BP_Monster_HookMan_P2' or 'BP_Monster_HookMan'
    local tr = { row = row, startRow = 'BP_Monster_HookMan', arena = a, phase = 'fight', idx = idx,
      wallC = { x = a.x, y = a.y }, wallR = 5000, floorZ = a.z, isoAt = time,
      startSpot = {x = a.x - 1200, y = a.y, z = a.z}, cutInfo = {path = 'test', ending = kind == 'ending'} }
    local b = {IsValid = valid, GetAddress = function() return 2 end,
      K2_GetActorLocation = function() return {X = a.x,Y = a.y,Z = a.z + 100} end}
    S.trip, S.fight = tr, {row = row, arena = a, bossAddr = b}
    if kind == 'custom' then tr.arenaRow = 'BP_Monster_HookMan' end
    settings, view, releasedAt, blend, cutAt, paused = nil, pawn, nil, nil, nil, false
    if idx == 2 then view = priorView end
    cast = {double(90,0,0,0)}
    begin(tr, S.fight, b, pawn)
    assert(tr.cut and view == camera)
    assert(settings.bPauseAtEnd == (kind ~= 'disabled' and kind ~= 'custom' and kind ~= 'ending'))
    tr.cut.started = time - 2
    teleports = 0
    cast[2] = double(91, a.x+800,a.y,a.z)
    return tr
  end
  for idx = 1, 3 do
    for _, skip in ipairs({false, true}) do
      local tr = prepare(idx)
      tripStep(0.2)
      assert(not tr.cut.exitPose and teleports == 0)
      if skip then
        cut.skip(tr.cut)
        assert(tr.cut.skipPending and frame > 299)
      else
        frame = 296
        tripStep(0.2)
      end
      assert(tr.cut.exitPose and teleports == 0)
      if skip then cast = {} end
      playing, paused, frame = false, true, 299
      tripStep(0.2)
      assert(not tr.cut and teleports == 1 and destination.X == a.x + 800 and destination.Z == a.z + 95)
      assert(releasedAt == destination.X and cutAt == releasedAt and view == pawn and blend == 0)
      assert(stopX == destination.X and firstView == destination.X and updates == 1)
      assert(hiddenAtMove and not pawn.bHidden)
      assert(angle == 170 and tr.postCut.x == a.x + 800 and tr.startSpot.x == a.x - 1200)
      destination.X = a.x - 2500
      followX = destination.X
      tripStep(0.3)
      assert(destination.X == a.x + 800 and teleports == 2)
      assert(updates == 2 and followX == destination.X)
    end
  end
  local held = prepare(1)
  playing, paused, frame = false, true, 150
  tripStep(0.2)
  assert(held.cut and view == camera and teleports == 0)
  frame, held.cut.qte = 299, {addr = 44}
  assert(cut.isPlaying(held.cut))
  held.cut.qte = nil
  -- The last pose changes within the 100 ms character scan interval.
  cast[2] = double(93, a.x+710, a.y, a.z)
  tripStep(0.02)
  assert(not held.cut and releasedAt == a.x + 710 and cutAt == releasedAt and teleports == 1)
  print('PASS final shot held through placement, early pauses and QTE preserved, direct camera cut to Soul')
  local late = prepare(2, 'lateCamera')
  frame, playing, paused = 299, false, true
  tripStep(0.2)
  assert(not late.cut and stopX ~= destination.X and firstView == destination.X and updates == 1)
  print('PASS follow camera history reset before release or on late activation, cached view refreshed')
  local tr = prepare(2)
  local mesh = cast[2].Mesh
  mesh.DoesSocketExist = valid
  mesh.GetSocketLocation = function() return { X = a.x + 670, Y = a.y, Z = a.z } end
  mesh.GetSocketRotation = function() return {Yaw=75} end
  mesh.K2_GetComponentRotation = function() return {Yaw=80} end
  frame, playing = 299, false
  tripStep(0.2)
  assert(destination.X == a.x+670 and angle == 165)
  local high = prepare(2)
  pawn.CapsuleComponent = { GetScaledCapsuleRadius = function() return 44 end,
    GetScaledCapsuleHalfHeight = function() return 102 end }
  -- Lei Dang plays his transition before spawning the next boss.
  S.fight, high.nextRow, high.nextAt = nil, 'BP_Monster_LeiDang_P2', time + 10
  frame, playing = 299, false
  tripStep(0.2)
  assert(destination.X == a.x + 800 and destination.Z == a.z + 106)
  destination.X = a.x - 2500
  tripStep(0.3)
  assert(destination.X == a.x + 800 and destination.Z == a.z + 106)
  pawn.CapsuleComponent = nil
  for _, kind in ipairs({'disabled','custom','ending','ambiguous','hidden','far','wrongFloor','close','void','water',
      'gate','wall','occupied','ledge','exception','refused','stale','missingAfterSkip'}) do
    C.MatchCutscenePosition = kind ~= 'disabled'
    local attempt = prepare(2, kind)
    if kind == 'hidden' then cast[2].bHidden = true end
    if kind == 'ambiguous' then cast[3] = double(92,a.x+900,a.y,a.z) end
    if kind == 'far' then cast[2] = double(92,a.x+2000000,a.y,a.z) end
    if kind == 'wrongFloor' then cast[2] = double(92,a.x+800,a.y,a.z+10000) end
    if kind == 'close' then cast[2] = double(92,a.x+50,a.y,a.z) end
    frame = 297
    tripStep(0.2)
    cast, playing = {}, false
    if kind == 'missingAfterSkip' then cut.skip(attempt.cut) end
    tripStep(kind == 'stale' and 1.5 or 0.2)
    local expected = a.x - 950
    assert(not attempt.cut and destination.X == expected and attempt.postCut.x == expected, kind)
    if kind == 'disabled' or kind == 'custom' or kind == 'ending' then
      assert(not cutAt and updates == 0, kind)
    else
      assert(cutAt == expected and firstView == expected and updates == 1, kind)
    end
  end
  modules.find.class = oldClass
  print('PASS watched and skipped introductions and phases 2/3, root position, recovery, disabled option and safe fallbacks')
end
