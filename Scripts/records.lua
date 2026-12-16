-- Personal records, kept in BossReplay\records.txt (one line per fight and difficulty):
--   <key> TAB <best seconds> TAB <wins> TAB <date of the best> TAB <attempts> TAB <no-hit wins>
--   TAB <best medal: 0 none, 1 bronze, 2 silver, 3 gold> TAB <best time of each phase, comma-separated>
-- key = "<boss row>|<difficulty>" for a single boss, "rush:<id>|<difficulty>" for a boss rush,
-- "daily:<yyyy-mm-dd>|<difficulty>" for the daily challenge. (Files from 4.0 have 6 columns.)
local M = {}

local path
local data = {}

-- Medal of a win: gold without a hit, silver with 3 hits or fewer, bronze otherwise.
function M.medalFor(hits)
  hits = hits or 0
  if hits == 0 then return 3 end
  if hits <= 3 then return 2 end
  return 1
end

local function parseSplits(s)
  local t = {}
  for v in (s or ''):gmatch('[^,]+') do t[#t + 1] = tonumber(v) end
  return t
end

function M.init(dir)
  path = dir and (dir .. '/records.txt')
  data = {}
  local f = path and io.open(path, 'rb')
  if not f then return end
  for line in f:lines() do
    local cols = {}
    for c in (line:gsub('\r', '') .. '\t'):gmatch('([^\t]*)\t') do cols[#cols + 1] = c end
    local k = cols[1]
    if k and k ~= '' then
      data[k] = { best = tonumber(cols[2]), wins = tonumber(cols[3]) or 0, date = cols[4] or '',
        tries = tonumber(cols[5]) or tonumber(cols[3]) or 0, nohit = tonumber(cols[6]) or 0,
        medal = tonumber(cols[7]) or ((tonumber(cols[6]) or 0) > 0 and 3 or ((tonumber(cols[3]) or 0) > 0 and 1 or 0)),
        splits = parseSplits(cols[8]) }
    end
  end
  f:close()
end

local function save()
  if not path then return end
  local keys = {}
  for k in pairs(data) do keys[#keys + 1] = k end
  table.sort(keys)
  local f = io.open(path .. '.tmp', 'wb'); if not f then return end
  for _, k in ipairs(keys) do
    local r = data[k]
    local sp = {}
    for i, v in ipairs(r.splits or {}) do sp[i] = string.format('%.2f', v) end
    f:write(string.format('%s\t%s\t%d\t%s\t%d\t%d\t%d\t%s\n', k, r.best and string.format('%.2f', r.best) or '',
      r.wins or 0, r.date or '', r.tries or 0, r.nohit or 0, r.medal or 0, table.concat(sp, ',')))
  end
  f:close()
  os.remove(path)
  os.rename(path .. '.tmp', path)
end

local function entry(key)
  local r = data[key]
  if not r then r = { wins = 0, tries = 0, nohit = 0, date = '', medal = 0, splits = {} }; data[key] = r end
  return r
end

function M.key(id, diff) return id .. '|' .. (diff or 'story') end

function M.get(key) return data[key] end

-- A boss replayed at least once (any difficulty): row|... keys
function M.replayed(row)
  local pre = row .. '|'
  for k, r in pairs(data) do if k:sub(1, #pre) == pre and (r.tries or 0) + (r.wins or 0) > 0 then return true end end
  return false
end

-- One more attempt at this fight (a fight start or a retry).
function M.attempt(key)
  local r = entry(key)
  r.tries = (r.tries or 0) + 1
  save()
end

-- Records a win. hits: hits taken (a boolean "no hit" is accepted too); splits: time of each
-- phase (optional). Returns a table:
--   { new = new best time?, prev = previous best, medal = 1..3, medalNew = better medal than
--     before?, prevSplits = { best of each phase before this win } }
function M.submit(key, seconds, hits, splits)
  if type(hits) == 'boolean' then hits = hits and 0 or 99 end
  local r = entry(key)
  local res = { prev = r.best, prevSplits = {} }
  res.new = (r.best == nil) or seconds < r.best - 0.005
  r.wins = (r.wins or 0) + 1
  if (r.tries or 0) < r.wins then r.tries = r.wins end
  if hits == 0 then r.nohit = (r.nohit or 0) + 1 end
  if res.new then r.best = seconds; r.date = os.date('%Y-%m-%d') end
  res.medal = M.medalFor(hits)
  res.medalNew = res.medal > (r.medal or 0)
  if res.medalNew then r.medal = res.medal end
  if splits and #splits > 1 then
    r.splits = r.splits or {}
    for i, s in ipairs(splits) do
      res.prevSplits[i] = r.splits[i]
      if not r.splits[i] or s < r.splits[i] - 0.005 then r.splits[i] = s end
    end
  end
  save()
  return res
end

-- Endless rush: bosses defeated in one run (higher is better), kept in the "best" column; "wins"
-- counts the runs. Returns isNewBest, previousBest.
function M.submitScore(key, n)
  local r = entry(key)
  local prev = r.best
  local new = (prev == nil) or n > prev
  r.wins = (r.wins or 0) + 1
  if (r.tries or 0) < r.wins then r.tries = r.wins end
  if new then r.best = n; r.date = os.date('%Y-%m-%d') end
  save()
  return new, prev
end

-- 83.456 -> "1:23.45"
function M.fmt(t)
  if not t then return '-' end
  local m = math.floor(t / 60)
  local s = t - m * 60
  return string.format('%d:%05.2f', m, s)
end

return M
