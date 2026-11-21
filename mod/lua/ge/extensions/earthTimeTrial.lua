-- Earth Time Trial: time trials on any road BeamNG.Earth streams.
--
-- The GE extension that owns all game logic. The UI app
-- (ui/modules/apps/EarthTimeTrial) sends commands with
-- bngApi.engineLua('extensions.earthTimeTrial.<command>(...)') and shows the
-- state it gets back on the 'EarthTimeTrialState' and 'EarthTimeTrialRoutes'
-- guihooks events.
--
-- Fails safe: without BeamNG.Earth API 1.7+ it shows a message and stays idle.

local M = {}

local geo = require('earthTimeTrial/geo')
local routeStore = require('earthTimeTrial/routeStore')
local recorderMod = require('earthTimeTrial/recorder')
local sessionMod = require('earthTimeTrial/session')
local heights = require('earthTimeTrial/heights')
local orient = require('earthTimeTrial/orient')
local renderer = require('earthTimeTrial/renderer')
local version = require('earthTimeTrial/version')

local TAG = 'earthTimeTrial'
local UI_INTERVAL = 0.1        -- s between HUD updates while driving
local CHECK_INTERVAL = 2       -- s between checks for the API while it's missing

-- mode: 'unavailable' | 'idle' | 'recording' | 'run' (a route is loaded)
local st = {
  mode = 'unavailable',
  reason = nil,
  recorder = nil,
  session = nil,
  route = nil,
  vehicle = nil,       -- model the current session's best times are for
  pendingTeleport = false,
  graphSerial = nil,   -- the road graph's build serial just before "Teleport to start"
  orient = nil,        -- waiting to turn the car after it (orient.lua)
  facingCheck = nil,   -- checking which way the car ended up: {wait, wanted, why}
  message = nil,
  lastResult = nil,
  uiTimer = 0,
  checkTimer = 0,
  altTimer = 0,
  routeCache = nil,    -- list from routeStore, refreshed on demand
}

local function logm(level, msg)
  if rawget(_G, 'log') then log(level, TAG, msg) else print('[' .. TAG .. '] ' .. msg) end
end

-- ---------------------------------------------------------------------------
-- Game helpers
-- ---------------------------------------------------------------------------

local function playerVehicle()
  local f = rawget(_G, 'getPlayerVehicle')
  if f then return f(0) end
  local be_ = rawget(_G, 'be')
  return be_ and be_:getPlayerVehicle(0)
end

local function vehicleModel(veh)
  if not veh then return nil end
  local ok, model = pcall(function() return veh:getJBeamFilename() end)
  return ok and model or nil
end

local function vehicleConfig(veh)
  local ok, cfg = pcall(function() return veh.partConfig end)
  return ok and cfg or nil
end

local function carState(veh)
  local p = veh:getPosition()
  local v = veh:getVelocity()
  return { x = p.x, y = p.y, z = p.z }, math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
end

-- The car's footprint for checkpointDetector.crossing: its bounding box seen
-- from above, relative to its position. nil if the game can't say.
local function carShape(veh, pos)
  local ok, shape = pcall(function()
    local d = veh:getDirectionVector()
    local fl = math.sqrt(d.x * d.x + d.y * d.y)
    if fl < 1e-6 then return nil end
    local fx, fy = d.x / fl, d.y / fl
    local rx, ry = fy, -fx
    local box = veh:getSpawnWorldOOBB()
    local c, h = box:getCenter(), box:getHalfExtents()
    -- the box's extent along the car's forward and right directions, whichever
    -- way its axes are numbered
    local hl, hw = 0, 0
    for i, half in ipairs({ h.x, h.y, h.z }) do
      local a = box:getAxis(i - 1)
      hl = hl + math.abs((a.x * fx + a.y * fy) * half)
      hw = hw + math.abs((a.x * rx + a.y * ry) * half)
    end
    return { dx = c.x - pos.x, dy = c.y - pos.y, fwd = { x = fx, y = fy }, halfLength = hl, halfWidth = hw }
  end)
  if ok then return shape end
end

local function createdWith()
  local game = rawget(_G, 'beamng_versiond') or rawget(_G, 'beamng_version')
  return { mod = version.mod, game = game, earth = geo.earthVersion() }
end

local function notify(text, seconds)
  geo.notify(text, seconds)
  st.message = text
end

-- ---------------------------------------------------------------------------
-- UI state
-- ---------------------------------------------------------------------------

local function checkpointDistanceInfo(lat, lon)
  local pose = geo.pose()
  if not pose or not pose.lat then return nil end
  local d = geo.distance(pose.lat, pose.lon, lat, lon)
  local b = geo.bearing(pose.lat, pose.lon, lat, lon)
  return { distance = d, bearing = b, compass = geo.compass(b) }
end

local function buildState()
  local s = { mode = st.mode, reason = st.reason, message = st.message, version = version.mod }
  if st.mode == 'recording' and st.recorder then
    s.recorder = { checkpoints = st.recorder.checkpoints }
  elseif st.mode == 'run' and st.session then
    s.route = { id = st.route.id, name = st.route.name, type = st.route.type, laps = st.route.laps,
                checkpoints = #st.route.checkpoints }
    s.run = st.session:snapshot()
    s.run.vehicle = st.vehicle
    -- once finished: whether it beat the best, and the bests it was up against
    -- (best: the previous best run; bestLap / prevBestLap: circuits only)
    s.run.isPB = st.lastResult and st.lastResult.isPB
    s.run.best = st.lastResult and st.lastResult.prevBest
    s.run.isLapPB = st.lastResult and st.lastResult.isLapPB
    s.run.bestLap = st.lastResult and st.lastResult.bestLap
    s.run.prevBestLap = st.lastResult and st.lastResult.prevBestLap
    local ci = st.session:nextCheckpointIndex()
    local veh = playerVehicle()
    if ci and veh then
      local f = st.session:checkpointFrame(ci)
      if f then
        local pos = carState(veh)
        local dx, dy = f.pos.x - pos.x, f.pos.y - pos.y
        s.run.nextDistance = math.sqrt(dx * dx + dy * dy)
      end
    end
    if s.run.state == 'approach' or s.run.state == 'cancelled' then
      local g = st.route.checkpoints[1]
      s.run.toStart = checkpointDistanceInfo(g.lat, g.lon)
    end
  end
  return s
end

local function pushState()
  st.uiTimer = 0
  if rawget(_G, 'guihooks') then guihooks.trigger('EarthTimeTrialState', buildState()) end
end

local function pushRoutes()
  local pose = geo.pose()
  local list = {}
  for _, r in ipairs(routeStore.listRoutes()) do
    local g = r.checkpoints[1]
    local item = { id = r.id, name = r.name, type = r.type, laps = r.laps, checkpoints = #r.checkpoints }
    if pose and pose.lat then item.distance = geo.distance(pose.lat, pose.lon, g.lat, g.lon) end
    list[#list + 1] = item
  end
  table.sort(list, function(a, b)
    if a.distance and b.distance then return a.distance < b.distance end
    if a.distance or b.distance then return a.distance ~= nil end
    return a.name:lower() < b.name:lower()
  end)
  if rawget(_G, 'guihooks') then guihooks.trigger('EarthTimeTrialRoutes', list) end
end

-- ---------------------------------------------------------------------------
-- Availability
-- ---------------------------------------------------------------------------

local function checkAvailable()
  local ok, why = geo.isAvailable()
  if ok and st.mode == 'unavailable' then
    st.mode, st.reason = 'idle', nil
    logm('I', 'BeamNG.Earth API ' .. table.concat({ geo.apiVersion() }, '.') .. ' found')
    pushState()
  elseif not ok and st.mode ~= 'unavailable' then
    st.mode, st.reason = 'unavailable', why
    st.session, st.recorder, st.route = nil, nil, nil
    pushState()
  elseif not ok then
    st.reason = why
  end
  return ok
end

local function guard()
  if st.mode == 'unavailable' then
    notify(st.reason or 'BeamNG.Earth is not available')
    pushState()
    return false
  end
  return true
end

-- ---------------------------------------------------------------------------
-- Commands from the UI
-- ---------------------------------------------------------------------------

function M.requestState()
  checkAvailable()
  pushState()
  if st.mode ~= 'unavailable' then pushRoutes() end
end

function M.requestRoutes()
  if guard() then pushRoutes() end
end

-- Route creation -----------------------------------------------------------

function M.newRoute()
  if not guard() then return end
  st.session, st.route = nil, nil
  st.recorder = recorderMod.new()
  st.mode = 'recording'
  st.message = nil
  pushState()
end

function M.cancelRecording()
  if st.mode ~= 'recording' then return end
  st.recorder = nil
  st.mode = 'idle'
  st.message = nil
  pushState()
end

function M.addCheckpointFromCar()
  if st.mode ~= 'recording' then return end
  local g, err = st.recorder:addFromCar(geo.pose())
  st.message = err
  pushState()
  return g
end

function M.addCheckpointFromGps()
  if st.mode ~= 'recording' then return end
  local g, err = st.recorder:addFromGps(geo.gps())
  st.message = err
  pushState()
  return g
end

function M.undoCheckpoint()
  if st.mode ~= 'recording' then return end
  st.recorder:undo()
  st.message = nil
  pushState()
end

function M.setCheckpointWidth(i, w)
  if st.mode ~= 'recording' then return end
  st.recorder:setWidth(i, w)
  pushState()
end

function M.saveRoute(name, circuit, laps)
  if st.mode ~= 'recording' then return end
  local route, err = st.recorder:build({
    name = name, circuit = circuit, laps = laps,
    id = routeStore.newId(), createdAt = routeStore.isoNow(), createdWith = createdWith(),
  })
  if not route then
    st.message = err
    pushState()
    return
  end
  local ok, serr = routeStore.saveRoute(route)
  if not ok then
    st.message = 'Could not save: ' .. tostring(serr)
    pushState()
    return
  end
  notify('Route saved: ' .. route.name)
  st.recorder = nil
  st.mode = 'idle'
  pushState()
  pushRoutes()
end

-- Route list ------------------------------------------------------------------

function M.renameRoute(id, name)
  if not guard() then return end
  routeStore.renameRoute(id, name)
  pushRoutes()
end

function M.deleteRoute(id)
  if not guard() then return end
  if st.route and st.route.id == id then M.closeRoute() end
  routeStore.deleteRoute(id)
  pushRoutes()
end

-- Running -------------------------------------------------------------------------

-- Turning the car after "Teleport to start" -------------------------------------
-- Wait for the game's road graph of the new place, then turn the car along
-- the road towards the first checkpoint, or the start -> checkpoint 1
-- direction where that's doubtful (orient.lua). A moment later it logs which
-- way it meant to face and which way the car reports (beamng.log only), so it
-- can be checked if it goes wrong.

local FACING_TEXT = {
  road = 'along the road',
  offRoad = 'start to checkpoint 1 (not on a road)',
  junction = 'start to checkpoint 1 (junction)',
  noGraph = 'start to checkpoint 1 (no road map yet)',
}

local function mapModule() return rawget(_G, 'map') end

local function graphSerial()
  local m = mapModule()
  if not m or not m.getMap then return nil end
  local ok, g = pcall(m.getMap)
  return ok and type(g) == 'table' and g.buildSerial or nil
end

-- The game's AI road graph, as orient.lua wants it.
local function roadGraph()
  local m, vec3_ = mapModule(), rawget(_G, 'vec3')
  if not m or not vec3_ then return nil end
  local function nodes()
    local ok, g = pcall(m.getMap)
    return ok and type(g) == 'table' and g.nodes or {}
  end
  return {
    closestRoad = function(p, r)
      local ok, a, b, d = pcall(m.findClosestRoad, vec3_(p.x, p.y, p.z or 0), r)
      if ok then return a, b, d end
    end,
    node = function(id)
      local n = nodes()[id]
      if not n or not n.pos then return nil end
      return { pos = { x = n.pos.x, y = n.pos.y, z = n.pos.z }, radius = n.radius }
    end,
    linkCount = function(id)
      local ok, c = pcall(m.getNodeLinkCount, id)
      return ok and c or 0
    end,
    path = function(a, b) return m.getPath(a, b, nil, 1e4) end,
  }
end

-- Compass heading (degrees from true north) of a game direction at a point.
local function compassOf(p, dir)
  local lat1, lon1 = geo.toGeo(p)
  local lat2, lon2 = geo.toGeo({ x = p.x + dir.x * 10, y = p.y + dir.y * 10, z = p.z })
  if not lat1 or not lat2 then return nil end
  return geo.bearing(lat1, lon1, lat2, lon2)
end

-- Turn the player's car to a game direction where it stands, the way
-- BeamNG.Earth sets the car down after its own teleport.
local function faceDir(dir)
  local veh = playerVehicle()
  local spawn_, vec3_, quatFromDir_ = rawget(_G, 'spawn'), rawget(_G, 'vec3'), rawget(_G, 'quatFromDir')
  if not veh or not spawn_ or not vec3_ or not quatFromDir_ then return false end
  local ok, err = pcall(function()
    local p = veh:getPosition()
    spawn_.safeTeleport(veh, vec3_(p.x, p.y, p.z), quatFromDir_(vec3_(dir.x, dir.y, 0), vec3_(0, 0, 1)),
      nil, nil, false, nil, true)
  end)
  if not ok then logm('W', 'Could not turn the car: ' .. tostring(err)) end
  return ok
end

local function cancelOrient()
  st.orient, st.facingCheck = nil, nil
end

local function startOrient()
  if not st.route then return end
  st.orient = orient.newJob(st.graphSerial)
  st.facingCheck = nil
  st.message = 'Turning the car to face the road...'
  pushState()
end

local function finishOrient(result)
  st.orient = nil
  local veh = playerVehicle()
  local route = st.route
  if not veh or not route then return end
  local p = veh:getPosition()
  local car = { x = p.x, y = p.y, z = p.z }
  local c0, c1 = route.checkpoints[1], route.checkpoints[2]
  local start = geo.toGame(c0.lat, c0.lon, c0.alt or 0)
  local cp1 = geo.toGame(c1.lat, c1.lon, c1.alt or 0)
  if not start or not cp1 then return end
  local dir, why
  if result == 'rebuilt' then
    local graph = roadGraph()
    if graph then dir, why = orient.choose(graph, car, start, cp1) end
  end
  if not dir then dir, why = orient.fallback(car, start, cp1), 'noGraph' end
  faceDir(dir)
  st.facingCheck = { wait = 1.0, wanted = compassOf(car, dir), why = why }
  logm('I', string.format('Turning the car: %s, %s degrees', why, tostring(st.facingCheck.wanted)))
  -- TEMPORARY: save the heading the car was turned to as the start's, to set
  -- headings on existing test routes. Remove once they have them.
  local h = st.facingCheck.wanted and routeStore.normalHeading(math.floor(st.facingCheck.wanted * 10 + 0.5) / 10)
  if h then
    route.checkpoints[1].heading = h
    local ok, err = routeStore.saveRoute(route)
    logm('I', string.format('TEMPORARY: start heading of %s set to %.1f degrees%s', route.name, h,
      ok and '' or (' (not saved: ' .. tostring(err) .. ')')))
  end
end

-- A moment after turning: log what was wanted and what the car reports, and
-- tell the player what to do next.
local function reportFacing()
  local c = st.facingCheck
  st.facingCheck = nil
  local pose = geo.pose()
  local got = pose and pose.heading
  logm('I', string.format('Facing %s: wanted %s, car %s',
    FACING_TEXT[c.why] or c.why,
    c.wanted and string.format('%.0f deg', c.wanted) or '?',
    got and string.format('%.0f deg', got) or '?'))
  st.message = nil
  notify('Drive into the start checkpoint, stop and press Start', 4)
  pushState()
end

local function startSession(route)
  local veh = playerVehicle()
  st.vehicle = vehicleModel(veh)
  local best = st.vehicle and routeStore.bestFor(route.id, st.vehicle)
  st.route = route
  st.lastResult = nil
  st.session = sessionMod.new(route, geo, { best = best })
  st.mode = 'run'
end

function M.loadRoute(id)
  if not guard() then return end
  local route = routeStore.loadRoute(id)
  if not route then
    notify('That route could not be loaded')
    pushRoutes()
    return
  end
  st.recorder = nil
  st.message = nil
  cancelOrient()
  startSession(route)
  pushState()
end

function M.closeRoute()
  cancelOrient()
  st.session, st.route, st.lastResult = nil, nil, nil
  st.pendingTeleport = false
  if st.mode == 'run' then st.mode = 'idle' end
  st.message = nil
  pushState()
  pushRoutes()
end

function M.navigateToStart()
  if not st.route then return end
  local g = st.route.checkpoints[1]
  local ok, why = geo.gpsSet(g.lat, g.lon, st.route.name .. ' (start)')
  notify(ok and 'GPS set to the start' or ('Could not set the GPS: ' .. tostring(why)))
  pushState()
end

function M.teleportToStart()
  if not st.route then return end
  cancelOrient()
  -- the road graph's serial before the teleport: its graph of the new place
  -- has a new one (until then it's still the old place's)
  local serial = graphSerial()
  local g = st.route.checkpoints[1]
  local ok, why = geo.teleport(g.lat, g.lon, st.route.name .. ' (start)')
  if ok then
    st.graphSerial = serial
    st.pendingTeleport = true
    st.message = 'Teleporting to the start...'
  else
    notify('Could not teleport: ' .. tostring(why))
  end
  pushState()
end

function M.start()
  if st.session and st.session:start() then pushState() end
end

function M.restart()
  if st.session then
    st.lastResult = nil
    st.session:restart()
    pushState()
  end
end

function M.abort()
  if st.session and st.session:cancel('abort') then pushState() end
end

-- ---------------------------------------------------------------------------
-- Session events
-- ---------------------------------------------------------------------------

local CANCEL_TEXT = {
  reset = 'Run cancelled: vehicle reset',
  vehicle = 'Run cancelled: vehicle changed',
  teleport = 'Run cancelled: teleported',
  abort = 'Run aborted',
  jump = 'Run cancelled: the car jumped',
}

local function onFinished()
  local res = st.session.result
  local veh = playerVehicle()
  local model = vehicleModel(veh) or st.vehicle or 'unknown'
  local bestLap
  for _, t in ipairs(res.lapTimes or {}) do
    if not bestLap or t < bestLap then bestLap = t end
  end
  local isPB, prev, isLapPB, prevLap = routeStore.recordRun(st.route.id, {
    vehicle = model,
    config = vehicleConfig(veh),
    total = res.total,
    splits = res.splits,
    bestLap = bestLap,
    date = routeStore.isoNow(),
  })
  st.lastResult = { isPB = isPB, prevBest = prev, isLapPB = isLapPB, prevBestLap = prevLap, bestLap = bestLap }
  if isPB then
    -- later runs this session compare against the new best
    st.session.best = { splits = res.splits, total = res.total }
  end
end

local function handleEvents()
  for _, e in ipairs(st.session:popEvents()) do
    if e.event == 'finished' then
      onFinished()
    elseif e.event == 'cancelled' then
      notify(CANCEL_TEXT[e.reason] or 'Run cancelled', 3)
    elseif e.event == 'falseStart' then
      notify('False start: press Start to try again', 3)
    elseif e.event == 'go' then
      st.message = nil
    end
    pushState()
  end
end

-- Checkpoints saved from GPS have no altitude until the car comes near, and a
-- saved altitude that doesn't fit the car's is measured again (heights.lua).
-- Measure down from just above the car, and save the route when it changes.
local function fillAltitudes(carPos)
  local pose = geo.pose()
  if not pose or not pose.lat or not st.route then return end
  local car = { lat = pose.lat, lon = pose.lon, alt = pose.alt }
  local changed = heights.update(st.route, car, geo.distance, function(c)
    return geo.groundAlt(c.lat, c.lon, carPos.z + heights.CAST_ABOVE)
  end)
  if changed then
    routeStore.saveRoute(st.route)
    st.session:invalidate()
  end
end

-- ---------------------------------------------------------------------------
-- Game hooks
-- ---------------------------------------------------------------------------

function M.onExtensionLoaded()
  logm('I', 'Earth Time Trial ' .. tostring(version.mod) .. ' loaded')
  checkAvailable()
end

function M.onUpdate(dtReal, dtSim, _dtRaw)
  if st.mode == 'unavailable' then
    st.checkTimer = st.checkTimer + dtReal
    if st.checkTimer >= CHECK_INTERVAL then
      st.checkTimer = 0
      checkAvailable()
    end
    return
  end

  local veh = playerVehicle()
  if not veh then return end

  if st.mode == 'recording' then
    if geo.ready() then
      local frames = {}
      for i, g in ipairs(st.recorder.checkpoints) do
        local pos = geo.toGame(g.lat, g.lon, g.alt or 0)
        if pos then frames[#frames + 1] = { pos = pos, width = g.width, needsAlt = g.needsAlt } end
      end
      local carPos = carState(veh)
      renderer.drawRecorder(frames, carPos)
    end
    return
  end

  if st.mode ~= 'run' or not st.session then return end

  -- after "Teleport to start": wait for the road graph, turn the car, report
  if st.orient and geo.ready() then
    local result = orient.step(st.orient, dtReal, graphSerial())
    if result then finishOrient(result) end
  elseif st.facingCheck then
    st.facingCheck.wait = st.facingCheck.wait - dtReal
    if st.facingCheck.wait <= 0 then reportFacing() end
  end

  local pos, speed = carState(veh)
  st.session:update({ pos = pos, speed = speed, dt = dtSim, dtReal = dtReal, shape = carShape(veh, pos) })
  handleEvents()

  if geo.ready() then
    renderer.drawSession(st.session, pos, true)
    st.altTimer = st.altTimer + dtReal
    if st.altTimer >= 1 then
      st.altTimer = 0
      fillAltitudes(pos)
    end
  end

  st.uiTimer = st.uiTimer + dtReal
  if st.uiTimer >= UI_INTERVAL then pushState() end
end

-- BeamNG.Earth hooks (API 1.7) ---------------------------------------------------

function M.onBeamNGEarthRebased(info)
  geo.onRebased(info)
  if st.session then
    st.session:onRebased(info and info.purpose or 'rebase')
    handleEvents()
  end
end

function M.onBeamNGEarthTeleported(_info)
  if st.session then
    st.session:onTeleported()
    handleEvents()
  end
end

function M.onBeamNGEarthWorldReady(_info)
  if st.pendingTeleport then
    st.pendingTeleport = false
    if st.session then startOrient() end
    pushState()
  end
end

-- Game hooks for the cancel rules ------------------------------------------------

function M.onVehicleResetted(vehId)
  local veh = playerVehicle()
  if st.session and veh and veh:getID() == vehId then
    st.session:cancel('reset')
    handleEvents()
  end
end

function M.onVehicleSwitched(_oldId, _newId, _player)
  if st.session then
    st.session:cancel('vehicle')
    handleEvents()
    -- bests are per vehicle model: compare against the new car's from now on
    local veh = playerVehicle()
    st.vehicle = vehicleModel(veh)
    st.session.best = st.vehicle and routeStore.bestFor(st.route.id, st.vehicle)
  end
end

return M
