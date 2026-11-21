-- routeStore: routes and best times as JSON under the user folder, so they
-- survive mod updates.
--
--   settings/earthTimeTrial/routes/<routeId>.json
--   settings/earthTimeTrial/times/<routeId>.json
--
-- File access goes through a small backend (BeamNG's jsonReadFile /
-- jsonWriteFile / FS by default) so tests can swap in an in-memory one.

local M = {}

M.FORMAT = 1
M.ROOT = 'settings/earthTimeTrial/'
M.HISTORY_CAP = 50

local function gameBackend()
  return {
    read = function(path) return jsonReadFile(path) end,
    write = function(path, data) return jsonWriteFile(path, data, true) end,
    list = function(dir)
      local out = {}
      for _, p in ipairs(FS:findFiles(dir, '*.json', 0, false, false) or {}) do out[#out + 1] = p end
      return out
    end,
    remove = function(path) if FS:fileExists(path) then FS:removeFile(path) end end,
  }
end

local backend

function M.setBackend(b) backend = b end

local function io_()
  if not backend then backend = gameBackend() end
  return backend
end

local function cleanId(id)
  if type(id) ~= 'string' or not id:match('^[%w_%-]+$') then return nil end
  return id
end

local function routePath(id) return M.ROOT .. 'routes/' .. id .. '.json' end
local function timesPath(id) return M.ROOT .. 'times/' .. id .. '.json' end

local seeded = false
-- A random 8-hex-digit id, so renaming a route doesn't break its best times.
function M.newId()
  if not seeded then
    math.randomseed(os.time() + math.floor((os.clock() * 1e6) % 1e6))
    seeded = true
  end
  return string.format('%04x%04x', math.random(0, 0xffff), math.random(0, 0xffff))
end

function M.isoNow()
  return os.date('!%Y-%m-%dT%H:%M:%SZ')
end

-- A checkpoint's heading: degrees clockwise from true north, 0 <= h < 360.
-- Missing means 0. Stored for every checkpoint; nothing uses it yet (it's
-- meant for the start).
M.DEFAULT_HEADING = 0

function M.normalHeading(h)
  if h == nil then return M.DEFAULT_HEADING end
  if type(h) ~= 'number' or h ~= h or h == math.huge or h == -math.huge then return nil end
  h = h % 360
  if h >= 360 then h = 0 end   -- (a tiny negative rounds up to 360)
  return h
end

-- Fill in defaults in a valid route: every checkpoint gets a heading in range.
local function withDefaults(r)
  for _, c in ipairs(r.checkpoints) do c.heading = M.normalHeading(c.heading) end
  return r
end

-- ok, err
function M.validateRoute(r)
  if type(r) ~= 'table' then return false, 'not a table' end
  if r.format ~= M.FORMAT then return false, 'unknown format ' .. tostring(r.format) end
  if not cleanId(r.id) then return false, 'bad id' end
  if type(r.name) ~= 'string' or r.name == '' then return false, 'no name' end
  if r.type ~= 'sprint' and r.type ~= 'circuit' then return false, 'bad type' end
  if type(r.checkpoints) ~= 'table' or #r.checkpoints < 2 then return false, 'needs at least two checkpoints' end
  for i, g in ipairs(r.checkpoints) do
    if type(g.lat) ~= 'number' or type(g.lon) ~= 'number' then
      return false, 'checkpoint ' .. i .. ' is missing lat or lon'
    end
    if M.normalHeading(g.heading) == nil then
      return false, 'checkpoint ' .. i .. ' has a bad heading'
    end
  end
  return true
end

-- All valid routes (bad files are skipped and logged).
function M.listRoutes()
  local out = {}
  for _, path in ipairs(io_().list(M.ROOT .. 'routes/')) do
    local r = io_().read(path)
    local ok, err = M.validateRoute(r)
    if ok then
      out[#out + 1] = withDefaults(r)
    elseif rawget(_G, 'log') then
      log('W', 'earthTimeTrial', 'Skipping route file ' .. tostring(path) .. ': ' .. tostring(err))
    end
  end
  return out
end

function M.loadRoute(id)
  id = cleanId(id)
  if not id then return nil end
  local r = io_().read(routePath(id))
  if M.validateRoute(r) then return withDefaults(r) end
end

function M.saveRoute(route)
  local ok, err = M.validateRoute(route)
  if not ok then return false, err end
  io_().write(routePath(route.id), withDefaults(route))
  return true
end

function M.renameRoute(id, name)
  local r = M.loadRoute(id)
  if not r or type(name) ~= 'string' or name == '' then return false end
  r.name = name
  return M.saveRoute(r)
end

function M.deleteRoute(id)
  id = cleanId(id)
  if not id then return false end
  io_().remove(routePath(id))
  io_().remove(timesPath(id))
  return true
end

function M.loadTimes(id)
  id = cleanId(id)
  local t = id and io_().read(timesPath(id))
  if type(t) ~= 'table' or t.format ~= M.FORMAT then
    t = { format = M.FORMAT, routeId = id, best = {}, history = {} }
  end
  t.best = t.best or {}
  t.history = t.history or {}
  return t
end

function M.bestFor(routeId, vehicle)
  return M.loadTimes(routeId).best[vehicle]
end

-- Pure: add a finished run to a times table.
-- run: { vehicle, config, total, splits, date, bestLap } (bestLap: the run's
-- fastest lap, circuits only). Returns isPB, previousBest, isLapPB,
-- previousBestLap. The fastest lap is kept apart from the best run
-- (times.bestLap[vehicle] = { time, date, config }), since it can come from a
-- slower run. Older files have no bestLap: that just means no previous one.
function M.applyRun(times, run)
  local prev = times.best[run.vehicle]
  local isPB = (prev == nil) or (run.total < prev.total)
  if isPB then
    times.best[run.vehicle] = { total = run.total, splits = run.splits, date = run.date, config = run.config }
  end
  local isLapPB, prevLap = false, nil
  if type(run.bestLap) == 'number' then
    prevLap = type(times.bestLap) == 'table' and times.bestLap[run.vehicle] or nil
    if type(prevLap) ~= 'table' or type(prevLap.time) ~= 'number' then prevLap = nil end
    isLapPB = (prevLap == nil) or (run.bestLap < prevLap.time)
    if isLapPB then
      if type(times.bestLap) ~= 'table' then times.bestLap = {} end
      times.bestLap[run.vehicle] = { time = run.bestLap, date = run.date, config = run.config }
    end
  end
  table.insert(times.history, 1, { vehicle = run.vehicle, total = run.total, date = run.date })
  while #times.history > M.HISTORY_CAP do table.remove(times.history) end
  return isPB, prev, isLapPB, prevLap
end

function M.recordRun(routeId, run)
  local times = M.loadTimes(routeId)
  times.routeId = routeId
  local isPB, prev, isLapPB, prevLap = M.applyRun(times, run)
  io_().write(timesPath(routeId), times)
  return isPB, prev, isLapPB, prevLap
end

return M
