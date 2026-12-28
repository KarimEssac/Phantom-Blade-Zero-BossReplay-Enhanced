-- Cross-world TeleportTo saves its landing position even under a replay.
-- Keep the original bell outside the game, separately for each Continue slot.
local M = {}

local function slotInfo(dir, sls)
  if not dir or not sls then return end
  local name = sls:GetContinueSlotName():ToString()
  if name == '' or name == 'None' then return end
  local summary = sls:GetSaveSlotSummary(name)
  if not summary.bValid then return end
  local lineage = summary.NightmareLineageId:ToString()
  local key = (name .. ':' .. lineage):gsub('.', function(c) return string.format('%02x', c:byte()) end)
  return dir .. '/pending-return-' .. key .. '.txt', summary
end

-- Append before releasing the veto. If the game exits during a second
-- transfer either the old or new landing may be the last committed save.
function M.arm(dir, sls, origin, arena, landing)
  if not dir then return end -- standalone test harness
  assert(origin.bell and origin.bell ~= 'None' and origin.lvl, 'starting bell unavailable')
  local path = assert(slotInfo(dir, sls), 'save slot unavailable')
  local point = landing or arena
  local line = string.format('%s %s %s %.2f %.2f %.2f %.2f %.2f %.2f',
    origin.bell, origin.lvl, arena.lvl, point.x, point.y, point.z, arena.x, arena.y, arena.z)
  local file = assert(io.open(path, origin.returnPath == path and 'ab' or 'wb'))
  local ok = file:write(line, '\n')
  assert(file:close() and ok, 'cannot store starting bell')
  origin.returnPath = path
end

function M.clear(origin)
  if not origin or not origin.returnPath then return end
  local path = origin.returnPath
  if not os.remove(path) then
    local file = io.open(path, 'wb')
    if file then file:close() end
  end
  origin.returnPath = nil
end

local function near(pos, x, y, z, radius)
  return (pos.X-x)^2 + (pos.Y-y)^2 < radius^2 and math.abs(pos.Z-z) < 2500
end

function M.lookup(dir, sls, level, playerPosition, target, nearestBell)
  local path, summary = slotInfo(dir, sls)
  if not path or summary.LevelName:ToString() ~= level then return nil, 'wait' end
  local file = io.open(path, 'rb')
  if not file then return end
  local previous, last
  for line in file:lines() do
    if line:match('^%S+ %S+ %S+ [%d%.%- ]+$') then previous, last = last, line end
  end
  file:close()
  for _, line in ipairs({last, previous}) do
    local bell, home, world, x, y, z, ax, ay, az = line:match('^(%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+)$')
    if world == level and tonumber(x) and tonumber(y) and tonumber(z) and tonumber(ax) and tonumber(ay) and tonumber(az) then
      local function matches(pos)
        return near(pos,x,y,z,1500) or near(pos,ax,ay,az,8500)
      end
      if matches(summary.PlayerLocation) then
        -- Wait for the loaded pawn, whose initial transform may be provisional.
        if not matches(playerPosition) then
          -- On a reload PBZ can substitute the area's bell for a saved
          -- arena transform. Still require the matching slot and save above.
          local landing = nearestBell and nearestBell(level, {x=tonumber(ax),y=tonumber(ay),z=tonumber(az)})
          if not landing or not near(playerPosition,landing.x,landing.y,landing.z,1500) then return nil, 'wait' end
        end
        local origin = target(bell)
        if not origin or not origin.lvl then return nil, 'wait' end
        if origin.lvl == home then
          origin.returnPath, origin.bell, origin.crossed = path, bell, true
          return origin
        end
      end
    end
  end
  -- A subsequent normal save in this slot supersedes an abandoned trip.
  M.clear({returnPath=path})
end

return M
