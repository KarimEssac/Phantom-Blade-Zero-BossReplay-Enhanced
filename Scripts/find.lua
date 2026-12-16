-- Object lookups that stay cheap during a replay.
-- 4.0.0 looked objects up again with UE4SS FindAllOf (a walk over the game's object lists) dozens
-- of times a second during a replay, and the game stuttered. Now:
--   * an object the mod already met is found again by its path (the engine's own name lookup),
--   * actors / widgets of a class come from the engine's per-class lists,
--   * FindAllOf is left for rare, one-off searches.
-- Objects are still never kept across frames: only their address and path are.
local M = {}

local function valid(o) return o ~= nil and o:IsValid() end
M.valid = valid

local paths = {} -- address -> object path (false: unknown, not found)
local tickObjects -- resolved objects live here only during one game-thread update

function M.beginTick() tickObjects = {} end
function M.endTick() tickObjects = nil end

local function pathOf(o)
  local ok, n = pcall(function() return o:GetFullName() end)
  if ok and type(n) == 'string' then return n:match('^%S+%s+(.+)$') end
end
M.pathOf = pathOf

-- Remembers an object so M.get finds it again cheaply. Returns its address.
function M.keep(o)
  if not valid(o) then return nil end
  local a = o:GetAddress()
  paths[a] = pathOf(o) or false
  if tickObjects then tickObjects[a] = o end
  return a
end

-- The object at `addr` if it still exists (nil once it is gone). An address the mod never
-- remembered is searched once among the instances of className.
function M.get(className, addr)
  if not addr then return nil end
  local cached = tickObjects and tickObjects[addr]
  if valid(cached) then return cached end
  local p = paths[addr]
  if p == nil and className then
    p = false
    for _, o in ipairs(FindAllOf(className) or {}) do
      if o:GetAddress() == addr then p = pathOf(o) or false; break end
    end
    paths[addr] = p
  end
  if not p then return nil end
  local o = StaticFindObject(p)
  if valid(o) and o:GetAddress() == addr then
    if tickObjects then tickObjects[addr] = o end
    return o
  end
  return nil
end

local classes, firsts = {}, {} -- class path / class name -> address

-- A new world: addresses of the old one mean nothing any more.
function M.reset() paths, classes, firsts, tickObjects = {}, {}, {}, nil end

local function classObj(c)
  if type(c) ~= 'string' then return valid(c) and c or nil end
  local o = M.get(nil, classes[c])
  if o then return o end
  o = StaticFindObject(c)
  if valid(o) then classes[c] = M.keep(o); return o end
  return nil -- not loaded: no instance can exist
end
M.class = classObj

local function unpackOut(out)
  local list = {}
  for _, el in ipairs(out) do
    local ok, o = pcall(function() return el:get() end)
    if ok and valid(o) then list[#list + 1] = o end
  end
  return list
end

-- Actors of a class (class object or class path) in the world of ctx, from the engine's own
-- per-class list.
local GS
function M.actors(cls, ctx)
  cls = classObj(cls)
  if not (cls and valid(ctx)) then return {} end
  if not valid(GS) then GS = StaticFindObject('/Script/Engine.Default__GameplayStatics') end
  local out = {}
  if not pcall(function() GS:GetAllActorsOfClass(ctx, cls, out) end) then return {} end
  return unpackOut(out)
end

-- User widgets of a class in the world of ctx.
local WBL
function M.widgets(cls, ctx)
  cls = classObj(cls)
  if not (cls and valid(ctx)) then return {} end
  if not valid(WBL) then WBL = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary') end
  local out = {}
  if not pcall(function() WBL:GetAllWidgetsOfClass(ctx, out, cls, false) end) then return {} end
  return unpackOut(out)
end

-- First live object of a class, remembered (subsystems, managers): one search per world.
function M.first(className)
  local o = M.get(nil, firsts[className])
  if o then return o end
  local x = FindFirstOf(className)
  if not (valid(x) and not x:GetFullName():find('Default__', 1, true)) then
    x = nil
    for _, y in ipairs(FindAllOf(className) or {}) do
      if valid(y) and not y:GetFullName():find('Default__', 1, true) then x = y; break end
    end
  end
  if x then firsts[className] = M.keep(x) end
  return x
end

return M
