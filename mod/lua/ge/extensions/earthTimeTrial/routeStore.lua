-- routeStore: routes and best times as JSON under the user folder, so they
-- survive mod updates.
--
--   settings/earthTimeTrial/routes/<routeId>.json
--   settings/earthTimeTrial/times/<routeId>.json
--   settings/earthTimeTrial/import/<name>.json  (routes to import: transfer.lua)
--
-- and, shipped in the mod, lua/ge/extensions/earthTimeTrial/routes/<name>.json:
-- default routes, imported when the user folder doesn't exist yet (the first
-- time the mod runs, or after it's deleted).
--
-- A route's map (trace.lua), once a clean run has recorded it, is kept in its
-- route file, as `trace`; and the barriers planned along it (barriers.lua),
-- as `barriers`: { planner, build (a dev build's), madeAt, sets = { {cp, type, lat, lon, alt,
-- heading, count, curve}, ... } }, each set a row of barriers keyed to the
-- checkpoint nearest it, its heading the compass way its arrows point (its
-- middle's), curve (optional, a bent row's) the degrees each barrier turns
-- from the one before, clockwise along its arrows.
--
-- File access goes through a small backend (BeamNG's jsonReadFile /
-- jsonWriteFile / FS by default) so tests can swap in an in-memory one.

local M = {}

M.FORMAT = 1
M.ROOT = 'settings/earthTimeTrial/'
M.RECORDS_SHOWN = 50   -- runs the Route Record page lists (the history keeps every one)

local function gameBackend()
  return {
    read = function(path) return jsonReadFile(path) end,
    write = function(path, data) return jsonWriteFile(path, data, true) end,
    -- text as it is (an export, laid out by the app); its folder made first
    writeText = function(path, text)
      local dir = path:match('^(.*)/[^/]*$')
      if dir then pcall(function() if not FS:directoryExists(dir) then FS:directoryCreate(dir, true) end end) end
      return writeFile(path, text) and true or false
    end,
    list = function(dir)
      local out = {}
      for _, p in ipairs(FS:findFiles(dir, '*.json', 0, false, false) or {}) do out[#out + 1] = p end
      return out
    end,
    remove = function(path) if FS:fileExists(path) then FS:removeFile(path) end end,
    dirExists = function(dir) return FS:directoryExists(dir) and true or false end,
    makeDir = function(dir) if not FS:directoryExists(dir) then FS:directoryCreate(dir, true) end end,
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
-- A route's barriers (the sets a clean run planned), if made by this planner
-- version and build; else nil and why not (for the log). build: a dev
-- build's version (a plan made by a dev build is only used by that build,
-- so each test build plans again without the planner version going up),
-- nil in a release (which doesn't use a dev build's plan). anyBuild: any
-- build's plan by this planner will do (a dev build not debugging them).
function M.routeBarriers(route, planner, build, anyBuild)
  local b = type(route) == 'table' and route.barriers
  if b == nil then return nil, 'none yet' end
  if type(b) ~= 'table' or type(b.sets) ~= 'table' then return nil, 'unreadable' end
  if b.planner ~= planner then return nil, 'planned by version ' .. tostring(b.planner) end
  if b.build ~= build and not anyBuild then
    return nil, b.build and ('planned by build ' .. tostring(b.build)) or 'planned by a release'
  end
  return b
end

-- Give a route its barriers' sets, as planned now by that planner version
-- (and build: a dev build's version, nil in a release). The caller saves
-- the route.
function M.setBarriers(route, sets, planner, build)
  route.barriers = { planner = planner, build = build, madeAt = M.isoNow(), sets = sets }
end

-- TEMP migration (remove later): where route maps used to be kept
local function tracePath(id) return M.ROOT .. 'traces/' .. id .. '.json' end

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

-- The kinds of checkpoint a route can use (cpType), by number as stored:
-- 1 Simple, upright cylinders passed from any direction; 2 Gates, lines
-- across the road square to each checkpoint's heading, drawn with the
-- game's race markers (DESIGN.md section 6.5).
M.CP_TYPES = { [1] = 'Simple', [2] = 'Gates' }
M.DEFAULT_CP_TYPE = 1   -- a route without one (saved before cpType) is Simple
M.CP_GATES = 2
M.NEW_ROUTE_CP_TYPE = M.CP_GATES   -- what Create Route starts with

-- Fill in defaults in a valid route: its cpType (1 if missing, as in routes
-- saved before it, and written so on their next save), and every checkpoint
-- a heading in range.
local function withDefaults(r)
  if r.cpType == nil then r.cpType = M.DEFAULT_CP_TYPE end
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
  if r.cpType ~= nil and not M.CP_TYPES[r.cpType] then return false, 'unknown cpType ' .. tostring(r.cpType) end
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

-- Pure: a name for a new route (an import) that none of `names` has (A and
-- a count the same either way). Taken: the same name with the next count,
-- " (2)", " (3)", ... after the highest there is; a name that already ends
-- in a count has it replaced, not another added ("Turini (2)" -> "Turini
-- (3)", never "Turini (2) (2)").
function M.uniqueName(name, names)
  local taken = {}
  for _, n in ipairs(names) do taken[n:lower()] = true end
  if not taken[name:lower()] then return name end
  local base = name:match('^(.-) %(%d+%)$') or name
  local top = 1
  local pattern = '^' .. base:lower():gsub('%p', '%%%0') .. ' %((%d+)%)$'
  for n in pairs(taken) do
    local k = tonumber(n:match(pattern))
    if k and k > top then top = k end
  end
  return base .. ' (' .. (top + 1) .. ')'
end

-- The route list's orders, as the app's sort menu lists them.
-- nearest: the start's distance from the car (item.distance); distance: the
-- route's length (item.estimatedDistance); lastDriven: when a run last
-- started (item.lastDriven, ISO), most recent first; name: A to Z; type:
-- circuits, then sprints (A to Z by type).
M.SORTS = { 'nearest', 'distance', 'lastDriven', 'name', 'type' }

local function sortKey(item, by)
  if by == 'nearest' then return item.distance end
  if by == 'distance' then return item.estimatedDistance end
  if by == 'lastDriven' then return item.lastDriven end
  if by == 'type' then return item.type end
end

-- Pure: order route list items in place by `by` (one of M.SORTS), reversed
-- when desc. Ascending is the first in the list above: nearest, shortest,
-- most recently driven, A, circuit. A route with nothing to sort by (no distance with
-- no car, a route saved before estimatedDistance, one never driven) goes
-- last either way; ties go by name, A to Z.
function M.sortList(list, by, desc)
  table.sort(list, function(a, b)
    local ka, kb = sortKey(a, by), sortKey(b, by)
    if ka ~= nil and kb ~= nil and ka ~= kb then
      local less = ka < kb
      if by == 'lastDriven' then less = not less end   -- a later time first
      if desc then return not less end
      return less
    end
    if (ka == nil) ~= (kb == nil) then return ka ~= nil end
    local na, nb = a.name:lower(), b.name:lower()
    if na ~= nb then
      if by == 'name' and desc then return na > nb end
      return na < nb
    end
    return a.id < b.id
  end)
  return list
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

-- Forget a route's times: its bests, splits and run history (an edited
-- route's checkpoints no longer match them).
function M.clearTimes(id)
  id = cleanId(id)
  if not id then return false end
  io_().remove(timesPath(id))
  return true
end

-- A route's map (trace.lua's finish, recorded on its first clean run), or
-- nil and why not (for the log).
function M.routeTrace(route)
  local t = type(route) == 'table' and route.trace
  if t == nil then return nil, 'none yet' end
  if type(t) ~= 'table' then return nil, 'unreadable' end
  if type(t.points) ~= 'table' then return nil, 'no points' end
  return t
end

-- Give a route its map (trace.lua's finish), as recorded now. The caller
-- saves the route.
function M.setTrace(route, t)
  local data = { recordedAt = M.isoNow() }
  for k, v in pairs(t) do data[k] = v end
  route.trace = data
end

-- TEMP migration (remove later): move route maps from their own files
-- (traces/<routeId>.json) into their route files. Returns how many moved.
function M.migrateTraces()
  local moved = 0
  for _, path in ipairs(io_().list(M.ROOT .. 'routes/')) do
    local r = io_().read(path)
    if M.validateRoute(r) then
      local old = io_().read(tracePath(r.id))
      if type(old) == 'table' then
        if r.trace == nil and type(old.points) == 'table' then
          old.format, old.routeId = nil, nil
          r.trace = old
          io_().write(routePath(r.id), withDefaults(r))
          moved = moved + 1
        end
        io_().remove(tracePath(r.id))
      end
    end
  end
  return moved
end

-- Routes to import from files (exported routes, as JSON), listed in Create
-- Route's Import. (Where the routes shipped with the mod will go is to be
-- decided: this folder for now.)
M.IMPORT_DIR = M.ROOT .. 'import/'

-- A file name there that's safe to read: just a name (no folders, nothing
-- leading out of the folder), ending .json. Any other characters will do
-- ("Bridal Veil Descent, Colorado.json").
local function cleanImportName(name)
  if type(name) ~= 'string' or not name:match('%.json$') or name:find('[/\\:%c]') or name:find('%.%.')
      or name:sub(1, 1) == '.' then
    return nil
  end
  return name
end

-- The names of the JSON files in a folder, A to Z.
local function jsonFiles(dir)
  local out = {}
  for _, path in ipairs(io_().list(dir)) do
    local name = path:match('([^/]+)$')
    if cleanImportName(name) then out[#out + 1] = name end
  end
  table.sort(out, function(a, b) return a:lower() < b:lower() end)
  return out
end

local function readJson(dir, name)
  name = cleanImportName(name)
  if not name then return nil, 'Not an import file' end
  local data = io_().read(dir .. name)
  if type(data) ~= 'table' then return nil, name .. ' is missing, or not valid JSON' end
  return data
end

-- The import files' names, A to Z.
function M.listImports() return jsonFiles(M.IMPORT_DIR) end

-- An import file's content (a table, from its JSON), or nil and why not.
function M.readImport(name) return readJson(M.IMPORT_DIR, name) end

-- Delete an import file, once its route is imported. Returns whether it
-- could be (a name that's safe to read, as readImport).
function M.removeImport(name)
  name = cleanImportName(name)
  if not name then return false end
  io_().remove(M.IMPORT_DIR .. name)
  return true
end

-- Export's Save to file: the route's JSON, as the app laid it out, in a
-- file named after the route, in the export folder. A name already there
-- gets " (n)" added (uniqueName), so nothing is overwritten.
M.EXPORT_DIR = M.ROOT .. 'export/'
M.FILE_NAME_MAX = 80   -- characters, before .json

-- A route name as a file name: characters Windows doesn't allow in one
-- (and control characters) as "-", no leading dot or trailing dot or
-- space, at most FILE_NAME_MAX characters; "route" if nothing is left.
function M.fileNameFor(name)
  local f = tostring(name or ''):gsub('[%c/\\:%*%?"<>|]', '-')
  f = f:sub(1, M.FILE_NAME_MAX):gsub('^[%s%.]+', ''):gsub('[%s%.]+$', '')
  return f ~= '' and f or 'route'
end

-- Save text as name's export file. Returns the file name (with .json), or
-- nil and why not.
function M.saveExport(name, text)
  if type(text) ~= 'string' or text == '' then return nil, 'Nothing to save' end
  local taken = {}
  for _, path in ipairs(io_().list(M.EXPORT_DIR)) do
    local n = path:match('([^/]+)%.json$')
    if n then taken[#taken + 1] = n end
  end
  local file = M.uniqueName(M.fileNameFor(name), taken) .. '.json'
  local ok = io_().writeText and io_().writeText(M.EXPORT_DIR .. file, text)
  if not ok then return nil, 'Could not save ' .. file end
  return file
end

-- The default routes shipped in the mod (exported routes, as JSON).
M.DEFAULTS_DIR = 'lua/ge/extensions/earthTimeTrial/routes/'

function M.listDefaults() return jsonFiles(M.DEFAULTS_DIR) end
function M.readDefault(name) return readJson(M.DEFAULTS_DIR, name) end

-- Has the mod a user folder yet (settings/earthTimeTrial/)? Not on its first
-- run, or once it's been deleted: then the default routes go in.
function M.userFolderExists()
  local b = io_()
  if b.dirExists then return b.dirExists(M.ROOT:gsub('/$', '')) end
  return #b.list(M.ROOT) > 0
end

-- Make the import folder if it isn't there, so players find it ready to
-- drop files in (on load, after the default routes: making it makes the
-- user folder too).
function M.ensureImportDir()
  local b = io_()
  if b.makeDir then b.makeDir(M.IMPORT_DIR:gsub('/$', '')) end
end

function M.loadTimes(id)
  id = cleanId(id)
  local t = id and io_().read(timesPath(id))
  if type(t) ~= 'table' or t.format ~= M.FORMAT then
    t = { format = M.FORMAT, routeId = id, fastestRun = {}, history = {} }
  end
  t.fastestRun = t.fastestRun or {}
  t.history = t.history or {}
  return t
end

function M.fastestRunFor(routeId, vehicle)
  return M.loadTimes(routeId).fastestRun[vehicle]
end

-- The key records are kept under for a car: its model and config, from the
-- config it was spawned from ("vehicles/bastion/sport_gt_A.pc" ->
-- "bastion/sport_gt_A"), so different configs of a model, and same-named
-- configs of different models, keep separate records. nil when the car's
-- setup isn't a saved config (parts changed and not saved): no record then.
function M.vehicleKey(partConfig)
  if type(partConfig) ~= 'string' then return nil end
  local model, config = partConfig:match('vehicles/([^/]+)/([^/]+)%.pc$')
  if not model or config == '' then return nil end
  return model .. '/' .. config
end

-- The other way: a record key's config file ("bastion/sport_gt_A" ->
-- "vehicles/bastion/sport_gt_A.pc"), and its model and config names, to
-- change to that car. nil for anything not shaped like a key (a model and a
-- config, no path in either).
function M.configPath(key)
  if type(key) ~= 'string' then return nil end
  local model, config = key:match('^([^/\\]+)/([^/\\]+)$')
  if not model or model == '..' or config == '..' or model == '.' or config == '.' then return nil end
  return 'vehicles/' .. model .. '/' .. config .. '.pc', model, config
end

local function addHistory(times, entry)
  table.insert(times.history, 1, entry)
end

-- Pure: add a finished sprint to a times table.
-- run: { vehicle (vehicleKey), name (readable), config, total, splits, date }.
-- Returns isPB, previousBest.
function M.applyRun(times, run)
  local prev = times.fastestRun[run.vehicle]
  local isPB = (prev == nil) or (run.total < prev.total)
  if isPB then
    times.fastestRun[run.vehicle] = { total = run.total, splits = run.splits, date = run.date, config = run.config,
                                name = run.name }
  end
  addHistory(times, { vehicle = run.vehicle, name = run.name, total = run.total, date = run.date })
  return isPB, prev
end

-- The lap record for a vehicle ({ time, date, config }), or nil. Older files
-- have no fastestLap at all: that just means no record.
function M.lapRecord(times, vehicle)
  local r = type(times.fastestLap) == 'table' and times.fastestLap[vehicle] or nil
  if type(r) == 'table' and type(r.time) == 'number' then return r end
end

-- Pure: add one completed hot lap (circuits) to a times table, as it's
-- finished. lap: { vehicle (vehicleKey), name, config, time, date }. History
-- gets a { vehicle, name, lap, date } entry; the vehicle's lap record
-- (times.fastestLap[vehicle]) is replaced if it's faster. Returns isLapRecord,
-- previousRecord.
function M.applyLap(times, lap)
  local prev = M.lapRecord(times, lap.vehicle)
  local isRecord = (prev == nil) or (lap.time < prev.time)
  if isRecord then
    if type(times.fastestLap) ~= 'table' then times.fastestLap = {} end
    times.fastestLap[lap.vehicle] = { time = lap.time, date = lap.date, config = lap.config, name = lap.name }
  end
  addHistory(times, { vehicle = lap.vehicle, name = lap.name, lap = lap.time, date = lap.date })
  return isRecord, prev
end

function M.recordRun(routeId, run)
  local times = M.loadTimes(routeId)
  times.routeId = routeId
  local isPB, prev = M.applyRun(times, run)
  io_().write(timesPath(routeId), times)
  return isPB, prev
end

-- Save one completed hot lap straight away, so a crash or quitting loses at
-- most the lap in progress.
function M.recordLap(routeId, lap)
  local times = M.loadTimes(routeId)
  times.routeId = routeId
  local isRecord, prev = M.applyLap(times, lap)
  io_().write(timesPath(routeId), times)
  return isRecord, prev
end

function M.lapRecordFor(routeId, vehicle)
  return M.lapRecord(M.loadTimes(routeId), vehicle)
end

-- Pure: the Route Record page's figures from a times table. circuit: the
-- route is a circuit (its times are laps). Returns
--   fastest  the fastest of any car ({ time, name, date }), or nil
--   runs  the newest RECORDS_SHOWN times in the history, newest first
--         ({ time, name, date }), or nil if there are none (sprints: run
--         totals; circuits: laps)
function M.recordsOf(times, circuit)
  local fastest
  local from = circuit and times.fastestLap or times.fastestRun
  if type(from) == 'table' then
    for vehicle, r in pairs(from) do
      local t = type(r) == 'table' and (circuit and r.time or r.total)
      if type(t) == 'number' and (not fastest or t < fastest.time) then
        fastest = { time = t, name = r.name or vehicle, date = r.date, vehicle = vehicle }
      end
    end
  end
  local runs, total = {}, 0   -- total: every run (a circuit's laps), not only those listed
  for _, h in ipairs(times.history or {}) do
    local t = circuit and h.lap or h.total
    if type(t) == 'number' then
      total = total + 1
      if #runs < M.RECORDS_SHOWN then runs[#runs + 1] = { time = t, name = h.name or h.vehicle, date = h.date, vehicle = h.vehicle } end
    end
  end
  return { fastest = fastest, runs = #runs > 0 and runs or nil, total = total }
end

return M
