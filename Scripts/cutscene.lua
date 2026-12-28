-- Plays the game's standalone cinematics with their authored actors and camera tracks.
local M = {}

local Find = require('find')
local Summit = require('summit')
local current -- handle of the cutscene being played
local function valid(o) return o ~= nil and o:IsValid() end
-- The sequence player / actor and our widgets are found again by their remembered path: this runs
-- every tick of a cutscene (4.0.0 searched the whole game for each of them, and cutscenes stuttered).
local live = Find.get

M.controller = nil -- set by main
local function localController()
  if M.controller then return M.controller() end
  for _, x in ipairs(FindAllOf('BP_PlayerController_C') or {}) do
    local ok, lp = pcall(function() return x.Player end)
    if ok and valid(lp) then return x end
  end
end

local K
local function lib()
  if not valid(K) then K = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary') end
  return K
end

local function loadAsset(path)
  local s = StaticFindObject(path)
  if valid(s) then return s end
  local ok, r = pcall(function() return lib():LoadAsset_Blocking(lib():Conv_SoftObjPathToSoftObjRef(lib():MakeSoftObjectPath(path))) end)
  if ok and valid(r) then return r end
  return nil
end

local function loadClass(path)
  local c = StaticFindObject(path)
  if valid(c) then return c end
  pcall(function() c = lib():LoadClassAsset_Blocking(lib():Conv_SoftClassPathToSoftClassRef(lib():MakeSoftClassPath(path))) end)
  if valid(c) then return c end
end

local function tagCount(seq, tag)
  local n = 0
  pcall(function() local r = seq:FindBindingsByTag(FName(tag)); n = #r end)
  return n
end

-- spawnerId: the spawner ID from arenas.lua (e.g. "HookManP2_Seq023"). Returns { path, tag } or nil.
-- A few sequences live in a "Seqs<num>" folder (the Aberrant Three-faced Puppet: YuCong_Seqs027;
-- Seq027 is Hua Qianxiao's intro).
local GEN = '/Game/PBZContent/Sequencer/GenerateSequencer/'
-- Sequences that cannot play outside the story: Yubi's Seq081-2-1 (a story-branch variant) crashed
-- the game itself (PBZ.exe access violation) as it started.
local BLOCKED = { ['Seq081-2-1'] = true }
-- The story plays the combined transformation, including the lighting setup in Seq150.
local FINAL_TRANSITION = GEN .. 'Seq150-Seq152/Seq150-Seq152.Seq150-Seq152'
local WEATHER_UTILS = '/Weather/OurWeather/Blueprints/BPF_WeatherUtilities'
function M.find(spawnerId, previousId)
  if not spawnerId then return nil end
  if spawnerId == 'ZuoShangLongTi_Seq152' then
    if loadAsset(FINAL_TRANSITION) then return { path = FINAL_TRANSITION, tag = spawnerId, finalBattle = true } end
    return nil
  end
  if spawnerId == 'YuCong_P3_1' and previousId == 'YuCong_Seqs028' then
    -- The story plays this transformation just before the three Yucong join.
    return M.byNumber('s030', false)
  end
  local num = spawnerId:match('[Ss]eqs?(%d%d%d)')
  if not num then return nil end
  local plural = spawnerId:match('[Ss]eqs%d%d%d') ~= nil
  local candidates = {}
  local function add(folder, name)
    local base = GEN .. folder .. '/'
    candidates[#candidates + 1] = base .. 'Seqs/' .. name .. '.' .. name
    candidates[#candidates + 1] = base .. name .. '.' .. name
  end
  local suffix = spawnerId:match('[Ss]eqs?%d%d%d([%w%-%+]*)$')
  if suffix and suffix ~= '' then
    -- most suffixed sequences have a folder of their own, suffix kept as is (Mu Xiaokui's
    -- Seq046new and Seq046-1, the Golden Mask Man's Seq018-Mask...): 4.1 only looked in Seq<num>
    local raw = num .. suffix
    if plural then add('Seqs' .. raw, 'Seqs' .. raw) end
    add('Seq' .. raw, 'Seq' .. raw)
    local n2 = num .. suffix:gsub('^%-', '_')
    if plural then add('Seqs' .. num, 'Seqs' .. n2) end
    add('Seq' .. num, 'Seq' .. n2)
  end
  if plural then add('Seqs' .. num, 'Seqs' .. num) end
  add('Seq' .. num, 'Seq' .. num)
  local mountain = spawnerId == 'MBoss02_Seq094' and previousId == 'MBoss_Seq093'
  for _, path in ipairs(candidates) do
    local name = path:match('([^%.]+)$')
    if BLOCKED[name] then return nil end
    local seq = loadAsset(path)
    -- A standalone transformation using cinematic doubles can lack a live binding.
    if seq and ((mountain and name == 'Seq094') or tagCount(seq, spawnerId) > 0 or tagCount(seq, 'NoBind_' .. spawnerId) > 0) then
      return { path = path, tag = spawnerId }
    end
  end
  if mountain then
    -- A renamed scene loaded with the mountain must explicitly bind this phase.
    -- Never substitute the neighboring intro or victory sequence.
    for _, seq in ipairs(FindAllOf('LevelSequence') or {}) do
      local path = Find.pathOf(seq)
      local name = path and path:match('%.([^%.:]+)$')
      if name and not BLOCKED[name] and path:sub(1, #GEN) == GEN and name:match('^Seq')
        and not name:match('^Seq093') and not name:match('^Seq095')
        and (tagCount(seq, spawnerId) > 0 or tagCount(seq, 'NoBind_' .. spawnerId) > 0) then
        return { path = path, tag = spawnerId }
      end
    end
  end
  return nil
end

-- "ReUse" cutscenes (tag SeqRootReUse) are authored around the world origin and played by the
-- story at a root it places; outside the story they played in an empty grey void 2 km away
-- (Mó Yuan). Their root here: fitted so the doubles end where the fight starts (the boss on its
-- spawn point, you in front of it). Per sequence: extra yaw over the arena's, and the boss
-- double's end spot in the sequence's own coordinates.
local REUSE = {
  Seq018 = { yaw = 103.9, bx = -120, by = 450 }, -- Mó Yuan
  ['Seq018-Mask'] = { yaw = 103.9, bx = -120, by = 450 }, -- the Golden Mask Man (same scene, same bastion)
}
function M.setOrigin(info, a, floorZ)
  if not (info and a and info.path) then return end
  local r = REUSE[info.path:match('([^%.]+)$') or '']
  if not r then return end
  local ry = math.rad((a.yaw or 0) + r.yaw)
  info.origin = { x = a.x - (r.bx * math.cos(ry) - r.by * math.sin(ry)), y = a.y - (r.bx * math.sin(ry) + r.by * math.cos(ry)),
    z = floorZ or a.z, yaw = (a.yaw or 0) + r.yaw }
end

-- Identify the summit scene by its cinematic doubles, including nested shots.
-- Reading the cast does not start a story node or change any quest flags.
local function summitCast(seq)
  local se = StaticFindObject('/Script/SequencerScripting.Default__MovieSceneSequenceExtensions')
  local be = StaticFindObject('/Script/SequencerScripting.Default__MovieSceneBindingExtensions')
  local seen, meng, zuo = {}, false, false
  local function note(name)
    if type(name) ~= 'string' then name = name:ToString() end
    name = name:lower():gsub('[%s_%-]', '')
    meng = meng or name:find('menghua', 1, true) ~= nil or name:find('梦华', 1, true) ~= nil
    zuo = zuo or name:find('zuoshang', 1, true) ~= nil or name:find('左殇', 1, true) ~= nil
  end
  local function walk(s, depth)
    if depth > 6 or not valid(s) or seen[s:GetAddress()] or (meng and zuo) then return end
    seen[s:GetAddress()] = true
    local function inspect(binding)
      pcall(function() note(be:GetName(binding)) end)
      pcall(function() note(be:GetObjectTemplate(binding):GetFullName()) end)
    end
    pcall(function()
      local cast = se:GetSpawnables(s)
      if type(cast) == 'table' and not cast.ForEach then
        for _, binding in ipairs(cast) do inspect(binding) end
      else
        cast:ForEach(function(_, ref) inspect(ref:get()) end)
      end
    end)
    if not (meng and zuo) then
      pcall(function() s.MovieScene.Bindings:ForEach(function(_, ref) note(ref:get().BindingName) end) end)
    end
    pcall(function()
      s.MovieScene.Tracks:ForEach(function(_, ref)
        local track = ref:get()
        local kind = track:GetClass():GetFName():ToString()
        if kind:find('SubTrack', 1, true) or kind:find('CinematicShotTrack', 1, true) then
          track.Sections:ForEach(function(_, section) walk(section:get().SubSequence, depth + 1) end)
        end
      end)
    end)
  end
  walk(seq, 0)
  return meng, zuo
end

local function zuoShangScene(primary)
  local fallback
  for _, num in ipairs({ primary, 's023', '148+' }) do
    local info = M.byNumber(num)
    if info then
      if num == primary then fallback = info end
      local ok, meng, zuo = pcall(summitCast, loadAsset(info.path))
      if ok and meng and zuo then
        print('[BossReplay] Meng Hua and Zuo Shang found in ' .. info.path .. '\n')
        return info
      end
    end
  end
  print('[BossReplay] Summit cast unconfirmed, using ' .. (fallback and fallback.path or 'no ending') .. '\n')
  return fallback
end

-- Seq148 is Meng Hua's own post-fight scene. The cast check selects the
-- subsequent branch, so it must not replace the scene of her rising.
function M.mengHuaEnding(primary)
  local rise = M.byNumber('148')
  local finish = zuoShangScene(primary)
  if not rise then return finish end
  if finish and finish.path ~= rise.path then rise.nextEnding = finish end
  return rise
end

-- Most sequences have a Seqs subfolder. Combined sequences can sit directly in their folder.
function M.byNumber(num, ending)
  local name = 'Seq' .. num
  if BLOCKED[name] then return nil end
  local asset = name .. '.' .. name
  for _, folder in ipairs({ name .. '/Seqs/', name .. '/' }) do
    local path = GEN .. folder .. asset
    if loadAsset(path) then return { path = path, ending = ending ~= false, finale = name == 'Seqs024-Goal' } end
  end
end

----------------------------------------------------------------------------- characters
-- Soul's cinematic doubles (BP_Seq_Hun) come with empty head / hair band / scarf / hat slots: the
-- game fills them from what you wear. They are dressed from your character as each shot spawns
-- them (4.2: before, a "transparent" Soul with only hair and waist stood in the scene).
local SOUL_DOUBLE = '/HuaShira/Animation/Seqs/ActorForSeqs/BP_Seq_Hun.BP_Seq_Hun_C'
local PARTS = { 'Mesh', 'meshhead', 'meshBand', 'meshScarf', 'meshBrowLashCard', 'Hun_Hat', 'Hun_Hat01' }
local function copyPart(src, dst)
  if not (valid(src) and valid(dst)) then return end
  local m; pcall(function() m = src.SkeletalMeshAsset end)
  if not valid(m) then pcall(function() m = src.SkeletalMesh end) end
  if valid(m) then
    if not pcall(function() dst:SetSkeletalMeshAsset(m) end) then pcall(function() dst:SetSkeletalMesh(m, false) end) end
  end
  pcall(function() local n = src:GetNumMaterials(); for i = 0, n - 1 do dst:SetMaterial(i, src:GetMaterial(i)) end end)
end
local function dressDoubles(h, pawn, doubles)
  -- (no memory of which doubles were dressed: a shot can respawn its double under the same name
  -- and address, bare again (Flame's cutscenes). Any double whose head slot is empty gets dressed.)
  for _, d in ipairs(doubles) do
    pcall(function()
      if not valid(d) or h.priorDoubles[d:GetAddress()] == d:GetFullName() then return end
      local head = d.meshhead
      if not valid(head) then return end -- (seen the frame it spawns: parts not there yet)
      -- (every part that is not the one you wear: an empty slot, or the default look when a
      -- character mod changed yours; 4.2.0 only filled empty slots and showed the default Soul)
      local changed = false
      for _, n in ipairs(PARTS) do
        pcall(function()
          local src, dst = pawn[n], d[n]
          if not (valid(src) and valid(dst)) then return end
          local function meshOf(c)
            local m; pcall(function() m = c.SkeletalMeshAsset end)
            if not valid(m) then pcall(function() m = c.SkeletalMesh end) end
            return valid(m) and m:GetAddress() or 0
          end
          local function mat0(c) local m; pcall(function() m = c:GetMaterial(0) end); return valid(m) and m:GetAddress() or 0 end
          local sourceMesh, doubleMesh = meshOf(src), meshOf(dst)
          if sourceMesh ~= doubleMesh or mat0(src) ~= mat0(dst) then
            copyPart(src, dst)
            if doubleMesh == 0 and sourceMesh ~= 0 then dst:SetVisibility(src:IsVisible(), false) end
            changed = true
          end
        end)
      end
      if changed then h.nDressed = (h.nDressed or 0) + 1 end
    end)
  end
end

local function remainingTime(h, player)
  local function seconds(q)
    return (q.Time.FrameNumber.Value + (q.Time.SubFrame or 0)) * q.Rate.Denominator / q.Rate.Numerator
  end
  h.exitEnd = h.exitEnd or seconds(player:GetEndTime())
  local q = player:GetCurrentTime()
  return h.exitEnd - seconds(q), q.Rate.Denominator / q.Rate.Numerator
end

-- Capture the pose while the shot is still alive. Sequencer can destroy
-- the double before the next game tick, and a skip can replace it entirely.
local function sampleExit(h, pawn, doubles)
  local player = live('LevelSequencePlayer', h.player)
  if not player then return end
  local left = remainingTime(h, player)
  if not (left >= -0.05 and left <= 0.6) then return end
  pawn = pawn or live(nil, h.pawn)
  if not pawn then return end
  local actor
  for _, d in ipairs(doubles or Find.actors(SOUL_DOUBLE, pawn)) do
    if valid(d) and h.priorDoubles[d:GetAddress()] ~= d:GetFullName() and not d.bHidden
      and valid(d.Mesh) and d.Mesh:IsVisible() then
      if actor then h.exitPose = nil; return end -- overlapping shots
      actor = d
    end
  end
  if not actor then return end -- retain the last visible sample during a fade
  local pos = actor:K2_GetActorLocation()
  local pose = { x = pos.X, y = pos.Y, z = pos.Z, at = os.clock(), double = Find.keep(actor) }
  pcall(function() pose.yaw = actor:K2_GetActorRotation().Yaw end)
  -- Some shots animate the skeleton away from its stationary actor pivot.
  -- The socket is already in world space, including any sequence origin.
  pcall(function()
    local mesh, root = actor.Mesh, FName('root')
    if not mesh:DoesSocketExist(root) then return end
    local v = mesh:GetSocketLocation(root)
    pose.x, pose.y, pose.z = v.X, v.Y, v.Z
    pose.yaw = pose.yaw + mesh:GetSocketRotation(root).Yaw - mesh:K2_GetComponentRotation().Yaw
  end)
  h.exitPose = pose
end

local function captureExit(h, pawn, doubles)
  if not h.trackExit or h.cleaned or M.bindLive then return end
  local ok, err = pcall(sampleExit, h, pawn, doubles)
  if not ok then
    h.exitPose = nil
    h.exitError = tostring(err)
  end
end

-- Your character and the live boss stay out of the picture while their doubles play (with what
-- is attached to them: weapons on the back, the boss's weapons), and come back afterwards.
local function hideActor(h, a, isBoss)
  if not valid(a) then return end
  local list = { a }
  local out = {}
  pcall(function() a:GetAttachedActors(out, true, true) end)
  for _, e in ipairs(out) do pcall(function() local x = e:get(); if valid(x) then list[#list + 1] = x end end) end
  for _, x in ipairs(list) do
    local addr = x:GetAddress()
    local hidden = false; pcall(function() hidden = x.bHidden end)
    if not hidden then
      pcall(function() x:SetActorHiddenInGame(true) end)
      h.hidden = h.hidden or {}
      if not h.hidden[addr] then h.hidden[addr] = { addr = Find.keep(x), boss = isBoss == true } end
    end
  end
end
local function showHidden(h)
  for _, e in pairs(h.hidden or {}) do
    if not (e.boss and h.keepBossHidden) then
      local x = Find.get(nil, e.addr)
      if x then pcall(function() x:SetActorHiddenInGame(false) end) end
    end
  end
  h.hidden = nil
end

local LSA = '/Script/LevelSequence.LevelSequenceActor'
local function sequenceActor(out, player, pawn)
  local ok, owner = pcall(function()
    if valid(out.OutActor) then return out.OutActor end
    local outer = player:GetOuter()
    local cls = Find.class(LSA)
    if valid(outer) and cls and outer:IsA(cls) then return outer end
  end)
  if ok and owner then return owner end
  for _, actor in ipairs(Find.actors(LSA, pawn)) do
    local ok, sequencePlayer = pcall(function() return actor:GetSequencePlayer() end)
    if ok and valid(sequencePlayer) and sequencePlayer:GetAddress() == player:GetAddress() then return actor end
  end
end

-- A finishing blow or interactive shot can hand the finale a slowed clock.
-- Only consider slowdowns already present at that handoff. Later time changes
-- belong to the cinematic, and the replay must never change world time.
local function worldSpeed(h)
  local gs = StaticFindObject('/Script/Engine.Default__GameplayStatics')
  local pawn = live(nil, h.pawn)
  if valid(gs) and pawn then return gs:GetGlobalTimeDilation(pawn) end
end

local function sampleFinaleSpeed(h, p)
  h.speedSample = nil
  local rate, scale = p:GetPlayRate(), worldSpeed(h) or 1
  local left = remainingTime(h, p)
  if not h.qteDoneAt then
    print(string.format('[BossReplay] Soulrend finale: %.1fs remaining at start (world %.3f, player %.3f)\n',
      left, scale, rate))
  end
  if rate > 0 and rate <= 1 and scale > 0 and scale <= 1 then
    h.speedSample = { rate = rate, scale = scale, at = os.clock(), left = left }
  end
end

local function checkFinaleSpeed(h)
  local p = live('LevelSequencePlayer', h.player)
  if not p then return end
  local boost = h.speedBoost
  if boost then
    -- Give up ownership if the game has set a new rate itself.
    if math.abs(p:GetPlayRate() - boost.rate) > 0.001 then
      h.speedBoost = nil
    elseif math.abs((worldSpeed(h) or 1) - boost.scale) > 0.001 then
      p:SetPlayRate(1)
      h.speedBoost = nil
    end
  end
  local s = h.speedSample
  if not s then return end
  if h.qte or not p:IsPlaying() then h.speedSample = nil; return end
  local elapsed = os.clock() - s.at
  if elapsed < 0.75 then return end
  h.speedSample = nil
  -- Ignore brief hit stops, jumps, and players already running in real time.
  local actual = (s.left - remainingTime(h, p)) / elapsed
  if math.abs(p:GetPlayRate() - s.rate) > 0.001
    or math.abs((worldSpeed(h) or 1) - s.scale) > 0.001 then return end
  if actual <= 0 or actual >= 0.99 then return end
  if math.abs(actual - s.rate * s.scale) > 0.08 then
    print(string.format('[BossReplay] Soulrend finale: measured %.2fx (world %.2f, player %.2f), unchanged\n',
      actual, s.scale, s.rate))
    return
  end
  -- Never turn a near-freeze into a huge jump when the game clock recovers.
  if s.rate * s.scale >= 0.99 or s.scale < 0.25 then return end
  local rate = 1 / s.scale
  p:SetPlayRate(rate)
  if rate > 1 then h.speedBoost = { rate = rate, scale = s.scale } end
  print(string.format('[BossReplay] Soulrend finale: corrected %.2fx playback (world %.2f, player %.2f)\n',
    actual, s.scale, s.rate))
end

function M.play(info, boss, pawn, trackExit)
  if current then return nil end
  local seq = loadAsset(info.path); if not seq then return nil end
  local LSP = StaticFindObject('/Script/LevelSequence.Default__LevelSequencePlayer')
  if not valid(LSP) then return nil end
  local priorDoubles = {}
  for _, d in ipairs(Find.actors(SOUL_DOUBLE, pawn)) do
    pcall(function() if valid(d) then priorDoubles[d:GetAddress()] = d:GetFullName() end end)
  end
  local viewTarget
  pcall(function()
    local pc = localController()
    if pc then viewTarget = Find.keep(pc:GetViewTarget()) end
  end)
  -- Let Seq150-Seq152 decide which lighting tracks persist into phase two.
  -- The pavilion layers only control the building. Forcing RestoreState here
  -- can undo the transformation's environment before the final duel.
  local keepGameplayState = not info.ending
  local settings = { bAutoPlay = false, LoopCount = { Value = 0 }, PlayRate = 1.0, StartTime = 0.0,
    bRandomStartTime = false, bDisableMovementInput = true, bDisableLookAtInput = true, bHidePlayer = false,
    bHideHud = true, bDisableCameraCuts = false,
    -- Intros and transitions can deliberately keep phase changes when they finish.
    FinishCompletionStateOverride = keepGameplayState and 0 or 2,
    -- Keep Sequencer's camera until the hidden gameplay pawn is in place.
    bPauseAtEnd = trackExit == true }
  local out = {}
  local player = LSP:CreateLevelSequencePlayer(pawn, seq, settings, out)
  if not valid(player) then return nil end
  local actor = sequenceActor(out, player, pawn)
  if not actor then
    pcall(function() player:Stop() end)
    return nil
  end
  if info.origin then
    local o = info.origin
    local hq = math.rad(o.yaw) / 2
    pcall(function()
      actor.bOverrideInstanceData = true
      actor.DefaultInstanceData.TransformOrigin = { Translation = { X = o.x, Y = o.y, Z = o.z },
        Rotation = { X = 0, Y = 0, Z = math.sin(hq), W = math.cos(hq) }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    end)
  end
  -- (4.2.1: the live boss and your character are no longer bound at all. They are hidden while it
  -- plays, and bound they were carried by the sequence's root tracks to its story coordinates, 20 to
  -- 100 km away: the arena streamed out around them (the frame rate fell), and after the cutscene
  -- you came back over a floor not loaded yet, outside the walls, in the river or under the map, and
  -- the boss with you.)
  if M.bindLive then
    if info.tag and valid(boss) and tagCount(seq, info.tag) > 0 then
      pcall(function() actor:AddBindingByTag(FName(info.tag), boss, false) end)
    end
    if tagCount(seq, 'Player') > 0 then
      pcall(function() actor:AddBindingByTag(FName('Player'), pawn, false) end)
    end
  end
  local h = { actor = Find.keep(actor), player = Find.keep(player), started = os.clock(), path = info.path,
    pawn = Find.keep(pawn), boss = valid(boss) and Find.keep(boss) or nil, keepBossHidden = info.ending,
    keepGameplayState = keepGameplayState, priorDoubles = priorDoubles, trackExit = trackExit,
    viewTarget = viewTarget, sceneViews = {}, aspect = {}, finale = info.finale }
  local mgr = Find.first('PBZLevelSequenceManager')
  if valid(mgr) then
    pcall(function() h.priorQte = Find.keep(mgr.QTE) end)
    local ok = pcall(function() mgr:StartSequence(true, seq) end)
    if ok then h.manager = Find.keep(mgr) end
    if ok and (info.finalBattle or info.finale) then
      pcall(function()
        local session = mgr:GetCurrentSequenceSessionId()
        if session > 0 then mgr:AttachSequenceSessionPlayer(session, seq, player, actor) end
      end)
    end
  end
  local weatherOk, weather = pcall(function()
    loadClass(WEATHER_UTILS .. '.BPF_WeatherUtilities_C')
    local utils = StaticFindObject(WEATHER_UTILS .. '.Default__BPF_WeatherUtilities_C')
    if not valid(utils) then return nil end
    return utils
  end)
  if weatherOk and weather then h.weather = Find.keep(weather)
  elseif not weatherOk then print('[BossReplay] Could not load cinematic weather for ' .. info.path .. ': ' .. tostring(weather) .. '\n') end
  if info.finale and M.streamSummit then
    local ok, err = pcall(Summit.start, h, pawn, M.streamSummit)
    if not ok then print('[BossReplay] Soulrend finale setup: ' .. tostring(err) .. '\n') end
  end
  if h.weather then
    local ok, err = pcall(function() weather:WeatherBeginSequenceMode(actor, pawn) end)
    h.weatherStarted = ok
    if not ok then print('[BossReplay] Could not start cinematic weather for ' .. info.path .. ': ' .. tostring(err) .. '\n') end
  elseif info.finale then print('[BossReplay] Soulrend finale weather library unavailable\n') end

  current = h
  pcall(M.buildSubtitles, h, seq)
  pcall(M.openOverlay, h, seq, player)
  if not M.bindLive then
    pcall(hideActor, h, pawn, false)
    pcall(hideActor, h, boss, true)
  end
  local ok, err = pcall(function() player:Play() end)
  if not ok then
    pcall(M.cleanup, h)
    error(err)
  end
  if info.finale then
    local sampled, sampleErr = pcall(sampleFinaleSpeed, h, player)
    if not sampled then print('[BossReplay] Soulrend finale clock unavailable: ' .. tostring(sampleErr) .. '\n') end
    local inputOk, inputErr = pcall(M.startFinaleInput, h, seq)
    if not inputOk then
      h.finalePrompts = nil
      print('[BossReplay] Could not start finale input: ' .. tostring(inputErr) .. '\n')
    end
  end
  return h
end

----------------------------------------------------------------------------- subtitles
-- The cutscene's own subtitle tracks (often inside a "<Seq>_Sound" sub-sequence): each section is
-- a localized line with its time range. Lines are shown with the game's cutscene subtitle widget
-- (WBP_FlowSubTitle), in the game language, with the timing of the current voice language.
local UI_DIR = '/Game/PBZContent/Blueprint/FlowGraph/UI/'
local AK_STATICS = '/Script/AkAudio.Default__AkGameplayStatics'

local function voiceCulture()
  local c
  pcall(function() c = StaticFindObject(AK_STATICS):GetCurrentAudioCulture():ToString() end)
  return c
end

function M.buildSubtitles(h, seq)
  local SX = StaticFindObject('/Script/SequencerScripting.Default__MovieSceneSectionExtensions')
  local SE = StaticFindObject('/Script/SequencerScripting.Default__MovieSceneSequenceExtensions')
  local EPM = StaticFindObject('/Script/ProjectPBZ.Default__EventPipelineManager')
  if not (valid(SX) and valid(EPM)) then return end
  local byCulture, any = {}, {}
  local function times(sec)
    local a, b
    pcall(function() a = SX:GetStartFrameSeconds(sec) end)
    pcall(function() b = SX:GetEndFrameSeconds(sec) end)
    return a, b
  end
  local function walk(s, offset, lower, upper, depth)
    if not valid(s) or lower >= upper or depth > 6 then return end
    local ms; pcall(function() ms = s.MovieScene end)
    if not valid(ms) then return end
    pcall(function() ms.Tracks:ForEach(function(_, te)
      local t = te:get(); if not valid(t) then return end
      local cn = t:GetClass():GetFName():ToString()
      if cn == 'SubtitleTrack' then
        t.Sections:ForEach(function(_, se)
          local sec = se:get(); if not valid(sec) then return end
          local a, b = times(sec)
          local key, ns = '', 'Default'
          pcall(function() key = sec.SubtitleText.Key:ToString() end)
          pcall(function() ns = sec.SubtitleText.Namespace:ToString() end)
          if not (a and b and key ~= '') then return end
          a, b = math.max(lower, offset + a), math.min(upper, offset + b)
          if a < b then
            local text
            pcall(function() text = EPM:Conv_LocTextToText({ Namespace = ns, Key = key }):ToString() end)
            if text and text ~= '' then
              local line = { a = a, b = b, text = text }
              local cultures = {}
              pcall(function() sec.WhiteCultureName:ForEach(function(_, element)
                local value = element:get()
                local culture = type(value) == 'string' and value or value:ToString()
                if culture ~= '' and culture ~= 'None' then cultures[#cultures + 1] = culture:lower() end
              end) end)
              if #cultures == 0 then any[#any + 1] = line end
              for _, c in ipairs(cultures) do byCulture[c] = byCulture[c] or {}; table.insert(byCulture[c], line) end
            end
          end
        end)
      elseif cn:find('SubTrack', 1, true) or cn:find('CinematicShotTrack', 1, true) then
        t.Sections:ForEach(function(_, se)
          local sec = se:get(); if not valid(sec) then return end
          local sub; pcall(function() sub = sec.SubSequence end)
          local a, b = times(sec)
          if valid(sub) and a and b then
            local innerStart = 0
            if valid(SE) then pcall(function() innerStart = SE:GetPlaybackStartSeconds(sub) end) end
            local start = offset + a
            -- The second Meng Hua ending sequence has its own animated
            -- blossom in shots 08-10. Use its actual shot timing, not a
            -- wall clock measured from the end of combat.
            if h.path and h.path:find('/Seqs022/', 1, true) then
              pcall(function()
                local shot = tonumber(sub:GetFullName():lower():match('cam(%d+)'))
                if shot == 8 then h.flowerStart = math.min(h.flowerStart or math.huge, math.max(start, lower)) end
                if shot == 11 then h.flowerEnd = math.min(h.flowerEnd or math.huge, math.max(start, lower)) end
              end)
            end
            walk(sub, start - (innerStart or 0), math.max(lower, start), math.min(upper, offset + b), depth + 1)
          end
        end)
      end
    end) end)
  end
  walk(seq, 0, -math.huge, math.huge, 0)
  local lines = any
  local vc = voiceCulture()
  if vc then vc = vc:lower() end
  if vc and byCulture[vc] then
    for _, l in ipairs(byCulture[vc]) do lines[#lines + 1] = l end
  elseif #lines == 0 then
    -- voice language without its own timing: take one variant
    local first
    for c in pairs(byCulture) do if not first or c < first then first = c end end
    if first then lines = byCulture[first] end
  end
  table.sort(lines, function(x, y) return x.a < y.a end)
  h.lines = lines
  h.voice = vc
end

local function subtitleWidget(h)
  local w = h.subAddr and live('WBP_FlowSubTitle_C', h.subAddr)
  if w then return w end
  local cls = loadClass(UI_DIR .. 'WBP_FlowSubTitle.WBP_FlowSubTitle_C'); if not cls then return nil end
  local pc = localController(); if not pc then return nil end
  pcall(function()
    w = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary'):Create(pc, cls, pc)
    w:AddToViewport(60)
    pcall(function() w.SpeakerText:SetVisibility(1) end)  -- Collapsed: the line only
    pcall(function() w.DebugPannle:SetVisibility(1) end)
    w:SetVisibility(1)
  end)
  if valid(w) then h.subAddr = Find.keep(w); return w end
end

-- Current playback time in seconds.
local function playTime(h, p)
  local t
  pcall(function()
    local q = p:GetCurrentTime()
    t = (q.Time.FrameNumber.Value + (q.Time.SubFrame or 0)) * q.Rate.Denominator / q.Rate.Numerator
  end)
  return t or (os.clock() - h.started)
end

-- The final sequence has four single-press sections and two repeated-press sections.
-- Read the authored timing and counts so the replay can wait for inputs without the story node.
local function finalePrompts(seq)
  local extensions = StaticFindObject('/Script/SequencerScripting.Default__MovieSceneSectionExtensions')
  local prompts = {}
  seq.MovieScene.Tracks:ForEach(function(_, entry)
    local track = entry:get()
    if valid(track) and track:GetClass():GetFName():ToString() == 'QTETrack' then
      track.Sections:ForEach(function(_, ref)
        local section = ref:get()
        local data = section.QTEData
        local count = data.Type == 0 and math.max(1, data.RepeatTime) or 1 -- EQTEType::Repeated
        local at, finish = extensions:GetStartFrameSeconds(section), extensions:GetEndFrameSeconds(section)
        assert(finish > at, 'invalid finale QTE section')
        prompts[#prompts + 1] = { at = at, finish = finish, count = count }
      end)
    end
  end)
  table.sort(prompts, function(a, b) return a.at < b.at end)
  assert(#prompts > 0, 'the final sequence has no readable QTE sections')
  return prompts
end

local FINALE_KEYS = {
  IA_Sequence_Press_A_Cross = { 'LeftMouseButton', 'Gamepad_FaceButton_Bottom' },
  IA_Sequence_Press_B_Sphere = { 'RightMouseButton', 'Gamepad_FaceButton_Right' },
  IA_Sequence_Press_X_Cube = { 'F', 'Gamepad_FaceButton_Left' },
  IA_Sequence_Press_Y_TriAngle = { 'F', 'Gamepad_FaceButton_Top' },
}
local FINALE_KEY_LABELS = {
  LeftMouseButton = 'Left mouse', RightMouseButton = 'Right mouse',
  Gamepad_FaceButton_Bottom = 'A / Cross', Gamepad_FaceButton_Right = 'B / Circle',
  Gamepad_FaceButton_Left = 'X / Square', Gamepad_FaceButton_Top = 'Y / Triangle',
}

local function finaleKeys(pc, action)
  local fallback = valid(action) and FINALE_KEYS[action:GetFName():ToString()] or nil
  local names = {}
  if valid(action) then
    pcall(function()
      local library = StaticFindObject('/Script/Engine.Default__SubsystemBlueprintLibrary')
      local cls = StaticFindObject('/Script/EnhancedInput.EnhancedInputLocalPlayerSubsystem')
      local sub = library:GetLocalPlayerSubsystem(pc, cls)
      for _, ref in ipairs(sub:QueryKeysMappedToAction(action) or {}) do
        local key = ref.get and ref:get() or ref
        local name = key.KeyName:ToString()
        if name ~= 'None' then names[#names + 1] = name end
      end
    end)
  end
  if #names == 0 then names = fallback or FINALE_KEYS.IA_Sequence_Press_A_Cross end
  local keys, labels = {}, {}
  for i, name in ipairs(names) do
    keys[i], labels[i] = { KeyName = FName(name) }, FINALE_KEY_LABELS[name] or name
  end
  return keys, table.concat(labels, '   |   ')
end

local function finaleInputTick(h)
  if current ~= h or h.cleaned or h.skipping then return true end
  local prompt = h.finalePrompts[h.finaleIndex]
  local p = live('LevelSequencePlayer', h.player)
  if not prompt or not valid(p) then return true end
  local qte = h.qte
  local position = playTime(h, p)
  local mgr = live(nil, h.manager)
  if not qte and position < prompt.at and not (h.completedQte or h.priorQte) then return false end
  local native
  if valid(mgr) then pcall(function() native = mgr.QTE end) end
  local nativeAddr = valid(native) and native:GetAddress() or nil
  if not nativeAddr then h.completedQte, h.priorQte = nil, nil end
  if not qte and position < prompt.at then return false end
  local pc = localController()
  if not valid(pc) then return false end
  if nativeAddr == h.completedQte or nativeAddr == h.priorQte then nativeAddr, native = nil, nil end
  if not qte or (nativeAddr and nativeAddr ~= qte.addr) then
    if not nativeAddr and position < math.min(prompt.at + 0.06, prompt.finish) and p:IsPlaying() then return false end
    local action
    if valid(native) then pcall(function() action = native.ListenInputAction end) end
    local keys, labels = finaleKeys(pc, action)
    -- The manager can publish its action a few frames after the section starts.
    qte = { addr = nativeAddr, keys = keys, labels = labels, down = {}, pressed = qte and qte.pressed or 0 }
    for i, key in ipairs(keys) do qte.down[i] = pc:IsInputKeyDown(key) end
    h.qte, h.holdAt, h.skipRequested = qte, nil, nil
  else
    local pressed = false
    for i, key in ipairs(qte.keys) do
      local down = pc:IsInputKeyDown(key)
      if down and not qte.down[i] then pressed = true end
      qte.down[i] = down
    end
    if pressed then
      qte.pressed = qte.pressed + 1
      qte.shownAt = nil
    end
    if qte.pressed >= prompt.count then
      if nativeAddr and nativeAddr == qte.addr then mgr:OnQTESuccess() end
      h.completedQte, h.qteDoneAt, h.qte = qte.addr, os.clock(), nil
      h.finaleIndex = h.finaleIndex + 1
      if M.UI then pcall(M.UI.hide) end
      if p:IsPaused() then p:Play() end
      pcall(sampleFinaleSpeed, h, p)
      return false
    end
  end
  -- Normally the manager loops the shot. Standalone playback can run past
  -- the section instead. Jump inside it without replaying its entry events.
  if position >= prompt.finish then
    local restart = prompt.at + math.min(1 / 30, (prompt.finish - prompt.at) / 2)
    p:SetPlaybackPosition({ Time = restart, PositionType = 1, UpdateMethod = 1, bHasJumped = true })
  end
  if p:IsPaused() then p:Play() end
  local now = os.clock()
  if M.UI and M.finaleQteText and now - (qte.shownAt or -1) > 0.4 then
    M.UI.show(pc, M.finaleQteText(qte.labels, qte.pressed, prompt.count), 1.0)
    qte.shownAt = now
  end
  return false
end

function M.startFinaleInput(h, seq)
  local ok, prompts = pcall(finalePrompts, seq)
  if not ok then print('[BossReplay] Could not read finale prompts: ' .. tostring(prompts) .. '\n'); return end
  h.finalePrompts, h.finaleIndex = prompts, 1
  local function tick()
    local stepped, done = pcall(finaleInputTick, h)
    if stepped then return done end
    print('[BossReplay] Finale input fell back to cinematic controls: ' .. tostring(done) .. '\n')
    h.finalePrompts, h.qte = nil, nil
    local p = live('LevelSequencePlayer', h.player)
    if valid(p) then pcall(function() p:Play() end) end
    return true
  end
  if EngineTickAvailable and type(LoopInGameThreadAfterFrames) == 'function' then LoopInGameThreadAfterFrames(1, tick)
  else LoopInGameThreadWithDelay(16, tick) end
end

-- Hold-to-skip: the game's prompt is shown by its overlay, but outside the story flow its hold
-- input is not routed, so the mod reads the keys and drives the overlay's own progress ring.
local SKIP_KEYS = { 'SpaceBar', 'Enter', 'Gamepad_FaceButton_Right', 'Gamepad_FaceButton_Bottom' }
M.holdSeconds = 1.5
local function skipHeld()
  local pc = localController(); if not pc then return false end
  for _, k in ipairs(SKIP_KEYS) do
    local ok, down = pcall(function() return pc:IsInputKeyDown({ KeyName = FName(k) }) end)
    if ok and down then return true end
  end
  return false
end

local function tickSkip(h)
  local w = h.overlay and live('WBP_FlowSequencer_C', h.overlay)
  local now = os.clock()
  if skipHeld() then
    if not h.holdAt then
      h.holdAt = now
      if w then pcall(function() w:ShowSkipPrompt() end) end
    end
    local pct = math.min(1, (now - h.holdAt) / M.holdSeconds)
    if pct >= 1 then
      h.skipRequested = true
    elseif w then
      pcall(function() w:ActionProgress(pct) end)
    end
  elseif h.holdAt then
    h.holdAt = nil
    if w then pcall(function() w:ActionProgress(0) end) end
  end
end

-- Some cutscenes stop on a quick-time event (Flame's intro: dotting the lion's eyes with the brush,
-- three times): the scene loops until a button is held. Its input (IA_Sequence_Press_*) only works
-- inside the story's own cutscene session, and its prompt is the story's: in a replay there was no
-- prompt and no way to answer, so the scene waited for good. The mod shows the prompt itself, takes
-- the press (Y/Triangle or E, A/Cross or Space, held a moment) and answers the QTE; with no press
-- it goes on by itself after 8 s. Hold-to-skip is off while a QTE is up.
local QTE_KEYS = { 'E', 'F', 'SpaceBar', 'Enter', 'LeftMouseButton', 'Gamepad_FaceButton_Top', 'Gamepad_FaceButton_Bottom' }
local function qteHeld()
  local pc = localController(); if not pc then return false end
  for _, k in ipairs(QTE_KEYS) do
    local ok, down = pcall(function() return pc:IsInputKeyDown({ KeyName = FName(k) }) end)
    if ok and down then return true end
  end
  return false
end
local function qteDone(h, mgr)
  local ok = pcall(function() mgr:OnQTESuccess() end)
  h.completedQte = h.qte.addr
  h.qteDoneAt = os.clock()
  h.qte = nil
  if ok and h.finale then pcall(sampleFinaleSpeed, h, live('LevelSequencePlayer', h.player)) end
  if not ok then
    if h.skipping then h.skipPending = true else h.skipRequested = true end
  end
  if M.UI then pcall(M.UI.hide) end
end
local function tickQTE(h)
  local mgr = live(nil, h.manager); if not valid(mgr) then return end
  local q; pcall(function() q = mgr.QTE end)
  if not valid(q) then
    h.priorQte, h.completedQte = nil, nil
    if h.qte then h.qte = nil; if M.UI then pcall(M.UI.hide) end end
    return
  end
  local a = q:GetAddress()
  if a == h.priorQte or a == h.completedQte then return end
  h.priorQte, h.completedQte = nil, nil
  local now = os.clock()
  if not h.qte or h.qte.addr ~= a then
    local kind = 'Y'
    pcall(function() if q.ListenInputAction:GetFName():ToString():find('_A_') then kind = 'A' end end)
    h.qte = { addr = a, at = now, kind = kind }
    h.holdAt = nil -- (a hold that began for the skip is not carried into the QTE)
  end
  if h.skipping then qteDone(h, mgr); return end
  -- the prompt (kept up while the QTE waits)
  if M.UI and M.qteText and now - (h.qte.shownAt or 0) > 0.5 then
    h.qte.shownAt = now
    local pc = localController()
    if pc then pcall(M.UI.show, pc, M.qteText(h.qte.kind), 1.0) end
  end
  if qteHeld() then
    h.qte.pressAt = h.qte.pressAt or now
    if now - h.qte.pressAt > 0.3 then qteDone(h, mgr) end
  else
    h.qte.pressAt = nil
    if not h.finale and now - h.qte.at > 8 then qteDone(h, mgr) end
  end
end

local function tickCharacters(h)
  -- (every 100 ms: a double respawned by a looping shot is bare for a few frames at most)
  local t = os.clock()
  if t - (h.charAt or 0) < 0.1 then return end
  h.charAt = t
  local pawn = h.pawn and Find.get(nil, h.pawn)
  if pawn then
    local doubles = Find.actors(SOUL_DOUBLE, pawn)
    captureExit(h, pawn, doubles)
    pcall(dressDoubles, h, pawn, doubles)
  end
  -- Only touch the camera used by this scene, and remember its aspect-ratio setting.
  pcall(function()
    local pc = localController()
    local v = pc and pc:GetViewTarget()
    if not valid(v) then return end
    local addr = v:GetAddress()
    if addr == h.viewTarget or addr == h.pawn then return end
    h.sceneViews[addr] = true
    if h.finale then return end -- keep the ending's authored camera framing
    local c = v.CameraComponent
    if valid(c) then
      local component = Find.keep(c)
      if h.aspect[component] == nil then h.aspect[component] = c.bConstrainAspectRatio == true end
      if c.bConstrainAspectRatio then c.bConstrainAspectRatio = false end
    end
  end)
  -- (hidden again every 300 ms: what is attached to you or the boss rarely changes)
  if M.bindLive or t - (h.hideAt or 0) < 0.3 then return end
  h.hideAt = t
  if pawn then pcall(hideActor, h, pawn, false) end
  local boss = h.boss and Find.get(nil, h.boss)
  -- (boss doubles are complete: an empty "meshcloth" slot on them is part of their design, their
  -- body mesh already has it; only Soul's doubles are dressed)
  if boss then pcall(hideActor, h, boss, true) end
end

-- Called every tick while the cutscene plays.
function M.tick(h)
  if not h then return end
  if h.skipPending then
    captureExit(h)
    h.skipPending, h.skipped = nil, true
    return
  end
  if h.skipping then captureExit(h); pcall(tickQTE, h); return end
  if h.speedSample or h.speedBoost then pcall(checkFinaleSpeed, h) end
  if h.summit then
    local ok, err = pcall(function() Summit.tick(h, localController(), os.clock()) end)
    if not ok and not h.summit.warned then
      h.summit.warned = true
      print('[BossReplay] Soulrend finale weather: ' .. tostring(err) .. '\n')
    end
  end
  pcall(tickCharacters, h)
  if not h.finalePrompts then pcall(tickQTE, h) end
  if h.waitSkipRelease then
    h.skipRequested = nil
    if not skipHeld() then h.waitSkipRelease = nil end
  elseif h.qte then h.skipRequested = nil else pcall(tickSkip, h) end
  if h.skipRequested then h.skipRequested = false; M.skip(h); return end
  local subtitles = h.lines and #h.lines > 0
  if not subtitles and not h.flowerStart and not h.flowerEnd then return end
  local p = live('LevelSequencePlayer', h.player); if not p then return end
  local t = playTime(h, p)
  if h.flowerStart or h.flowerEnd then h.flowerTime = t end
  if not subtitles then return end
  local cur
  for _, l in ipairs(h.lines) do if t >= l.a and t < l.b then cur = l end end
  if cur == h.shown then return end
  local w = subtitleWidget(h); if not w then return end
  h.shown = cur
  if cur then
    pcall(function() w.ContentRichText:SetText(FText(cur.text)) end)
    pcall(function() w:SetVisibility(4) end)   -- SelfHitTestInvisible
  else
    pcall(function() w:SetVisibility(1) end)
  end
end

----------------------------------------------------------------------------- skip
-- The game's own cutscene overlay (WBP_FlowSequencer) with its hold-to-skip prompt. When the
-- hold completes, the overlay reports 100 % through ActionProgress (hooked once).
function M.active() return current ~= nil end
function M.reset()
  current, M.pendingToast = nil, nil
end
local hooked = false
function M.openOverlay(h, seq, player)
  local cls = loadClass(UI_DIR .. 'WBP_FlowSequencer.WBP_FlowSequencer_C'); if not cls then return end
  local pc = localController(); if not pc then return end
  local w = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary'):Create(pc, cls, pc)
  if not valid(w) then return end
  pcall(function() w:InitWidget(seq, player, 0, nil) end)
  pcall(function() w:AddToViewport(50) end)
  pcall(function() w:ActivateWidget() end)
  pcall(function() w:ShowSkipPrompt() end)
  h.overlay = Find.keep(w)
  if not hooked then
    hooked = pcall(function()
      RegisterHook(UI_DIR .. 'WBP_FlowSequencer.WBP_FlowSequencer_C:ActionProgress', function(self, pct)
        local ok, v = pcall(function() return pct:get() end)
        local okS, addr = pcall(function() return self:get():GetAddress() end)
        if ok and okS and current and not current.qte and addr == current.overlay and type(v) == 'number' and v >= 0.999 then
          current.skipRequested = true
        end
      end)
    end)
  end
end

local function closeWidgets(h)
  for _, pair in ipairs({ { 'WBP_FlowSequencer_C', h.overlay }, { 'WBP_FlowSubTitle_C', h.subAddr } }) do
    local w = pair[2] and live(pair[1], pair[2])
    if w then
      pcall(function() w:DeactivateWidget() end)
      pcall(function() w:RemoveFromParent() end)
    end
  end
  h.overlay, h.subAddr = nil, nil
end

function M.isPlaying(h)
  if not h or h.skipped then return false end
  if h.skipPending then return true end
  local p = live('LevelSequencePlayer', h.player)
  if not p then return false end
  if h.qte or (h.qteDoneAt and os.clock() - h.qteDoneAt < 0.4) then return true end
  local ok, r = pcall(function() return p:IsPlaying() end)
  if ok and r then return true end
  ok, r = pcall(function() return p:IsPaused() end)
  if not (ok and r) then return false end
  if not h.trackExit then return true end
  -- The end time is exclusive. An earlier pause (e.g. a QTE) still owns the view.
  local timed, left, frame = pcall(remainingTime, h, p)
  if timed and left > frame + 0.0001 then return true end
  -- The regular character scan is throttled and may have missed the last frame.
  captureExit(h)
  return false
end

function M.skip(h)
  local p = h and live('LevelSequencePlayer', h.player)
  if not p or h.skipping then return end
  h.skipping = true
  h.exitPose = nil -- never reuse the shot where the skip was requested
  pcall(function()
    local pc = localController()
    if pc and M.UI then M.UI.blackout(pc, true) end
  end)
  pcall(function()
    local sound = Find.first('PBZSoundFXSubsystem')
    if sound then sound:SkipSequence(true) end
  end)
  if h.finale then h.skipPending = true; return end
  -- The end frame is exclusive. Evaluate through the last valid subframe in Play mode,
  -- which runs events between the current position and the end of the scene.
  local ok, err = pcall(function()
    local last = p:GetEndTime().Time
    local finish = last.FrameNumber.Value + (last.SubFrame or 0) - 1 / 1024
    local here = p:GetCurrentTime().Time
    if finish > here.FrameNumber.Value + (here.SubFrame or 0) then
      local frame = math.floor(finish)
      if p:IsPaused() then p:Play() end
      p:SetPlaybackPosition({
        Frame = { FrameNumber = { Value = frame }, SubFrame = finish - frame },
        PositionType = 0, UpdateMethod = 0, bHasJumped = false,
      })
    end
  end)
  if ok then
    captureExit(h)
    h.skipPending = true -- allow one game update before handing control back
  else
    local accelerated = pcall(function() p:SetPlayRate(24); p:Play() end)
    h.skipping = accelerated or nil
    print('[BossReplay] Cinematic skip used playback fallback: ' .. tostring(err) .. '\n')
  end
end

local function setAudioState(ak, group, state)
  local name = group .. '-' .. state
  return pcall(function()
    local asset = loadAsset('/Game/Wwise/States/System/' .. group .. '/' .. name .. '.' .. name)
    assert(valid(asset), 'audio state unavailable: ' .. name)
    ak:SetState(asset)
  end)
end

-- Match RecoverAudioSetting in the story's sequence node. Flame's intro, for example,
-- sets a video mix that leaves out combat effects such as deflects and weapon clashes.
local function restoreGameplayAudio(h, mgr, seq)
  if valid(mgr) then
    local ok, active = pcall(function()
      if mgr:IsInSequence() then return mgr:GetCurrentSequence() end
    end)
    if ok and valid(active) and (not valid(seq) or active:GetAddress() ~= seq:GetAddress()) then return end
  end
  local ak = StaticFindObject(AK_STATICS)
  if not valid(ak) then return end
  local sequenceOk, sequenceErr = setAudioState(ak, 'SequencePlaying', 'NotInSequence')
  pcall(function()
    local sound = Find.first('PBZSoundFXSubsystem')
    local pc = localController()
    local pawn = live(nil, h.pawn)
    local camera, probe = pc and pc.PlayerCameraManager, pawn and pawn.Ak
    if sound and valid(camera) and valid(probe) then sound:PBZSetDistanceProbe(camera, probe) end
  end)
  local mixOk, mixErr = setAudioState(ak, 'VideoSoundOnly', 'DoNothing')
  if not (sequenceOk and mixOk) then
    print('[BossReplay] Could not restore the gameplay audio mix: ' .. tostring(sequenceErr or mixErr) .. '\n')
  end
end

-- The follow camera has its own position history, separate from the
-- controller's view target. Reset it while the last shot still owns the view.
local function notifyTeleport(pc, pawn, active)
  local cls = Find.class('/Script/NBCamera.NBCameraComponent')
  if not cls then return false end
  local function notify(c)
    if not valid(c) then return false end
    c:NotifyTeleported()
    return true
  end
  if active then
    local ok, done = pcall(function()
      local c = pc.PlayerCameraManager:GetCurrentActivateCameraComponent()
      if not valid(c) then return false end
      if c:IsA(cls) then return notify(c) end
      return notify(c:GetOwner():GetComponentByClass(cls))
    end)
    if ok and done then return true end
  end
  for _, owner in ipairs({pawn, pc, pc.PlayerCameraManager}) do
    local ok, done = pcall(function() return notify(owner:GetComponentByClass(cls)) end)
    if ok and done then return true end
  end
  return false
end

function M.snapCamera(pc, pawn, yaw, prepared)
  if not (valid(pc) and valid(pawn) and valid(pc.Pawn) and pc.Pawn:GetAddress() == pawn:GetAddress()) then return end
  -- FinishSequence can restore the old control rotation as well as the view.
  if yaw then pcall(function() pc:SetControlRotation({Pitch = -8, Yaw = yaw, Roll = 0}) end) end
  pcall(function() pc:SetViewTargetWithBlend(pawn, 0, 0, 0, false) end)
  if not prepared then
    local ok, notified = pcall(notifyTeleport, pc, pawn, true)
    if not (ok and notified) then print('[BossReplay] Soul follow camera unavailable during handoff\n') end
  end
  pcall(function() pc.PlayerCameraManager:SetGameCameraCutThisFrame() end)
  -- Recalculate the first gameplay view now, before it can render a cached POV.
  local ok, err = pcall(function() pc:ForceUpdateCameraView() end)
  if not ok then print('[BossReplay] Camera refresh failed: ' .. tostring(err) .. '\n') end
end

function M.cleanup(h, finished, placement)
  if not h or h.cleaned then return end
  h.cleaned = true
  local wasCurrent = current == h
  if wasCurrent then current, M.pendingToast = nil, nil end
  local snap = placement and placement.snapCamera
  local prepared
  if snap then
    local ok, notified = pcall(function() return notifyTeleport(localController(), live(nil, h.pawn), false) end)
    prepared = ok and notified
  end
  local p = live('LevelSequencePlayer', h.player)
  if p then
    pcall(function() p:Stop() end)
    if not (finished and h.keepGameplayState) then pcall(function() p:RestoreState() end) end
  end
  local mgr = live(nil, h.manager)
  local seq = h.path and StaticFindObject(h.path)
  if valid(mgr) and valid(seq) then pcall(function() mgr:FinishSequence(true, seq) end) end
  if h.summit then
    local ok, err = pcall(Summit.finish, h, live(nil, h.pawn) or localController())
    if not ok then print('[BossReplay] Soulrend finale cleanup: ' .. tostring(err) .. '\n') end
  end
  if h.weatherStarted then
    local utils = live(nil, h.weather)
    local context = live(nil, h.pawn) or localController()
    if utils and context then pcall(function() utils:WeatherEndSequenceMode(context) end) end
    h.weather = nil
  end
  local a = live('LevelSequenceActor', h.actor)
  if a then pcall(function() a:K2_DestroyActor() end) end
  for addr, aspect in pairs(h.aspect) do
    local c = live(nil, addr)
    if c then pcall(function() c.bConstrainAspectRatio = aspect end) end
  end
  pcall(showHidden, h)
  pcall(function()
    local pc = localController()
    if snap then
      M.snapCamera(pc, live(nil, h.pawn), placement.yaw, prepared)
      return
    end
    local original = live(nil, h.viewTarget) or live(nil, h.pawn)
    local target = pc and pc:GetViewTarget()
    if pc and original and (not valid(target) or h.sceneViews[target:GetAddress()]) then
      pc:SetViewTargetWithBlend(original, 0, 0, 0, false)
    end
  end)
  if h.qte and M.UI then pcall(M.UI.hide) end
  closeWidgets(h)
  if wasCurrent then pcall(restoreGameplayAudio, h, mgr, seq) end
end

return M
