-- Earth Time Trial: time trials on any road BeamNG.Earth streams.
--
-- The GE extension that owns all game logic. The UI app
-- (ui/modules/apps/EarthTimeTrial) sends commands with
-- bngApi.engineLua('extensions.earthTimeTrial.<command>(...)') and shows the
-- state it gets back on the 'EarthTimeTrialState' and 'EarthTimeTrialRoutes'
-- guihooks events (and, for Import and Export, answers on
-- 'EarthTimeTrialExport', 'EarthTimeTrialExportSaved', 'EarthTimeTrialImport',
-- 'EarthTimeTrialImportFiles' and 'EarthTimeTrialImportFile').
--
-- Fails safe: without BeamNG.Earth API 1.7+ it shows a message and stays idle.

local M = {}

local geo = require('earthTimeTrial/geo')
local routeStore = require('earthTimeTrial/routeStore')
local recorderMod = require('earthTimeTrial/recorder')
local sessionMod = require('earthTimeTrial/session')
local checkpointDetector = require('earthTimeTrial/checkpointDetector')
local roadSnap = require('earthTimeTrial/roadSnap')
local heights = require('earthTimeTrial/heights')
local traceMod = require('earthTimeTrial/trace')
local transfer = require('earthTimeTrial/transfer')
local settings = require('earthTimeTrial/settings')
local renderer = require('earthTimeTrial/renderer')
local raceMarkers = require('earthTimeTrial/raceMarkers')
local barriers = require('earthTimeTrial/barriers')   -- (experimental)
local finishRamp = require('earthTimeTrial/finishRamp')
local cutscene = require('earthTimeTrial/cutscene')
local minimapMarks = require('earthTimeTrial/minimapMarks')
local version = require('earthTimeTrial/version')
-- a dev build (any version but a release's X.Y.Z): the dev settings show and apply
local DEV = settings.isDevVersion(version.mod)
-- the build a route's stored barriers must be planned by while debugging
-- them in a dev build: its own version (each test build plans them again)
local PLAN_BUILD = DEV and tostring(version.mod) or nil
-- The planner version and build a route's stored barriers must be planned
-- by, and new ones are stored as, and whether any build's plan by that
-- planner will do (routeStore.routeBarriers):
--  - a dev build set to plan as a release (devBarrierPlanner): that
--    version's and none, as that release would (to map routes for it
--    before it's out);
--  - a dev build debugging the barriers (devBarrierDebug): this planner's
--    and this build's, so each test build plans them again;
--  - otherwise this planner's and none, as a release; a dev build also
--    takes this planner's plan from any build, not planning again each one.
local function planAs()
  local v = settings.devGet('devBarrierPlanner', DEV)
  if type(v) == 'number' and v >= 1 then return v, nil end
  if settings.devGet('devBarrierDebug', DEV) then return barriers.PLANNER, PLAN_BUILD end
  return barriers.PLANNER, nil, DEV
end

-- Barriers only on a Gate route (its cpType; a route without one is
-- Simple): planned, kept and stood on none other.
local function gatesRoute(cpType)
  return (cpType or routeStore.DEFAULT_CP_TYPE) == routeStore.CP_GATES
end

local TAG = 'earthTimeTrial'
local UI_INTERVAL = 0.1        -- s between HUD updates while driving
local CAR_WAIT = 15            -- s Restart with a record's car waits for the new car to spawn, before teleporting anyway
local CAR_SWAP_DELAY = 0.5     -- s the loading icon is up before the car's replaced (the UI draws it a while after it's asked)
local CAR_PING_EVERY = 0.25    -- s between asking the replaced car's vehicle Lua whether it's running yet
local DELTA_SHOW = 3           -- s (real time) a checkpoint's delta shows in place of the timer
local GO_SHOW = 1              -- s (real time) "GO!" shows over the screen after the countdown
local PB_SHOW = 2              -- s (real time) "PB!" shows over the screen after a sprint's new best
local BARRIERS_AFTER = cutscene.SIDE_AFTER + cutscene.SIDE_SHOT   -- s (real time) the barriers stay after a sprint's finish: its finish cutscene's length
local ROUTES_REFRESH = 5       -- s between refreshing the route list's distances while it shows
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
  pendingCar = nil,    -- Restart with a record's car: s left waiting for the new car to spawn, then to the start
  turnPending = false, -- turn the car to the start's heading once the world is ready
  ownResetLeft = nil,  -- s to treat a vehicle reset as our own placement's
  cpTeleportPending = false, -- a teleport to a checkpoint: turn the car once the world is ready
  cpTeleportTurnReady = false,
  cpTeleportHeading = nil,
  mapEnd = nil,        -- making a new route: where its map may end (its last checkpoint: trace:endHere)
  gpsSetShown = nil,   -- making a route: whether the app was last told Add from GPS can be pressed
  frozenVehId = nil,   -- the car held still for the countdown (syncFreeze)
  parkHold = false,    -- the car held still where Teleport to start set it down, until it's driven (holdInput)
  holdBase = nil,      -- the car's controls when that hold began: { inputs..., gear }
  gpsSetByRun = false, -- the GPS points at a checkpoint because of the run (clear it after)
  settingsDraft = nil, -- the settings dialog is open: the values as the player has them (unsaved)
  message = nil,
  lastResult = nil,
  uiTimer = 0,
  checkTimer = 0,
  altTimer = 0,
  routeCache = nil,    -- list from routeStore, refreshed on demand
  routesOpen = false,  -- the route list is showing (the list tab)
  helpOpen = false,    -- the help page, over Home (its ? button)
  routeSort = { by = 'nearest', desc = false },  -- the route list's order (its sort menu)
  runExpanded = false, -- a loaded route's panel shows the detailed timing (as last left: settings timesOpen)
  collapsed = false,   -- the home panel's collapse button: only the nav bar shows, until a tab is pressed
  mapOpen = false,     -- the compass tab's course map is open (during a run; settings mapOpen)
  deltaFlash = nil,    -- a checkpoint just passed: { delta, time, left = s to show them }
  goLeft = nil,        -- s left to show "GO!" over the screen
  pbLeft = nil,        -- s left to show "PB!" over the screen (a sprint's new best)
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

local function vehicleConfig(veh)
  local ok, cfg = pcall(function() return veh.partConfig end)
  return ok and cfg or nil
end

-- The car's record key (routeStore.vehicleKey: "bastion/sport_gt_A") and a
-- readable name ("Bastion Sport GT (A)", from the game's vehicle info), or
-- nil when its setup isn't a saved config: no times are recorded then.
local function vehicleIdentity(veh)
  if not veh then return nil end
  local cfg = vehicleConfig(veh)
  local key = routeStore.vehicleKey(cfg)
  if not key then return nil end
  local name
  local cv = rawget(_G, 'core_vehicles')
  if cv and cv.getVehicleDetails then
    local ok, d = pcall(function() return cv.getVehicleDetails(veh:getID()) end)
    if ok and type(d) == 'table' then
      local c, m = d.configs, d.model
      name = (type(c) == 'table' and type(c.Name) == 'string' and c.Name)
        or (type(m) == 'table' and type(m.Name) == 'string' and m.Name) or nil
    end
  end
  return { key = key, name = name or key, config = cfg }
end

-- Read which car is driving (and its records) again.
local function refreshVehicle()
  local id = vehicleIdentity(playerVehicle())
  st.vehicle = id and id.key or nil
  st.vehicleName = id and id.name or nil
  st.vehicleConfig = id and id.config or nil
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

-- Which of the header's tabs is open: 'new' (making a route), 'settings',
-- 'routes' (the list), or nil (just the header). None with a route loaded.
local dropRoute   -- closes the loaded route (defined with closeRoute)
local carWaiting  -- the game's loading icon while the car changes over (defined with raceWith)
local endCutscene -- ends the start cutscene (defined with M.start)
local mapping     -- making a new route: its map as it's made (defined with keepBarriers)
local startFinishShot, endFinishShot, pollFinishShot   -- a sprint finish's slow motion and side-on shot (defined with the cutscene)
local lookCameraBack   -- the car's camera back after looking at a checkpoint (defined with lookAtCheckpoint)

local function currentTab()
  if st.mode == 'recording' then return (st.recorder and st.recorder.editing) and 'edit' or 'new' end
  if st.mode ~= 'idle' then return nil end
  if st.settingsDraft then return 'settings' end
  if st.routesOpen then return 'routes' end
  if st.helpOpen then return 'help' end
  return 'home'   -- the blank home panel: one tab is always open
end

-- Can Add from GPS be pressed? A destination is set on the world map, and it
-- isn't one already added (until a new one is set).
local function gpsAddable()
  local gps = geo.gps()
  if not gps or not gps.lat or not st.recorder then return false end
  return not st.recorder:hasGpsPoint(gps)
end

-- What the app was last told about the GPS, to tell it again when it changes.
local function gpsKey()
  local gps = geo.gps()
  return tostring(gpsAddable()) .. tostring((gps and gps.lat) and true or false)
end

-- The car on a course map (trace.forUi's metres): { x, y, heading } (degrees
-- clockwise from north), or nil.
local function carOnMap(ui)
  local pose = geo.pose()
  if not ui or not pose or not pose.lat then return nil end
  local x, y = traceMod.onMap(ui, pose.lat, pose.lon)
  if not x then return nil end
  local car = { x = x, y = y }
  -- its heading: where a point 10 m ahead of it is, on the globe
  local veh = playerVehicle()
  local ok, d = pcall(function() return veh:getDirectionVector() end)
  if ok and d and (d.x ~= 0 or d.y ~= 0) then
    local p = veh:getPosition()
    local len = math.sqrt(d.x * d.x + d.y * d.y)
    local lat2, lon2 = geo.toGeo({ x = p.x + d.x / len * 10, y = p.y + d.y / len * 10, z = p.z })
    local lat1, lon1 = geo.toGeo({ x = p.x, y = p.y, z = p.z })
    if lat1 and lat2 then car.heading = geo.bearing(lat1, lon1, lat2, lon2) end
  end
  return car
end

-- Editing a route with a recorded map: { length, circuit (its saved type),
-- cpsChanged (its checkpoints no longer as saved) }, else nil.
local function recorderMeasured()
  local ed = st.recorder and st.recorder.editing
  if not ed or not ed.traceLength or not ed.original then return nil end
  local circuit = ed.original.type == 'circuit'
  return { length = ed.traceLength, circuit = circuit, cpsChanged = st.recorder:changesCourse(ed.original, circuit) }
end

-- Editing a saved route: its name and type as saved, whether its
-- checkpoints differ from the saved ones, and whether saving the form as it
-- is would change its course, clearing its times, map and barriers
-- (recorder:changesCourse; { name, circuit, cpsChanged, courseChanged }),
-- else nil. The app compares the name and type with its form itself.
-- While making a route: how far the car is from the last checkpoint in the
-- list, along the ground, to the metre (Create / Edit Route shows it, for
-- even sectors). nil without a checkpoint or a car.
local function lastCheckpointDistance()
  local cps = st.recorder and st.recorder.checkpoints
  local last = cps and cps[#cps]
  local pose = last and geo.pose()
  if not pose or not pose.lat or pose.camera then return nil end
  return math.floor(geo.distance(pose.lat, pose.lon, last.lat, last.lon) + 0.5)
end

-- A checkpoint's edit: how far the car is from it, along the ground, to the
-- metre (a gate's edit shows it). nil without an edit or a car.
local function editDistance()
  local e = st.recorder and st.recorder.edit
  local pt = e and e.point
  local pose = pt and pt.lat and geo.pose()
  if not pose or not pose.lat or pose.camera then return nil end
  return math.floor(geo.distance(pose.lat, pose.lon, pt.lat, pt.lon) + 0.5)
end

-- While making a route: how far the car is from each checkpoint in the list,
-- along the ground, to the metre (the list shows them), and a key for
-- noticing a change. nil without a checkpoint or a car.
local function checkpointDistances()
  local cps = st.recorder and st.recorder.checkpoints
  local pose = cps and #cps > 0 and geo.pose()
  if not pose or not pose.lat or pose.camera then return nil end
  local d = {}
  for i, g in ipairs(cps) do d[i] = math.floor(geo.distance(pose.lat, pose.lon, g.lat, g.lon) + 0.5) end
  return d, table.concat(d, ',')
end

-- While making a route: the leg of it the car is on (between checkpoints i
-- and i + 1; recorder insertionLeg), where the list offers to insert a
-- checkpoint at the car. nil off the route, without a car, or in the free camera.
local function insertionLeg()
  local r = st.recorder
  local pose = r and #r.checkpoints >= 2 and geo.pose()
  if not pose or not pose.lat or pose.camera then return nil end
  return r:insertionLeg(pose.lat, pose.lon, r.form and r.form.circuit)
end

-- A form's kind of checkpoint (routeStore.CP_TYPES), Simple or Gates: one
-- it doesn't know is the default.
local function formCpType(cpType)
  return routeStore.CP_TYPES[cpType] and cpType or routeStore.DEFAULT_CP_TYPE
end

local function savedForm()
  local ed = st.recorder and st.recorder.editing
  local o = ed and ed.original
  if not o then return nil end
  local form = st.recorder.form
  return { name = o.name or '', circuit = o.type == 'circuit', cpsChanged = st.recorder:differsFrom(o),
           courseChanged = st.recorder:changesCourse(o, form and form.circuit or false, formCpType(form and form.cpType)) }
end

local function buildState()
  local s = { mode = st.mode, reason = st.reason, message = st.message, version = version.mod, dev = DEV, tab = currentTab(),
                hideSectors = settings.get('hideSectorTimes'),
              runExpanded = st.runExpanded, routeSort = st.routeSort }
  -- collapsed from the home panel: only while it's what would show
  s.collapsed = (st.collapsed and s.tab == 'home') or nil
  -- the settings dialog (route list only): the unsaved values are kept here,
  -- not only in the app, which the game can recreate (menus, the map)
  if st.settingsDraft and st.mode == 'idle' then
    s.settings = { open = true, draft = st.settingsDraft, saved = settings.all(), ranges = settings.RANGES }
  end
  if st.mode == 'recording' and st.recorder then
    local gps = geo.gps()
    local cpDists, cpDistKey = checkpointDistances()
    s.recorder = { checkpoints = st.recorder.checkpoints, form = st.recorder.form,
                   editing = st.recorder.editing and true or nil,   -- Edit Route, not Create
                   editingId = st.recorder.editing and st.recorder.editing.id or nil,   -- (its Delete)
                   mapping = st.trace and true or nil,   -- a new route: its map being recorded as it's made
                   mapped = st.recorder.editing and st.recorder.editing.original
                     and (st.recorder.editing.original.trace or st.recorder.editing.original.barriers) and true or nil,   -- (its Reset Map)
                   lastCpDistance = lastCheckpointDistance(),   -- m from the car to the last checkpoint
                   insertAfter = insertionLeg(),   -- the leg the car is on, to insert a checkpoint there
                   carDistances = cpDists,   -- m from the car to each checkpoint
                   looking = st.lookCamera and true or nil,   -- a gate's edit: its eye's camera on
                   lookLocked = st.lookLocked ~= false,   -- its padlock: the eye's camera locked on the checkpoint
                   editDistance = editDistance(),   -- m from the car to the checkpoint being edited
                   drawDistance = renderer.MAX_DRAW_DISTANCE,   -- (further: the eye is disabled)
                   -- editing: the kind of checkpoint as saved, for the app's warning on changing it
                   savedCpType = st.recorder.editing and st.recorder.editing.original
                                 and (st.recorder.editing.original.cpType or routeStore.DEFAULT_CP_TYPE) or nil,
                   -- editing: the route as saved, for Save (disabled until something differs)
                   saved = savedForm(),
                   -- editing a mapped route: the length its map measured, while
                   -- its checkpoints are as saved (cpsChanged) and its type too
                   -- (the app checks that, as the player ticks the box)
                   measured = recorderMeasured(),
                   canCircuit = st.recorder:canCircuit(),
                   gpsSet = gpsAddable(),   -- Add from GPS needs a new destination
                   gpsAny = (gps and gps.lat) and true or false,   -- editing: any destination will do
                   edit = st.recorder.edit }
    -- a checkpoint's edit: whether its draft differs (a gate's Update is disabled until it does)
    local e = st.recorder.edit
    if e then e.changed = recorderMod.pointDiffers(e.point, st.recorder.checkpoints[e.index], e.gateHeading) end
    st.gpsSetShown = gpsKey()
    st.insertLegShown = s.recorder.insertAfter
    st.editDistShown = s.recorder.editDistance
    st.cpDistShown = cpDistKey
  elseif st.mode == 'run' and st.session then
    s.route = { id = st.route.id, name = st.route.name, type = st.route.type,
                checkpoints = #st.route.checkpoints }
    -- the checkpoints still without an altitude (indices from 0, the start),
    -- drawn in red on the maps
    local na = {}
    for i, g in ipairs(st.route.checkpoints) do if g.needsAlt then na[#na + 1] = i - 1 end end
    s.route.needsAlt = #na > 0 and na or nil   -- (an empty table would reach the app as {}, not [])
    -- the route map and height graph, on the route's page (not pushed
    -- during a run: it doesn't show then)
    local rs = st.session.state
    if rs == 'approach' or rs == 'cancelled' then s.route.map = st.traceUi end
    -- the compass tab's course map, open during a run: the recorded map, or
    -- straight lines between the checkpoints, and the car on it
    s.mapOpen = st.mapOpen
    if st.mapOpen and (rs == 'staged' or rs == 'running') then
      s.route.map = st.traceUi or st.straightUi
      s.route.carOnMap = carOnMap(s.route.map)
    end
    s.run = st.session:snapshot()
    -- the start cutscene playing (the app hides the UI) and its title
    s.cutscene = st.cutscene and { title = st.route.name, showTitle = st.cutscene.title } or nil
    -- the Route Record page, over the route's page (approach only)
    if st.records and rs == 'approach' then s.records = st.records end
    s.run.vehicle = st.vehicleName
    -- a checkpoint just passed: its delta shows in place of the timer (DELTA_SHOW s)
    s.run.flashDelta = st.deltaFlash and st.deltaFlash.delta or nil
    -- or a reset's time penalty just added (+5.00)
    s.run.flashPenalty = st.deltaFlash and st.deltaFlash.penalty or nil
    -- and for as long, its split (sprint) or sector (circuit) time in the footer
    s.run.flashTime = st.deltaFlash and st.deltaFlash.time or nil
    -- (a lap record at the line: purple)
    s.run.flashRecord = st.deltaFlash and st.deltaFlash.record or nil
    -- the countdown over the screen: 3, 2, 1, then "GO!" for GO_SHOW s
    s.run.showGo = (st.goLeft and st.session.state == 'running') or nil
    -- and "PB!" for PB_SHOW s at the finish of a sprint that set a new best
    s.run.showPB = (st.pbLeft and st.session.state == 'finished') or nil
    -- a setup that isn't a saved config: its times aren't recorded
    s.run.unrecorded = st.vehicle == nil
    -- the route has no map yet: this run records it, if it's clean
    s.run.recordingMap = (st.session.state == 'staged' and not st.traceUi) or st.trace ~= nil or nil
    -- mapped, but no plan of the barriers kept yet (or one by an older
    -- planner): this run plans them (staged: it will, once it starts)
    s.run.planningBarriers = not s.run.recordingMap and (barriers.recording()
      or (st.session.state == 'staged' and gatesRoute(st.route.cpType)
        and select(2, routeStore.routeBarriers(st.route, planAs())) ~= nil)) or nil
    -- once finished: whether it set a record, and the record it was up against
    -- (sprint: isPB, fastestRun = the previous fastest run; circuit: isLapPB,
    -- fastestLap = this run's fastest lap, prevFastestLap = the lap record when
    -- the run began)
    s.run.isPB = st.lastResult and st.lastResult.isPB
    s.run.fastestRun = st.lastResult and st.lastResult.prevFastestRun
    s.run.isLapPB = st.lastResult and st.lastResult.isLapPB
    s.run.fastestLap = st.lastResult and st.lastResult.fastestLap
    s.run.prevFastestLap = st.lastResult and st.lastResult.prevFastestLap
    -- hot lapping: the lap record as it stood when this run began (nil if none)
    s.run.lapRecordAtStart = st.lapRecord and st.lapRecord.time
    local ci = st.session:nextCheckpointIndex()
    local veh = playerVehicle()
    if ci and veh then
      local f = st.session:checkpointFrame(ci)
      if f then
        local pos = carState(veh)
        local dx, dy = f.pos.x - pos.x, f.pos.y - pos.y
        s.run.nextDistance = math.sqrt(dx * dx + dy * dy)
        -- for the compass: which way the checkpoint is from where the car
        -- points, in degrees (0 ahead, + to the right)
        local ok, d = pcall(function() return veh:getDirectionVector() end)
        if ok and d and (d.x ~= 0 or d.y ~= 0) then
          s.run.nextBearing = math.deg(math.atan2(dx * d.y - dy * d.x, dx * d.x + dy * d.y))
        end
      end
    end
    if s.run.state == 'approach' or s.run.state == 'cancelled' then
      local g = st.route.checkpoints[1]
      s.run.toStart = checkpointDistanceInfo(g.lat, g.lon)
    end
  end
  return s
end

-- The panel the app shows for a state: the mode, the tab, Route Records, and
-- the run's page (the route page, cancelled, or the timing table).
local function panelOf(s)
  local run = s.run and s.run.state
  if run == 'staged' or run == 'running' or run == 'finished' then run = 'timing' end
  return table.concat({ tostring(s.mode), tostring(s.tab), s.records and 'records' or '', tostring(run) }, '|')
end

local function pushState()
  st.uiTimer = 0
  local s = buildState()
  -- a status message belongs to the panel it was first shown on: it's
  -- cleared once the app moves to another one
  local panel = panelOf(s)
  if not st.message then
    st.messageSeen = nil
  elseif st.message ~= st.messageSeen then
    st.messageSeen, st.messagePanel = st.message, panel
  elseif panel ~= st.messagePanel then
    st.message, st.messageSeen, s.message = nil, nil, nil
  end
  if rawget(_G, 'guihooks') then guihooks.trigger('EarthTimeTrialState', s) end
end

local function pushRoutes()
  local pose = geo.pose()
  local list = {}
  for _, r in ipairs(routeStore.listRoutes()) do
    local g = r.checkpoints[1]
    local item = { id = r.id, name = r.name, type = r.type, checkpoints = #r.checkpoints,
                   estimatedDistance = r.estimatedDistance, lastDriven = r.lastDriven }
    if pose and pose.lat then item.distance = geo.distance(pose.lat, pose.lon, g.lat, g.lon) end
    list[#list + 1] = item
  end
  routeStore.sortList(list, st.routeSort.by, st.routeSort.desc)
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

-- A loaded route's panel: the detailed timing (the checkpoint / sector rows)
-- shown or folded away (the double chevron). Kept here, so it stays as the
-- player left it when the game recreates the app. Each run starts folded
-- (Start), and it opens by itself at the finish.
-- The compass tab: open or close its course map (kept while the game runs).
-- (both kept in the settings file, so they last between play sessions)
function M.setMapOpen(on)
  st.mapOpen = on and true or false
  settings.set('mapOpen', st.mapOpen)
  pushState()
end

function M.setRunExpanded(on)
  st.runExpanded = on and true or false
  settings.set('timesOpen', st.runExpanded)
  pushState()
end

-- The header's tabs ---------------------------------------------------------------
-- The home (a blank panel), + (a new route), list (the route list) and
-- gear (settings) buttons work like tabs: pressing one opens it in the app's
-- panel in place of whichever was open; one is always open (Home when none
-- of the others is). Not while a route is loaded. (Leaving a route being
-- made, or unsaved settings, just drops them for now.)
function M.toggleTab(tab)
  if not guard() then return end
  -- collapsed: any tab opens the panel again, at that tab (home included)
  if st.collapsed then
    st.collapsed = false
    settings.set('collapsed', false)
  end
  -- Home from the help page: back to Home
  if tab == 'home' and st.helpOpen then
    st.helpOpen = false
    return pushState()
  end
  if st.mode == 'run' then
    -- disabled once a run is started; otherwise the route is closed
    local rs = st.session and st.session.state
    if rs == 'staged' or rs == 'running' then return end
    dropRoute()
  end
  -- the open tab stays open: pressing it again does nothing
  if tab == currentTab() then return pushState() end
  if st.mode == 'recording' then
    st.recorder = nil
    st.mode = 'idle'
  end
  st.settingsDraft = nil
  st.routesOpen = false
  st.helpOpen = false
  st.message = nil
  -- (the list while editing a route goes back to the list, the route's own)
  if tab == 'new' then return M.newRoute() end
  if tab == 'settings' then st.settingsDraft = settings.all() end
  if tab == 'routes' then
    st.routesOpen = true
    pushRoutes()
  end
  pushState()
end

-- The home panel's ? button: the help page, over Home; Back (or the Home
-- tab) closes it.
function M.openHelp()
  if st.mode ~= 'idle' or currentTab() ~= 'home' then return end
  st.helpOpen = true
  pushState()
end

function M.closeHelp()
  st.helpOpen = false
  pushState()
end

-- The help page's links, which its [copy] buttons put on the clipboard
-- (the game's setClipboard, as its editor's copy buttons use).
M.LINKS = {
  discord = 'https://discord.com/channels/926212597513093202/1576445255107088584',
  github = 'https://github.com/logicbox/earth-custom-time-trials',
}

function M.copyLink(name)
  local url = M.LINKS[name]
  if not url then return end
  local ok, err = pcall(setClipboard, url)
  if not ok then logm('W', 'Could not copy the link: ' .. tostring(err)) end
end

-- The home panel's collapse button: hide the panel, leaving the nav bar at
-- the screen's edge; any of its tabs opens it again (toggleTab).
function M.collapse()
  if st.mode ~= 'idle' or currentTab() ~= 'home' then return end
  st.collapsed = true
  settings.set('collapsed', true)   -- (kept between play sessions)
  pushState()
end

-- The route list's sort menu: a different order sorts by it, ascending; the
-- same one again reverses it. Kept here, not in the app, so it lasts while
-- the game's running (the app can be recreated); Nearest when it starts.
function M.sortRoutes(by)
  local known = false
  for _, k in ipairs(routeStore.SORTS) do if k == by then known = true end end
  if not known then return end
  if st.routeSort.by == by then
    st.routeSort.desc = not st.routeSort.desc
  else
    st.routeSort = { by = by, desc = false }
  end
  pushRoutes()
  pushState()
end

-- The settings dialog ---------------------------------------------------------------

function M.openSettings()
  if st.mode ~= 'idle' then return end
  st.settingsDraft = settings.all()
  st.routesOpen = false
  pushState()
end

-- A change in the dialog, not saved yet.
function M.setSettingDraft(key, value)
  if not st.settingsDraft or not settings.valid(key, value) then return end
  st.settingsDraft[key] = value
end

function M.saveSettings()
  if not st.settingsDraft then return end
  local ok = true
  for k, v in pairs(st.settingsDraft) do
    if settings.get(k) ~= v then ok = settings.set(k, v) and ok end
  end
  if not ok then notify('Could not save the settings') end
  if not settings.get('finishRamp') then finishRamp.clear() end   -- (one left from a run's finish)
  pushState()
end

function M.closeSettings()
  st.settingsDraft = nil
  pushState()
end

-- A route as it is now, for the barriers' debugging file (kept through
-- opening it again, not once it's changed): its id and checkpoints.
local function dumpKey(route)
  local parts = { tostring(route.id) }
  for _, c in ipairs(route.checkpoints or {}) do
    parts[#parts + 1] = string.format('%.6f,%.6f', tonumber(c.lat) or 0, tonumber(c.lon) or 0)
  end
  return table.concat(parts, ';')
end

function M.newRoute()
  if not guard() then return end
  st.settingsDraft = nil
  st.routesOpen = false
  st.session, st.route = nil, nil
  st.recorder = recorderMod.new({ defaultWidth = settings.get('checkpointWidth') })
  -- the name and circuit box as typed: kept here, not only in the UI app,
  -- since the game can recreate the app mid-route and it would lose them
  st.recorder.form = { name = '', circuit = false, cpType = routeStore.NEW_ROUTE_CP_TYPE }
  mapping.drop()   -- (its map: from its start, placed from the car)
  barriers.resetDump()   -- (the debugging file: this route's roads only)
  st.mode = 'recording'
  st.message = nil
  pushState()
end

-- The route creation form as the player types (no state push back: the app
-- already shows it).

function M.setRouteForm(name, circuit, cpType)
  if st.mode ~= 'recording' or not st.recorder then return end
  st.recorder.form = {
    name = type(name) == 'string' and name or '',
    circuit = circuit and true or false,
    cpType = formCpType(cpType),
  }
end

function M.cancelRecording()
  if st.mode ~= 'recording' then return end
  -- editing a saved route: back to its page, where Edit was pressed
  local ed = st.recorder and st.recorder.editing
  lookCameraBack()
  mapping.drop()
  st.routesOpen = false
  st.recorder = nil
  st.mode = 'idle'
  st.message = nil
  if ed then return M.loadRoute(ed.id) end
  pushState()
end

-- The pencil on a route in the list: the same panel as making a route, with
-- the route's checkpoints, name and type (Edit Route). Save writes it back
-- under its own id; if its course changed (recorder:changesCourse) its times
-- (bests, splits, history) are cleared, else kept.
function M.editRoute(id)
  if not guard() then return end
  -- from the route's page: close it first (not mid-run: Abort or Stop first)
  if st.mode == 'run' and st.session then
    local rs = st.session.state
    if rs == 'staged' or rs == 'running' then return end
    M.closeRoute()
  end
  if st.mode ~= 'idle' then return end
  local route = routeStore.loadRoute(id)
  if not route then
    notify('That route could not be loaded')
    pushRoutes()
    return
  end
  st.settingsDraft = nil
  st.routesOpen = false
  st.recorder = recorderMod.fromRoute(route, { defaultWidth = settings.get('checkpointWidth') })
  local trace = routeStore.routeTrace(route)
  st.recorder.editing = { id = route.id, createdAt = route.createdAt, createdWith = route.createdWith,
                          original = route, traceLength = trace and trace.length }
  barriers.resetDump(dumpKey(route))   -- (kept: the same route, till its checkpoints change)
  mapping.drop()   -- (mapped as it's made: new routes only)
  st.mode = 'recording'
  st.message = nil
  pushState()
end

function M.addCheckpointFromCar()
  if st.mode ~= 'recording' then return end
  local g, err = st.recorder:addFromCar(geo.pose())
  if g then
    local n = #st.recorder.checkpoints - 1
    logm('I', string.format('%s heading set to %.1f degrees', n == 0 and 'Start' or ('Checkpoint ' .. n), g.heading))
    -- a new route: its map from its start; each checkpoint after, where it may end
    if n == 0 and not st.recorder.editing then mapping.start() else mapping.checkpoint() end
  end
  st.message = err
  pushState()
  return g
end

-- Insert Checkpoint, on the leg the car is on: a checkpoint at the car
-- between checkpoints i and i + 1 (a circuit's last: before the lap back).
function M.insertCheckpointFromCar(i)
  if st.mode ~= 'recording' then return end
  st.recorder.edit = nil
  local g, err = st.recorder:insertFromCar(i, geo.pose(), st.recorder.form and st.recorder.form.circuit)
  if g then
    logm('I', string.format('Checkpoint %d inserted, heading %.1f degrees', i, g.heading))
    mapping.cancel('a checkpoint was inserted')
  end
  st.message = err
  pushState()
  return g
end

-- With the roadSnapGps setting: where to put a GPS checkpoint, moved onto the
-- nearest road (roadSnap.lua). Returns at ({lat, lon}, or nil to leave it
-- at the destination) and a note for the player; or nil, nil, why to wait.
local function snapGps(gps)
  if not settings.get('roadSnapGps') or not gps or not gps.lat then return nil, nil end
  local lat, lon, how, moved = roadSnap.snap(gps, {
    toGame = geo.toGame,
    toGeo = geo.toGeo,
    -- the game's road graph: it only holds the streamed world round the car
    closestEdge = function(p)
      local map_ = rawget(_G, 'map')
      if not (map_ and map_.getMap and map_.findClosestRoad and rawget(_G, 'vec3')) then return nil end
      local okM, m = pcall(map_.getMap)
      if not okM or type(m) ~= 'table' or type(m.nodes) ~= 'table' then return nil end
      local ok, n1, n2 = pcall(map_.findClosestRoad, vec3(p.x, p.y, p.z or 0))
      local a, b = ok and n1 and m.nodes[n1], ok and n2 and m.nodes[n2]
      if not (a and b and a.pos and b.pos) then return nil end
      return a.pos, b.pos
    end,
    route = geo.gpsRoute,
    distance = geo.distance,
  })
  if not lat then return nil, nil, 'The GPS route is still being planned: try again in a moment' end
  return how and { lat = lat, lon = lon } or nil, roadSnap.note(how, moved)
end

function M.addCheckpointFromGps()
  if st.mode ~= 'recording' then return end
  local gps = geo.gps()
  local at, note, wait = snapGps(gps)
  if wait then
    st.message = wait
    pushState()
    return
  end
  local g, err = st.recorder:addFromGps(gps, at)
  st.message = err or (g and note) or nil
  if g then mapping.cancel('a checkpoint was added from the GPS') end
  pushState()
  return g
end

-- Teleport to a placed checkpoint (its name in the list, then Teleport in the
-- dialog): BeamNG.Earth's own teleport to its position, so the player can
-- look at it or drive on from there, then (once the world is ready) the car
-- turned to the checkpoint's heading, unless it's a GPS point without one.
-- The route being made is kept.
function M.teleportToCheckpoint(i)
  if st.mode ~= 'recording' or not st.recorder.checkpoints[i] then return end
  local g = st.recorder.checkpoints[i]
  local e = st.recorder.edit
  if e and e.index == i then g = e.point end   -- (being edited: where its draft is)
  local name = i == 1 and 'start' or ('checkpoint ' .. (i - 1))
  local ok, why = geo.teleport(g.lat, g.lon, 'Route ' .. name)
  if ok then mapping.cancel('teleported') end
  if not ok then
    notify('Could not teleport: ' .. tostring(why))
  elseif not g.fromGps or g.headingSet then
    -- then face its heading, once the world is there (a GPS point has none)
    st.cpTeleportHeading = routeStore.normalHeading(g.heading) or routeStore.DEFAULT_HEADING
    st.cpTeleportPending = true
  end
  pushState()
end


-- Editing a placed checkpoint (the pencil in the list) ----------------------------
-- A dialog over the panel holds a draft of the checkpoint's position, kept
-- here (the game can recreate the app). It can be typed in, or taken from the
-- car or the GPS destination; Update moves the checkpoint, Cancel drops it.
-- `rev` changes when the draft is moved from the car or the GPS, so the app
-- refreshes its text field. Moved from the car, the draft is drawn as a
-- temporary column there (`carPreview`) until Update or Cancel, or until
-- it's moved some other way.

function M.editCheckpoint(i)
  if st.mode ~= 'recording' or not st.recorder.checkpoints[i] then return end
  local g = st.recorder.checkpoints[i]
  st.recorder.edit = { index = i, point = { lat = g.lat, lon = g.lon, alt = g.alt, heading = g.heading,
                       needsAlt = g.needsAlt, fromGps = g.fromGps, width = g.width }, rev = 1 }
  -- a route of gates: the heading its gate shows (its own, or along the
  -- route when it has none), what the gate edit shows and turns from
  local cpType = st.recorder.form and st.recorder.form.cpType
  if cpType == routeStore.CP_GATES then
    st.recorder.edit.gateHeading = st.recorder:gateHeadings(cpType)[i]
  end
  st.message = nil
  pushState()
end

local lookFollow   -- (below: the eye's camera following a gate's draft)

-- source: 'car' or 'gps'
function M.setEditFrom(source)
  local e = st.mode == 'recording' and st.recorder.edit
  if not e then return end
  local p, err
  if source == 'car' then p, err = recorderMod.pointFromCar(geo.pose())
  elseif source == 'gps' then
    -- the start needs a heading, which only the car gives
    if e.index == 1 then err = 'The start is placed from the car'
    else
      local gps = geo.gps()
      local at, _, wait = snapGps(gps)
      if wait then err = wait else p, err = recorderMod.pointFromGps(gps, at) end
    end
  end
  if p then
    p.width = e.point.width   -- the width set in Advanced stays
    -- a gate's edit (drawn at its draft): from the car it faces the way the
    -- car does, from the GPS the way it faced
    local gate = e.gateHeading ~= nil
    if gate then
      if source == 'gps' then p.heading = e.point.headingSet and e.point.heading or e.gateHeading end
      p.headingSet = true
    end
    e.point, e.rev, e.error, e.fieldError = p, e.rev + 1, nil, nil
    e.carPreview = (source == 'car' and not gate) or nil
    if gate then lookFollow(p) end
  else
    e.error = err
  end
  pushState()
end

-- The position as typed (decimal degrees). Silent: the app already shows it.
function M.setEditText(lat, lon)
  local e = st.mode == 'recording' and st.recorder.edit
  if not e then return end
  local p, err = recorderMod.pointFromText(lat, lon)
  if not p then
    e.error = err
    pushState()
    return
  end
  local had = e.error
  e.error = nil
  -- unchanged: keep what it was (its height, its heading); the warning a
  -- bad value showed goes, so the app hears of it
  if p.lat == e.point.lat and p.lon == e.point.lon then
    if had then pushState() end
    return
  end
  -- moved: no height yet; a heading typed in Advanced stays
  if e.point.headingSet then p.heading, p.headingSet = e.point.heading, true end
  p.width = e.point.width
  e.point = p
  e.carPreview = nil
  pushState()   -- the Advanced section shows the height gone
end

-- An altitude, heading or width typed in the dialog's Advanced section
-- (silent: the app already shows it). field: 'alt' (m, '' for none yet),
-- 'heading' (degrees) or 'width' (m).
function M.setEditField(field, value)
  local e = st.mode == 'recording' and st.recorder.edit
  if not e then return end
  local ok, err = recorderMod.setPointField(e.point, field, value)
  local had, wasChanged = e.fieldError, e.changed
  e.fieldError = (not ok and err) or nil
  -- tell the app when the warning comes or goes (a valid value typed after
  -- an empty or bad one clears it, and Update works again), or the draft
  -- comes to differ from the checkpoint or not (a gate's Update); not on
  -- every keystroke otherwise, which would fight the typing
  local changed = recorderMod.pointDiffers(e.point, st.recorder.checkpoints[e.index], e.gateHeading)
  if e.fieldError ~= had or changed ~= wasChanged then pushState() end
end

function M.applyEdit()
  local e = st.mode == 'recording' and st.recorder.edit
  if not e then return end
  if e.error or e.fieldError then return pushState() end
  local moved = recorderMod.pointDiffers(e.point, st.recorder.checkpoints[e.index], e.gateHeading)
  local g = st.recorder:replace(e.index, e.point)
  if g and moved then mapping.cancel('a checkpoint was edited') end
  if g and e.index == 1 and (not e.point.fromGps or e.point.headingSet) then
    logm('I', string.format('Start heading set to %.1f degrees', g.heading))
  end
  st.recorder.edit = nil
  lookCameraBack()
  pushState()
end

function M.cancelEdit()
  if st.mode ~= 'recording' or not st.recorder then return end
  st.recorder.edit = nil
  lookCameraBack()
  pushState()
end

-- A circuit's flag button on a checkpoint in the list (Edit Route), once
-- confirmed: that checkpoint becomes the start (recorder.makeStart). Saved
-- with Save, which then clears the times and the route map, as any change
-- to the course does.
function M.makeStart(i)
  if st.mode ~= 'recording' or not (st.recorder.form and st.recorder.form.circuit) then return end
  st.recorder.edit = nil
  local g = st.recorder:makeStart(i)
  if g then mapping.cancel('the start was moved') end
  if g then logm('I', string.format('Checkpoint %d made the start, heading %.1f degrees', i - 1, g.heading)) end
  st.message = nil
  pushState()
end

-- The red X on a checkpoint in the list: remove it (no confirmation for
-- now); the ones after it are renumbered. A circuit that no longer has
-- enough checkpoints goes back to a sprint.
function M.removeCheckpoint(i)
  if st.mode ~= 'recording' then return end
  st.recorder.edit = nil
  local ok, err = st.recorder:remove(i)
  st.message = (not ok and err) or nil
  if ok then mapping.cancel('a checkpoint was deleted') end
  if st.recorder.form and st.recorder.form.circuit and not st.recorder:canCircuit() then
    st.recorder.form.circuit = false
  end
  pushState()
end

function M.setCheckpointWidth(i, w)
  if st.mode ~= 'recording' then return end
  st.recorder:setWidth(i, w)
  pushState()
end

function M.saveRoute(name, circuit, cpType)
  if st.mode ~= 'recording' then return end
  local ed = st.recorder.editing
  -- editing: the route as it is in the file now
  local saved = ed and (routeStore.loadRoute(ed.id) or ed.original)
  local route, err = st.recorder:build({
    name = name, circuit = circuit,
    -- editing a saved route: written back under its own id
    id = ed and ed.id or routeStore.newId(),
    createdAt = ed and ed.createdAt or routeStore.isoNow(),
    createdWith = ed and ed.createdWith or createdWith(),
    -- an edit keeps when the route was last driven, as it is in the file now
    lastDriven = saved and saved.lastDriven or nil,
    cpType = formCpType(cpType),
  })
  if not route then
    st.message = err
    pushState()
    return
  end
  -- an edited route whose course changed: its times and map no longer match
  -- it. Otherwise it keeps its map, and the length the map measured stays
  -- its estimatedDistance.
  local changed = ed and ed.original and st.recorder:changesCourse(ed.original, circuit, formCpType(cpType))
  local t = saved and not changed and routeStore.routeTrace(saved)
  if t then
    route.trace = t
    if t.length then route.estimatedDistance = math.floor(t.length + 0.5) end
    route.barriers = saved.barriers   -- (planned along the map: kept, or cleared, with it)
  end
  -- a new route mapped as it was made: its map (and plan) with it
  local mapped = false
  if ed then mapping.drop() else mapped = mapping.finish(route) end
  local ok, serr = routeStore.saveRoute(route)
  if not ok then
    st.message = 'Could not save: ' .. tostring(serr)
    pushState()
    return
  end
  if changed then
    routeStore.clearTimes(ed.id)
    logm('I', 'Route ' .. ed.id .. ': course changed, times and map cleared')
    notify('Route updated: ' .. route.name .. ' (its times and map were cleared)')
  else
    notify((ed and 'Route updated: ' or 'Route saved: ') .. route.name .. (mapped and ' (map recorded)' or ''))
  end
  lookCameraBack()
  st.recorder = nil
  st.mode = 'idle'
  pushRoutes()
  -- its page, as saved (a new route's too)
  M.loadRoute(route.id)
end

-- Import and export ------------------------------------------------------------

local function answer(event, data)
  if rawget(_G, 'guihooks') then guihooks.trigger(event, data) end
end

-- Edit Route's Export: the route as saved (not any unsaved changes), as JSON
-- for the app to show (a table: the app encodes it). withMap: its route map
-- too, if it has one.
function M.exportRoute(withMap)
  local ed = st.mode == 'recording' and st.recorder and st.recorder.editing
  local route = ed and routeStore.loadRoute(ed.id)
  if not route then return answer('EarthTimeTrialExport', { error = 'The route could not be loaded' }) end
  answer('EarthTimeTrialExport', { data = transfer.toExport(route, withMap and true or false) })
end

-- Export's Save to file: the JSON the app laid out (text), saved in the
-- export folder under the route's name (routeStore.saveExport). Answers
-- EarthTimeTrialExportSaved: { file, folder } or { error }.
function M.saveExportFile(text)
  local ed = st.mode == 'recording' and st.recorder and st.recorder.editing
  local route = ed and routeStore.loadRoute(ed.id)
  if not route then return answer('EarthTimeTrialExportSaved', { error = 'The route could not be loaded' }) end
  local file, err = routeStore.saveExport(route.name, text)
  if not file then
    logm('W', 'Export not saved: ' .. tostring(err))
    return answer('EarthTimeTrialExportSaved', { error = err })
  end
  logm('I', 'Exported ' .. route.name .. ' to ' .. routeStore.EXPORT_DIR .. file)
  answer('EarthTimeTrialExportSaved', { file = file, folder = routeStore.EXPORT_DIR })
end

-- Open the export folder in the system's file browser (the game's own way of
-- opening a user-folder path, as its Open user folder does).
function M.openExportFolder()
  local ok, err = pcall(function() Engine.Platform.exploreFolder('/' .. routeStore.EXPORT_DIR) end)
  if not ok then logm('W', 'Could not open the export folder: ' .. tostring(err)) end
end

-- Import a route (a table, from its JSON): if it's sound (transfer.validate)
-- it's saved as a new route, under a name no route has. Returns the route,
-- or nil and what's wrong.
local function importData(data, from)
  local route, err = transfer.validate(data)
  if not route then return nil, err end
  route.id = routeStore.newId()
  route.createdAt = route.createdAt or routeStore.isoNow()
  -- not the name of a route there already: "Name (2)", "Name (3)", ...
  local names = {}
  for _, r in ipairs(routeStore.listRoutes()) do names[#names + 1] = r.name end
  route.name = routeStore.uniqueName(route.name, names)
  local ok, serr = routeStore.saveRoute(route)
  if not ok then return nil, 'Could not save: ' .. tostring(serr) end
  logm('I', string.format('Route %s imported%s: %s (%d checkpoints%s)', route.id, from and (' from ' .. from) or '',
    route.name, #route.checkpoints, route.trace and ', with its map' or ''))
  return route
end

-- The default routes shipped in the mod (routeStore.DEFAULTS_DIR), imported
-- as Import does, but only when the mod's user folder doesn't exist yet (its
-- first run, or after the folder's deleted). A file that isn't a sound route
-- is logged and skipped. No folder, or no files: nothing happens.
local function importDefaults()
  if routeStore.userFolderExists() then return end
  local files = routeStore.listDefaults()
  local n = 0
  for _, name in ipairs(files) do
    local data, err = routeStore.readDefault(name)
    local route
    if data then route, err = importData(data, name) end
    if route then n = n + 1 else logm('W', 'Default route ' .. name .. ' not imported: ' .. tostring(err)) end
  end
  if n > 0 then logm('I', 'Imported ' .. n .. ' default route(s)') end
end

-- Create Route's Import: a route (the table the app made of its JSON). If
-- it's sound it's saved as a new route and its page opens; otherwise the app
-- is told what's wrong. file: the import folder's file it was loaded from,
-- if it was; deleted once the route is in.
function M.importRoute(data, file)
  local route, err = importData(data, file)
  if not route then return answer('EarthTimeTrialImport', { error = err }) end
  if file then
    local okR, removed = pcall(routeStore.removeImport, file)
    if okR and removed then logm('I', 'Removed ' .. routeStore.IMPORT_DIR .. file .. ', now imported')
    else logm('W', 'Could not remove ' .. tostring(file) .. ': ' .. tostring(removed)) end
  end
  answer('EarthTimeTrialImport', { ok = true })
  notify('Route imported: ' .. route.name)
  st.recorder = nil
  st.mode = 'idle'
  pushRoutes()
  M.loadRoute(route.id)
end

-- Edit Route's Clone: a copy of the route as saved (not any unsaved
-- changes), with its route map but not its times (a new id), under a name no
-- route has ("Name (2)"), as Export then Import would make it; then Edit
-- Route opens on the copy.
function M.cloneRoute()
  local ed = st.mode == 'recording' and st.recorder and st.recorder.editing
  local saved = ed and routeStore.loadRoute(ed.id)
  if not saved then
    st.message = 'The route could not be loaded'
    pushState()
    return
  end
  local data = transfer.toExport(saved, true)
  data.createdAt = nil   -- made now
  local route, err = importData(data, 'a clone of ' .. ed.id)
  if not route then
    st.message = err
    pushState()
    return
  end
  notify('Route cloned: ' .. route.name)
  st.recorder = nil
  st.mode = 'idle'
  pushRoutes()
  M.editRoute(route.id)
end

-- Reset Map on Edit Route: the route as saved loses its map and barrier plan
-- (its times kept), so its next clean run makes them again. The edit goes on,
-- any unsaved changes still in it.
function M.resetRouteMap()
  local ed = st.mode == 'recording' and st.recorder and st.recorder.editing
  local saved = ed and routeStore.loadRoute(ed.id)
  if not saved then
    st.message = 'The route could not be loaded'
    pushState()
    return
  end
  saved.trace, saved.barriers = nil, nil
  local ok, err = routeStore.saveRoute(saved)
  if not ok then
    st.message = 'Could not save: ' .. tostring(err)
    pushState()
    return
  end
  -- (the edit's view of it: no map, so no barriers shown either)
  ed.original, ed.traceLength = saved, nil
  ed.barrierLine, ed.storedBarriers = nil, nil
  barriers.resetDump(dumpKey(saved))
  logm('I', 'Route ' .. ed.id .. ': map and barrier plan cleared')
  notify('Route map cleared: ' .. saved.name)
  pushState()
end

-- The files in the import folder (routeStore.IMPORT_DIR), for Import's list.
function M.listImportFiles()
  local files = routeStore.listImports()
  answer('EarthTimeTrialImportFiles', { files = #files > 0 and files or nil })
end

-- One of them, for Import's box (the player then presses Import).
function M.loadImportFile(name)
  local data, err = routeStore.readImport(name)
  answer('EarthTimeTrialImportFile', { name = name, data = data, error = err })
end

-- Route list ------------------------------------------------------------------

function M.renameRoute(id, name)
  if not guard() then return end
  routeStore.renameRoute(id, name)
  pushRoutes()
end

-- Delete a route: its file (and its map with it) and its times. From Edit
-- Route (its Delete): the edit is dropped and the route list shown.
function M.deleteRoute(id)
  if not guard() then return end
  local ed = st.mode == 'recording' and st.recorder and st.recorder.editing
  if ed and ed.id == id then
    st.recorder = nil
    st.mode = 'idle'
    st.message = nil
    st.routesOpen = true
  end
  if st.route and st.route.id == id then
    dropRoute()
    st.routesOpen = true   -- back to the list it was loaded from
  end
  routeStore.deleteRoute(id)
  pushState()
  pushRoutes()
end

-- Running -------------------------------------------------------------------------

-- Placing the car after "Teleport to start" --------------------------------------
-- Once the world is ready, turn the car to the start's heading (checkpoint
-- 0's, the car's heading when the start was added; 0, north, if missing) and
-- set it down with the front of its footprint just behind the start line
-- (checkpointDetector.startPlacement), in the one call.

-- Holding the car still for the countdown ------------------------------------------
-- From Start until GO the car is held where it was set down, so it can't
-- creep forward (there's no false start); the engine still revs. This is the
-- game's own countdown freeze (the vehicle controller's setFreeze, as in its
-- scenarios). It follows the run's state each frame, so every way out of the
-- countdown (GO, a cancel, closing the route) lets the car go.

local function setFreeze(veh, on)
  pcall(function() veh:queueLuaCommand('controller.setFreeze(' .. (on and 1 or 0) .. ')') end)
end

local function vehicleById(id)
  local be_ = rawget(_G, 'be')
  local ok, veh = pcall(function() return be_ and be_:getObjectByID(id) end)
  return ok and veh or nil
end

-- The car is held still (the game's countdown freeze) for the countdown, and
-- after Teleport to start until the player touches its controls (parkHold:
-- on a steep road it could roll away).
-- force: freeze again even if it already is (our placement's reset clears it)
local function syncFreeze(force)
  local veh = playerVehicle()
  local rs = st.session and st.session.state
  local want = (rs == 'staged' or (rs == 'approach' and (st.parkHold or st.cutscene))) and veh or nil
  local id = want and want:getID() or nil
  if st.frozenVehId and st.frozenVehId ~= id then
    local old = vehicleById(st.frozenVehId)
    if old then setFreeze(old, false) end
    st.frozenVehId = nil
  end
  if want and (force or st.frozenVehId ~= id) then
    setFreeze(want, true)
    st.frozenVehId = id
  end
end

-- The hold after Teleport to start ends once the player does anything with
-- the car: throttle, brake, steering, clutch, handbrake or a gear change. The
-- car reports its controls every HOLD_POLL s while held (holdInput), as
-- changes from when the hold began.
local HOLD_POLL = 0.1
local HOLD_TOUCH = 0.05   -- how far a control must move to count
local HOLD_REPORT = [[local e = electrics.values
obj:queueGameEngineLua(string.format('extensions.earthTimeTrial.holdInput(%f, %f, %f, %f, %f, %d)',
  e.throttle_input or 0, e.brake_input or 0, e.steering_input or 0, e.clutch_input or 0,
  e.parkingbrake_input or 0, e.gearIndex or 0))]]

local function endHold()
  st.parkHold, st.holdBase, st.holdPollLeft = false, nil, nil
end

function M.holdInput(throttle, brake, steering, clutch, handbrake, gear)
  if not st.parkHold then return end
  local now = { throttle, brake, steering, clutch, handbrake, gear }
  if not st.holdBase then st.holdBase = now return end
  for i, v in ipairs(now) do
    local b = st.holdBase[i]
    if (i == #now and v ~= b) or (i < #now and math.abs((v or 0) - (b or 0)) > HOLD_TOUCH) then
      endHold()
      syncFreeze()
      return
    end
  end
end

local function pollHold(veh, dt)
  if not st.parkHold or not st.frozenVehId or not veh then return end
  st.holdPollLeft = (st.holdPollLeft or 0) - dt
  if st.holdPollLeft > 0 then return end
  st.holdPollLeft = HOLD_POLL
  pcall(function() veh:queueLuaCommand(HOLD_REPORT) end)
end

-- s (real time) to treat a vehicle reset as the one our own placement causes
local OWN_RESET_WAIT = 1.0

-- Set the player's car down facing a game direction, at `at` ({x, y}; where
-- it stands if nil), the way BeamNG.Earth sets the car down after its own
-- teleport (which drops it onto the ground).
local function placeCar(dir, at)
  local veh = playerVehicle()
  local spawn_, vec3_, quatFromDir_ = rawget(_G, 'spawn'), rawget(_G, 'vec3'), rawget(_G, 'quatFromDir')
  if not veh or not spawn_ or not vec3_ or not quatFromDir_ then return false end
  -- safeTeleport resets the car: that reset is ours, not the player's
  st.ownResetLeft = OWN_RESET_WAIT
  local ok, err = pcall(function()
    local p = veh:getPosition()
    local x, y = at and at.x or p.x, at and at.y or p.y
    spawn_.safeTeleport(veh, vec3_(x, y, p.z), quatFromDir_(vec3_(dir.x, dir.y, 0), vec3_(0, 0, 1)),
      nil, nil, false, nil, true)
  end)
  if not ok then logm('W', 'Could not turn the car: ' .. tostring(err)) end
  return ok
end

local function cancelTurn()
  st.turnPending = false
end

local function startTurn()
  if not st.route then return end
  st.turnPending = true
  st.message = "Placing your vehicle at the start..."
  pushState()
end

-- After a teleport to a checkpoint: turn the car to the checkpoint's heading where it stands.
local function turnAfterCpTeleport()
  st.cpTeleportTurnReady = false
  local pose = geo.pose()
  if not pose or not pose.lat or pose.camera or not st.cpTeleportHeading then return end
  local dir = geo.headingToGame(pose.lat, pose.lon, pose.alt, st.cpTeleportHeading)
  if dir then placeCar(dir) end
  st.cpTeleportHeading = nil
end

-- Set the car down behind the start line, along its heading
-- (checkpointDetector.startPlacement). Returns false without the start line
-- or the car's footprint.
local function placeAtStart()
  local line = st.session and st.session:startLine()
  local veh = playerVehicle()
  local shape = line and veh and carShape(veh, veh:getPosition())
  if not shape then return false end
  local at = checkpointDetector.startPlacement(line, shape)
  logm('I', string.format('Placing the car at the start: footprint %.2f m long, front %.2f m behind the start line',
    shape.halfLength * 2, checkpointDetector.START_GAP))
  return placeCar(line.dir, at)
end

local function turnToStart()
  st.turnPending = false
  local route = st.route
  local pose = geo.pose()
  if not route or not pose or not pose.lat or pose.camera then
    st.message = nil
    return
  end
  -- held there until it's driven (a steep road), from the reset the
  -- placement causes (its freeze is set again then)
  endHold()
  st.parkHold = true
  -- behind the start line, along its heading; without the line or the car's
  -- footprint, just turn where it stands
  if not placeAtStart() then
    local heading = routeStore.normalHeading(route.checkpoints[1].heading) or routeStore.DEFAULT_HEADING
    local dir = geo.headingToGame(pose.lat, pose.lon, pose.alt, heading)
    if dir then placeCar(dir) end
  end
  -- no message: the car is in the start now, and the app's own hint says
  -- what to do next
  st.message = nil
  pushState()
end

-- The GPS during a run -----------------------------------------------------------
-- With the gpsToNextCheckpoint setting (on by default), the GPS points at the
-- next checkpoint from when Start is pressed, moving on as each is passed (round and round when
-- hot lapping), and is cleared when the run ends. A destination the player
-- set themselves is only replaced once the run starts.

local function gpsToNextCheckpoint()
  if not settings.get('gpsToNextCheckpoint') or not st.session or not st.route then return end
  local ci = st.session:nextCheckpointIndex()
  local c = ci and st.route.checkpoints[ci]
  if not c then return end
  local name
  if ci == 1 then name = 'start/finish'
  elseif st.route.type ~= 'circuit' and ci == #st.route.checkpoints then name = 'finish'
  else name = 'checkpoint ' .. (ci - 1) end
  if geo.gpsSet(c.lat, c.lon, st.route.name .. ' (' .. name .. ')') then st.gpsSetByRun = true end
end

local function clearRunGps()
  if st.gpsSetByRun then
    st.gpsSetByRun = false
    geo.gpsClear()
  end
end

-- The barriers taken down (barriers.update with none, next frame) till the
-- next run's Start.
local function barriersDown()
  st.barriersUp, st.barriersLeft = nil, nil
end

local function startSession(route)
  refreshVehicle()
  local fastestRun = st.vehicle and routeStore.fastestRunFor(route.id, st.vehicle)
  st.route = route
  st.records = nil
  st.lastResult = nil
  st.lapRecord = nil   -- circuits: the lap record when the current run began
  st.cutsceneShown = nil   -- the start cutscene: once per route loaded (M.start)
  -- the barriers: none until the route's first Start (loading the ground
  -- round them as a route opens can be uneven), then for each run: gone
  -- BARRIERS_AFTER s after a sprint's finish, at once when a run's
  -- stopped, cancelled or restarted (st.barriersLeft: s till they go)
  st.barriersUp, st.barriersLeft = nil, nil
  barriers.resetDump(dumpKey(route))   -- (the debugging file: this route's roads only)
  st.session = sessionMod.new(route, geo, { fastestRun = fastestRun })
  st.mode = 'run'
  -- its map, if a clean run has recorded one (else the next clean run does)
  st.trace = nil
  local t, why = routeStore.routeTrace(route)
  st.traceUi = traceMod.forUi(t, route)
  st.straightUi = traceMod.fromCheckpoints(route)
  -- (in the log, so a missing map can be traced)
  if st.traceUi then
    logm('I', string.format('Route %s: map loaded (%d points)', route.id, #st.traceUi.pts))
  else
    logm('I', string.format('Route %s: no map (%s)', route.id, why or 'too few points'))
  end
end

-- The route map: the car's position, for the trace being recorded.
local function tracePose()
  local p = geo.pose()
  if p and p.lat then return p.lat, p.lon, p.alt end
end

-- A clean run's end (a sprint's finish, a circuit's first lap): save the map,
-- and the length it measured as the route's estimatedDistance.
local function finishTrace()
  local had = st.trace ~= nil
  local t = st.trace and st.trace:finish(tracePose())
  st.trace = nil
  if not t then
    if had then logm('I', 'Route ' .. st.route.id .. ': map not kept (a jump, or too short)') end
    return
  end
  routeStore.setTrace(st.route, t)
  st.route.estimatedDistance = math.floor(t.length + 0.5)
  if not routeStore.saveRoute(st.route) then
    logm('W', 'Route ' .. st.route.id .. ': could not save its map')
    return
  end
  logm('I', string.format('Route %s: map saved (%d points, %.0f m)', st.route.id, #t.points, t.length))
  st.traceUi = traceMod.forUi(t, st.route)
  notify('Route map recorded')
end

-- The Home panel's Nearest: load the route whose start is nearest the car,
-- worked out now (the app's list can be from before a teleport).
function M.loadNearestRoute()
  if not guard() then return end
  local pose = geo.pose()
  if not pose or not pose.lat then
    notify('No position yet')
    return pushState()
  end
  local best, bestD
  for _, r in ipairs(routeStore.listRoutes()) do
    local g = r.checkpoints[1]
    local d = g and geo.distance(pose.lat, pose.lon, g.lat, g.lon)
    if d and (not bestD or d < bestD) then best, bestD = r, d end
  end
  if not best then
    notify('No routes yet')
    return pushState()
  end
  M.loadRoute(best.id)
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
  st.settingsDraft = nil
  cancelTurn()
  clearRunGps()
  startSession(route)
  pushState()
end

-- The game's camera commands (commands.setFreeCamera, setGameCamera, isFreeCamera), or nil.
local function gameCommands()
  local c = rawget(_G, 'commands')
  if type(c) == 'table' and c.setFreeCamera and c.setGameCamera and c.isFreeCamera then return c end
end

-- The eye on a gate's edit: look at checkpoint i with LOOK_CAM, the mod's
-- own camera (core/cameraModes/earthTimeTrialLook.lua) that orbits the
-- checkpoint and always looks at it, starting LOOK_HEIGHT m above it and
-- LOOK_BACK m behind it, facing the way it faces (its gate's heading;
-- without one, from the car's side). If the
-- game hasn't loaded that camera, the free camera, set to the same view.
-- Pressed again (or the edit closing), back to the camera the player had: its
-- mode by name (orbit, driver, ...), or, if it was the free camera, where
-- that was. Not past the checkpoints' draw distance (renderer
-- MAX_DRAW_DISTANCE; the app disables the eye then). (A checkpoint far from
-- the car may not be streamed in yet.)
-- st.lookCamera: { cam, prev, pos, rot } while looking (cam: the one used).
local LOOK_HEIGHT, LOOK_BACK = 10, 15
local LOOK_CAM = 'earthTimeTrialLook'

-- the active camera's name, or nil
local function activeCamName()
  local cam = rawget(_G, 'core_camera')
  if not cam then return end
  local ok, name = pcall(cam.getActiveCamName, 0)
  if ok then return name end
end

function M.lookAtCheckpoint(i)
  if st.lookCamera then
    lookCameraBack()
    return pushState()
  end
  local g = st.mode == 'recording' and st.recorder.checkpoints[i]
  local e = g and st.recorder.edit
  if e and e.index == i then g = e.point end   -- (being edited: where its draft is)
  local c, veh = gameCommands(), playerVehicle()
  local cam = rawget(_G, 'core_camera')
  if not (g and c and veh and cam and rawget(_G, 'quatFromDir') and rawget(_G, 'vec3')) then return end
  local car = carState(veh)
  local p = geo.toGame(g.lat, g.lon, g.alt or 0)
  if not p then return end
  if g.needsAlt or not g.alt then p.z = car.z end   -- (no height yet: about the car's)
  local dx, dy = car.x - p.x, car.y - p.y
  local d = math.sqrt(dx * dx + dy * dy)
  if d > renderer.MAX_DRAW_DISTANCE then return end   -- (not drawn that far: nothing to see)
  -- behind it, facing the way it faces (as the route arrives); without a
  -- heading, from the car's side
  local back = d > 1 and { x = dx / d, y = dy / d } or { x = 0, y = -1 }
  local h = (e and e.index == i) and (g.headingSet and g.heading or e.gateHeading or g.heading) or g.heading
  local fwd = h and geo.headingToGame(g.lat, g.lon, g.alt or 0, h)
  local fl = fwd and math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
  if fl and fl > 1e-6 then back = { x = -fwd.x / fl, y = -fwd.y / fl } end
  local target = vec3(p.x, p.y, p.z)
  local look = { prev = activeCamName() }
  if look.prev == 'free' then
    -- the player's own free camera: put back where it was
    local okP, pos = pcall(cam.getPosition)
    local okR, q = pcall(cam.getQuat)
    if okP and okR then look.pos, look.rot = pos, q end
  end
  local okG, globals = pcall(cam.getGlobalCameras)
  -- (the padlock off: the free camera, aimed once, to fly from)
  if st.lookLocked ~= false and okG and type(globals) == 'table' and globals[LOOK_CAM] then
    local ok = pcall(cam.setGlobalCameraByName, LOOK_CAM, false, {
      target = target,
      yaw = math.atan2(back.x, -back.y),
      pitch = math.atan2(LOOK_HEIGHT, LOOK_BACK),
      dist = math.sqrt(LOOK_HEIGHT * LOOK_HEIGHT + LOOK_BACK * LOOK_BACK),
    })
    if ok and activeCamName() == LOOK_CAM then look.cam = LOOK_CAM end
  end
  if not look.cam then
    -- (the free camera, aimed once)
    if look.prev ~= 'free' then
      if not pcall(c.setFreeCamera) then return end
      extensions.hook('onCameraToggled', { cameraType = 'FreeCam' })
    end
    local eye = vec3(p.x + back.x * LOOK_BACK, p.y + back.y * LOOK_BACK, p.z + LOOK_HEIGHT)
    local rot = quatFromDir(target - eye, vec3(0, 0, 1))
    pcall(cam.setPosRot, 0, eye.x, eye.y, eye.z, rot.x, rot.y, rot.z, rot.w)
    look.cam = 'free'
  end
  look.index = i   -- (barriers stood round it while looking, if it's far: see barrierFocus)
  st.lookCamera = look
  pushState()
end

-- still in the eye's camera (the player may have switched away with the camera key)
local function stillLooking(look)
  return activeCamName() == look.cam
end

lookCameraBack = function()
  local look = st.lookCamera
  if not look then return end
  st.lookCamera = nil
  local c, cam = gameCommands(), rawget(_G, 'core_camera')
  if not (c and cam) or not stillLooking(look) then return end
  if look.prev == 'free' then
    if look.cam ~= 'free' and not pcall(c.setFreeCamera) then return end
    if look.pos then
      pcall(cam.setPosRot, 0, look.pos.x, look.pos.y, look.pos.z, look.rot.x, look.rot.y, look.rot.z, look.rot.w)
    end
    return
  end
  if pcall(c.setGameCamera) then
    if look.prev and look.prev ~= LOOK_CAM then pcall(cam.setByName, 0, look.prev) end
    if look.cam == 'free' then extensions.hook('onCameraToggled', { cameraType = 'GameCam' }) end
  end
end

-- The eye's camera follows a gate's draft as it's moved (its new place, as
-- lookAtCheckpoint aims at it).
function lookFollow(pt)
  local look, cam = st.lookCamera, rawget(_G, 'core_camera')
  if not (look and look.cam == LOOK_CAM and cam and rawget(_G, 'vec3')) then return end
  local okG, globals = pcall(cam.getGlobalCameras)
  local c = okG and type(globals) == 'table' and globals[LOOK_CAM]
  local p = c and geo.toGame(pt.lat, pt.lon, pt.alt or 0)
  if not p then return end
  if pt.needsAlt or not pt.alt then
    local veh = playerVehicle()
    if veh then p.z = carState(veh).z end
  end
  pcall(c.setRef, c, vec3(p.x, p.y, p.z))
end

-- A gate's edit, its padlock (on to start with): the eye's camera locked on
-- the checkpoint (LOOK_CAM, orbiting it) or, off, the free camera from where
-- the view is, to fly about. While looking, it switches over at once: locked
-- again, the orbit picks up from where the free camera got to.
function M.setLookLocked(on)
  st.lookLocked = on and true or false
  local look, cam, c = st.lookCamera, rawget(_G, 'core_camera'), gameCommands()
  if not (look and cam and c and rawget(_G, 'vec3')) or not stillLooking(look) then return pushState() end
  local e = st.recorder and st.recorder.edit
  local okP, pos = pcall(cam.getPosition)
  local okR, q = pcall(cam.getQuat)
  if not (okP and okR and pos) then return pushState() end
  if not st.lookLocked and look.cam == LOOK_CAM then
    if pcall(c.setFreeCamera) then
      extensions.hook('onCameraToggled', { cameraType = 'FreeCam' })
      pcall(cam.setPosRot, 0, pos.x, pos.y, pos.z, q.x, q.y, q.z, q.w)
      look.cam = 'free'
    end
  elseif st.lookLocked and look.cam == 'free' and e then
    local okG, globals = pcall(cam.getGlobalCameras)
    local pt = e.point
    local p = okG and type(globals) == 'table' and globals[LOOK_CAM] and geo.toGame(pt.lat, pt.lon, pt.alt or 0)
    if p then
      if pt.needsAlt or not pt.alt then
        local veh = playerVehicle()
        if veh then p.z = carState(veh).z end
      end
      local dx, dy, dz = pos.x - p.x, pos.y - p.y, pos.z - p.z
      local dist = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-3)
      local ok = pcall(cam.setGlobalCameraByName, LOOK_CAM, false, {
        target = vec3(p.x, p.y, p.z),
        yaw = math.atan2(dx, -dy),
        pitch = math.asin(math.max(-1, math.min(1, dz / dist))),
        dist = dist,
      })
      if ok and activeCamName() == LOOK_CAM then look.cam = LOOK_CAM end
    end
  end
  pushState()
end

-- A gate's edit, its buttons: nudge the draft (recorder.nudgePoint: what =
-- 'heading', 'forward', 'right' (along the way the gate faces, or across),
-- 'width' or 'alt', by amount, in degrees or metres). The gate is drawn at the draft as it changes.
function M.nudgeEdit(what, amount)
  local e = st.mode == 'recording' and st.recorder.edit
  if not e then return end
  if not recorderMod.nudgePoint(e.point, what, amount, e.gateHeading) then return end
  e.carPreview = nil
  if what == 'forward' or what == 'right' or what == 'alt' then lookFollow(e.point) end
  pushState()
end

-- A gate's edit, the move buttons' reset: back where the checkpoint is (its
-- heading and width as they are in the draft).
function M.resetEditPosition()
  local e = st.mode == 'recording' and st.recorder.edit
  local g = e and st.recorder.checkpoints[e.index]
  if not g then return end
  local p = e.point
  p.lat, p.lon, p.alt, p.needsAlt, p.fromGps, p.src = g.lat, g.lon, g.alt, g.needsAlt, g.fromGps, g.src
  e.carPreview, e.error = nil, nil
  lookFollow(p)
  pushState()
end

-- Back to the car's camera and normal speed, if a sprint's finish changed
-- them (its slow motion and side-on shot: endFinishShot).
local function restoreCamera()
  endFinishShot()
end

-- (declared before toggleTab, which uses it)
function dropRoute()
  endCutscene(false)
  restoreCamera()
  finishRamp.clear()
  st.deltaFlash, st.goLeft, st.pbLeft = nil, nil, nil
  cancelTurn()
  clearRunGps()
  st.session, st.route, st.lastResult = nil, nil, nil
  st.trace = nil
  st.records = nil
  endHold()
  syncFreeze()
  st.pendingTeleport = false
  st.pendingCar, st.swapCar, st.carSpawned = nil, nil, nil
  carWaiting(false)
  if st.mode == 'run' then st.mode = 'idle' end
end

function M.closeRoute()
  dropRoute()
  st.routesOpen = true   -- back to the list it was loaded from
  st.message = nil
  pushState()
  pushRoutes()
end

-- The route page's Records: the Route Record page, its best time and every
-- run (from its times file, read now: no runs happen while it's open).
-- Can the game spawn the car a record was set in: is its config there still
-- (not a removed mod car or a deleted config)?
local function carAvailable(key)
  local path = routeStore.configPath(key)
  local fs = rawget(_G, 'FS')
  if not path or not fs then return false end
  local ok, there = pcall(function() return fs:fileExists('/' .. path) end)
  return ok and there == true
end

-- Each record's car: avail if it can be changed to (its restart icon).
local function markCars(records)
  local seen = {}
  local function avail(key)
    if not key then return false end
    if seen[key] == nil then seen[key] = carAvailable(key) end
    return seen[key]
  end
  if records.fastest then records.fastest.avail = avail(records.fastest.vehicle) end
  for _, r in ipairs(records.runs or {}) do r.avail = avail(r.vehicle) end
  return records
end

function M.openRecords()
  if not st.route or not st.session or st.session.state ~= 'approach' then return end
  st.records = markCars(routeStore.recordsOf(routeStore.loadTimes(st.route.id), st.route.type == 'circuit'))
  pushState()
end

-- Back, to the route's page.
function M.closeRecords()
  st.records = nil
  pushState()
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
  cancelTurn()
  local g = st.route.checkpoints[1]
  local ok, why = geo.teleport(g.lat, g.lon, st.route.name .. ' (start)')
  if ok then
    st.pendingTeleport = true
    st.message = 'Teleporting to the start...'
  else
    notify('Could not teleport: ' .. tostring(why))
  end
  pushState()
end

-- The Start button. The car is put in the same spot as after Teleport to
-- start, however it was driven in, then the countdown begins.
-- The start cutscene (the cutscenes setting, freeCameraAtFinish): the first
-- Start after a route's loaded hides the UI (the app does) and shows cutscene.lua's shots
-- of the car, held in the start, through CUT_CAM (the mod's camera mode,
-- core/cameraModes/earthTimeTrialCutscene.lua); then the UI and the camera
-- the player had come back, and the countdown starts as usual. Start again
-- (its key) or the camera key skips to the end. Not on restarts.
-- st.cutscene: { c (cutscene.new), t (s), prev, pos, rot (the camera to go
-- back to, as lookAtCheckpoint keeps it), ui (was the UI showing) } while on.
local CUT_CAM = 'earthTimeTrialCutscene'
local CUT_ABOVE_GROUND = 0.8   -- m: the eye kept at least this far above the ground

-- the car's middle (its bounding box's centre), the way it faces, level, and its half width
local function carPose(veh)
  local ok, pose = pcall(function()
    local box = veh:getSpawnWorldOOBB()
    local c = box:getCenter()
    local d = veh:getDirectionVector()
    local l = math.sqrt(d.x * d.x + d.y * d.y)
    if l < 1e-6 then return nil end
    local fx, fy = d.x / l, d.y / l
    -- its half width: the box across the way it faces, whichever way its axes are numbered
    local h, hw = box:getHalfExtents(), 0
    for i, half in ipairs({ h.x, h.y, h.z }) do
      local a = box:getAxis(i - 1)
      hw = hw + math.abs((a.x * fy - a.y * fx) * half)
    end
    return { car = { x = c.x, y = c.y, z = c.z }, fwd = { x = fx, y = fy }, halfWidth = hw }
  end)
  if ok then return pose end
end

-- the shot at the cutscene's time, the eye kept above the ground; nil once over
local function cutsceneFrame(cs)
  local veh = playerVehicle()
  local pose = veh and carPose(veh)
  if not pose then return nil end
  local f = cutscene.at(cs.c, cs.t, pose.car, pose.fwd)
  if not f then return nil end
  local be_ = rawget(_G, 'be')
  if be_ then
    local ok, ground = pcall(function() return be_:getSurfaceHeightBelow(vec3(f.eye.x, f.eye.y, f.eye.z + 50)) end)
    if ok and ground and ground > -1e6 then f.eye.z = math.max(f.eye.z, ground + CUT_ABOVE_GROUND) end
  end
  return f
end

local function cutsceneCamera()
  local cam = rawget(_G, 'core_camera')
  local okG, globals = pcall(function() return cam.getGlobalCameras() end)
  return okG and type(globals) == 'table' and globals[CUT_CAM] or nil
end

-- The game's minimap (0.40) is drawn by Lua through imgui, not on the page,
-- so the app can't hide it: while the cutscene plays, its drawing function
-- (onUpdate, set while it's shown) is taken off and then put back as it was.
local function pauseMinimap(cs)
  local mm = rawget(_G, 'ui_apps_minimap_minimap')
  local ext = rawget(_G, 'extensions')
  if not (mm and ext and type(mm.onUpdate) == 'function') then return end
  cs.minimapDraw = mm.onUpdate
  mm.onUpdate = nil
  pcall(ext.hookUpdate, 'onUpdate')
end

local function resumeMinimap(cs)
  local mm = rawget(_G, 'ui_apps_minimap_minimap')
  local ext = rawget(_G, 'extensions')
  if not (cs.minimapDraw and mm and ext) or mm.onUpdate then return end
  mm.onUpdate = cs.minimapDraw
  pcall(ext.hookUpdate, 'onUpdate')
end

-- The cutscene's start: true if it's on (else Start goes straight on).
local function beginCutscene()
  local cam = rawget(_G, 'core_camera')
  if not (cam and rawget(_G, 'vec3') and rawget(_G, 'quatFromDir')) then return false end
  if not cutsceneCamera() then
    logm('W', 'Start cutscene: skipped, the game has no ' .. CUT_CAM .. ' camera loaded (new camera files are found when the game starts)')
    return false
  end
  local cs = { c = cutscene.new(), t = 0, prev = activeCamName() }
  if cs.prev == 'free' then
    local okP, pos = pcall(cam.getPosition)
    local okR, q = pcall(cam.getQuat)
    if okP and okR then cs.pos, cs.rot = pos, q end
  end
  local f = cutsceneFrame(cs)
  if not f then return false end
  local ok = pcall(cam.setGlobalCameraByName, CUT_CAM, false,
    { eye = vec3(f.eye.x, f.eye.y, f.eye.z), look = vec3(f.look.x, f.look.y, f.look.z), fov = cutscene.FOV })
  if not ok or activeCamName() ~= CUT_CAM then return false end
  -- (experimental) the game's UI stays on: the app hides everything else on
  -- the page, and its own panel, and shows the route's name (state.cutscene)
  st.cutscene = cs
  pauseMinimap(cs)
  syncFreeze()   -- held in the start while it plays
  pushState()
  return true
end

-- Its end: the UI and the player's camera back, then (start) the countdown.
function endCutscene(start)
  local cs = st.cutscene
  if not cs then return end
  st.cutscene = nil
  resumeMinimap(cs)
  local c, cam = gameCommands(), rawget(_G, 'core_camera')
  if c and cam and activeCamName() == CUT_CAM then
    if cs.prev == 'free' then
      if pcall(c.setFreeCamera) and cs.pos then
        pcall(cam.setPosRot, 0, cs.pos.x, cs.pos.y, cs.pos.z, cs.rot.x, cs.rot.y, cs.rot.z, cs.rot.w)
      end
    elseif pcall(c.setGameCamera) and cs.prev and cs.prev ~= CUT_CAM then
      pcall(cam.setByName, 0, cs.prev)
    end
  end
  local s = st.session
  if start and s and s.state == 'approach' and s.canStart and s:start() then st.message = nil end
  syncFreeze()
  pushState()
end

-- Each frame while it plays: the next bit of the shot. Over, or the player's
-- switched camera (the camera key: skip), its end.
local function pollCutscene(dtReal)
  local cs = st.cutscene
  if not cs then return end
  if activeCamName() ~= CUT_CAM then return endCutscene(true) end
  cs.t = cs.t + dtReal
  -- the route's name over it from TITLE_AT s until the cut to the second shot
  local title = cs.t >= cutscene.TITLE_AT and cs.t < cutscene.SHOT1
  if title ~= (cs.title or false) then
    cs.title = title or nil
    pushState()
  end
  local f = cutsceneFrame(cs)
  local camObj = f and cutsceneCamera()
  if not camObj then return endCutscene(true) end
  pcall(camObj.setShot, camObj, vec3(f.eye.x, f.eye.y, f.eye.z), vec3(f.look.x, f.look.y, f.look.z), cutscene.FOV)
end

-- A sprint's finish (the cutscenes setting): the game at cutscene.SLOWMO
-- speed at once (simTimeAuthority, as its crash camera does; "PB!" shows as
-- usual), then after cutscene.SIDE_AFTER s, CUT_CAM side on to the car
-- (cutscene.sideOn, a random side), tracking it, for cutscene.SIDE_SHOT s;
-- then the speed it had and the car's camera are back. Real seconds.
-- st.finishShot: { phase ('slow', then 'side'), left (s), speed (to go
-- back to), out (cutscene.sideOf, once side on) }.
local function setSpeed(speed)
  local sta = rawget(_G, 'simTimeAuthority')
  if not sta then return false end
  local ok, err = pcall(sta.setInstant, speed)
  if not ok then logm('W', 'Finish: could not set the game speed: ' .. tostring(err)) end
  return ok
end

function startFinishShot()
  endFinishShot()
  local sta = rawget(_G, 'simTimeAuthority')
  local okS, speed = false, nil
  if sta then okS, speed = pcall(sta.get) end
  if not (okS and type(speed) == 'number') then
    logm('W', 'Finish: no simTimeAuthority speed, so no slow motion')
    speed = nil
  elseif not setSpeed(cutscene.SLOWMO) then
    speed = nil
  end
  st.finishShot = { phase = 'slow', left = cutscene.SIDE_AFTER, speed = speed }
end

-- the side-on shot's start: true if the camera's switched
local function finishSideOn(shot)
  local cam, veh = rawget(_G, 'core_camera'), playerVehicle()
  local pose = veh and carPose(veh)
  if not (cam and pose and rawget(_G, 'vec3') and rawget(_G, 'quatFromDir')) then
    logm('W', 'Finish: no side-on shot, no ' .. (not cam and 'core_camera' or not pose and 'car pose' or 'vec3/quatFromDir'))
    return false
  end
  if not cutsceneCamera() then
    logm('W', 'Finish: no side-on shot, the game has no ' .. CUT_CAM .. ' camera loaded (new camera files are found when the game starts)')
    return false
  end
  local okV, v = pcall(function() return veh:getVelocity() end)
  shot.out = cutscene.sideOf(okV and v and { x = v.x, y = v.y } or nil, pose.fwd, cutscene.random() < 0.5 and -1 or 1)
  local f = cutscene.sideOn(pose.car, shot.out, pose.halfWidth)
  local ok = pcall(cam.setGlobalCameraByName, CUT_CAM, false,
    { eye = vec3(f.eye.x, f.eye.y, f.eye.z), look = vec3(f.look.x, f.look.y, f.look.z), fov = cutscene.FOV })
  if not ok or activeCamName() ~= CUT_CAM then
    logm('W', 'Finish: no side-on shot, could not switch to ' .. CUT_CAM .. ' (the camera is ' .. tostring(activeCamName()) .. ')')
    return false
  end
  return true
end

function endFinishShot()
  local shot = st.finishShot
  if not shot then return end
  st.finishShot = nil
  local sta = rawget(_G, 'simTimeAuthority')
  if sta and shot.speed then
    local ok, now = pcall(sta.get)
    -- (back to the speed it had, unless the player's changed it meanwhile)
    if ok and now == cutscene.SLOWMO then setSpeed(shot.speed) end
  end
  local c = gameCommands()
  if c and activeCamName() == CUT_CAM and pcall(c.setGameCamera) then
    extensions.hook('onCameraToggled', { cameraType = 'GameCam' })
  end
end

-- Each frame while it's on: slow motion until the side-on shot; then the
-- eye moved along with the car. Its time up, or the player's switched
-- camera, its end.
function pollFinishShot(dtReal)
  local shot = st.finishShot
  if not shot then return end
  shot.left = shot.left - dtReal
  if shot.phase == 'slow' then
    if shot.left > 0 then return end
    if not finishSideOn(shot) then return endFinishShot() end
    shot.phase, shot.left = 'side', cutscene.SIDE_SHOT
    return
  end
  local veh = playerVehicle()
  local pose = veh and carPose(veh)
  local camObj = cutsceneCamera()
  if shot.left <= 0 or not pose or not camObj or activeCamName() ~= CUT_CAM then return endFinishShot() end
  local f = cutscene.sideOn(pose.car, shot.out, pose.halfWidth)
  pcall(camObj.setShot, camObj, vec3(f.eye.x, f.eye.y, f.eye.z), vec3(f.look.x, f.look.y, f.look.z), cutscene.FOV)
end

function M.start()
  if st.cutscene then return endCutscene(true) end   -- (Start again: skip it)
  if not st.session or not st.session.canStart then return end
  -- line the car up behind the start line (the placeCarAtStart setting);
  -- otherwise it's held where it stopped, in the start
  if settings.get('placeCarAtStart') then placeAtStart() end
  st.message = nil   -- (a run aborted, say)
  st.barriersUp = true   -- (startSession: from the first Start, the cutscene's too)
  -- the route's first Start: the cutscene first (the countdown at its end)
  if settings.get('freeCameraAtFinish') and not st.cutsceneShown then
    st.cutsceneShown = true
    if beginCutscene() then return end
  end
  if st.session:start() then
    syncFreeze()
    pushState()
  end
end

-- Restart (the button, or the restart key). After a finished sprint it
-- teleports straight back to the start, for quick repeats; otherwise it just
-- goes back to approaching the start.
function M.restart()
  if st.session then
    local quickRepeat = st.session.state == 'finished' and st.route and st.route.type ~= 'circuit'
    st.lastResult = nil
    restoreCamera()   -- (before the teleport: the car's camera goes with the car)
    st.session:restart()
    pushState()
    if quickRepeat then M.teleportToStart() end
  end
end

-- A finished run's Close: back to the route's page (its map and Start),
-- where the car is: the result dropped, as Restart does, without its
-- teleport. (Close on the route's page closes the route: closeRoute.)
function M.closeResult()
  local s = st.session
  if not (s and s.state == 'finished') then return end
  st.lastResult = nil
  restoreCamera()
  s:restart()
  pushState()
end

function M.abort()
  if st.session and st.session:cancel('abort') then pushState() end
end

-- A sprint's restart button, mid-run (lit once the car has stopped): back to
-- the start straight away (the run dropped, nothing saved), ready but not
-- started: the player presses Start once the ground there has loaded.
function M.quickRestart()
  local s = st.session
  if not (s and st.route and st.route.type ~= 'circuit' and s.state == 'running') then return end
  st.lastResult = nil
  restoreCamera()   -- (before the teleport: the car's camera goes with the car)
  s:restart()
  pushState()
  M.teleportToStart()
end

-- The Route Record page's restart icons: change to the car a record was set
-- in (key: its record key), then to the start, ready but not started. The
-- car being driven already: straight to the start. Otherwise the game
-- replaces the car in place (core_vehicles.replaceVehicle); once it has
-- loaded (it answers carPing, or after CAR_WAIT s) it's teleported.
local function recordsHaveCar(key)
  local r = st.records
  if not r then return false end
  if r.fastest and r.fastest.vehicle == key then return true end
  for _, run in ipairs(r.runs or {}) do if run.vehicle == key then return true end end
  return false
end

-- The game's loading icon over the screen (a dark background and a large
-- clock, as its traffic spawner shows), for the car changing over.
function carWaiting(on)
  if (st.carWaiting or false) == on then return end
  st.carWaiting = on or nil
  local gh = rawget(_G, 'guihooks')
  if gh then pcall(gh.trigger, 'app:waiting', on) end
end

function M.raceWith(key)
  local s = st.session
  if not (s and st.route and s.state == 'approach') then return end
  if not recordsHaveCar(key) or not carAvailable(key) then return end
  st.records = nil   -- back to the route's page
  refreshVehicle()
  if st.vehicle == key then M.teleportToStart(); return end
  local _, model, config = routeStore.configPath(key)
  -- the loading icon first; the car's replaced CAR_SWAP_DELAY s later
  -- (pollPendingCar), so it's on screen before the game stalls spawning it
  carWaiting(true)
  -- the old car's vehicle Lua marked, so only the new one answers the pings
  local veh = playerVehicle()
  if veh then pcall(function() veh:queueLuaCommand('__ettOldCar = true') end) end
  st.swapCar = { model = model, config = config, left = CAR_SWAP_DELAY }
  st.message = 'Changing vehicle...'
  pushState()
end

-- The new car's there (or waited long enough): its records, then the start.
local function carChanged()
  st.pendingCar = nil
  carWaiting(false)
  refreshVehicle()
  if st.session and st.route then
    st.session.fastestRun = st.vehicle and routeStore.fastestRunFor(st.route.id, st.vehicle) or nil
    M.teleportToStart()
  end
end

-- The swap's steps, each frame: replace the car once the icon's had time to
-- show; then ask its vehicle Lua every CAR_PING_EVERY s to call carPing.
-- Commands queued on a car run once its vehicle Lua is running, and the old
-- car's was marked (raceWith), so the first answer means the new car has
-- loaded. carChanged then, on a frame of its own (or after CAR_WAIT s).
local function pingCar()
  local veh = playerVehicle()
  if not veh then return end
  local id = veh:getID()
  pcall(function()
    veh:queueLuaCommand("if not __ettOldCar then obj:queueGameEngineLua('extensions.earthTimeTrial.carPing(" .. id .. ")') end")
  end)
end

local function pollPendingCar(dtReal)
  local swap = st.swapCar
  if swap then
    swap.left = swap.left - dtReal
    if swap.left > 0 then return end
    st.swapCar = nil
    st.pendingCar, st.carSpawned, st.carPingLeft = CAR_WAIT, nil, CAR_PING_EVERY
    local cv = rawget(_G, 'core_vehicles')
    local ok, err = pcall(function() return cv.replaceVehicle(swap.model, { config = swap.config }) end)
    if not ok then
      st.pendingCar, st.carSpawned = nil, nil
      carWaiting(false)
      notify('Could not change car: ' .. tostring(err))
      pushState()
    end
    return
  end
  if not st.pendingCar then return end
  st.pendingCar = st.pendingCar - dtReal
  if st.carSpawned or st.pendingCar <= 0 then
    if not st.carSpawned then logm('W', 'Car change: no answer from the new car after ' .. CAR_WAIT .. ' s') end
    st.carSpawned = nil
    carChanged()
    return
  end
  st.carPingLeft = st.carPingLeft - dtReal
  if st.carPingLeft <= 0 then
    st.carPingLeft = CAR_PING_EVERY
    pingCar()
  end
end

-- ---------------------------------------------------------------------------
-- Session events
-- ---------------------------------------------------------------------------

local CANCEL_TEXT = {
  reset = 'Run cancelled: vehicle reset',
  vehicle = 'Run cancelled: vehicle changed',
  teleport = 'Run cancelled: teleported',
  abort = 'Run aborted',
  jump = 'Run cancelled: vehicle reset',
}

local function onFinished()
  local res = st.session.result
  if st.route.type == 'circuit' then
    -- hot lapping stopped: each lap was saved as it was done ('lap' events);
    -- the run's best lap is a record if it beat the record as it stood when
    -- the run began (a first lap ever is one too, with nothing to compare)
    local rec = st.lapRecord
    local isLapPB = st.vehicle ~= nil and res.fastestLap ~= nil and (rec == nil or res.fastestLap < rec.time)
    st.lastResult = { isLapPB = isLapPB, prevFastestLap = rec, fastestLap = res.fastestLap }
    return
  end
  if not st.vehicle then
    -- not a saved config: nothing recorded, and no record to compare with
    st.lastResult = {}
    return
  end
  local isPB, prev = routeStore.recordRun(st.route.id, {
    vehicle = st.vehicle,
    name = st.vehicleName,
    config = st.vehicleConfig,
    total = res.total,
    splits = res.splits,
    date = routeStore.isoNow(),
  })
  st.lastResult = { isPB = isPB, prevFastestRun = prev }
  -- "PB!" over the screen for a moment: a best beaten (not a first run,
  -- which is a best with nothing to beat)
  if isPB and prev then st.pbLeft = PB_SHOW end
  if isPB then
    -- later runs this session compare against the new best
    st.session.fastestRun = { splits = res.splits, total = res.total }
  end
end

-- A hot lap done (circuits): save it now, so a crash or quitting loses at
-- most the lap in progress.
local function onLap(e)
  if not st.vehicle then return end   -- not a saved config: not recorded
  routeStore.recordLap(st.route.id, {
    vehicle = st.vehicle, name = st.vehicleName, config = st.vehicleConfig,
    time = e.time, date = routeStore.isoNow(),
  })
end

-- The game's own countdown sounds, as its scenarios play them: the names
-- count up while the countdown goes down (3 plays UI_Countdown1).
local COUNT_SOUNDS = { [3] = 'event:UI_Countdown1', [2] = 'event:UI_Countdown2', [1] = 'event:UI_Countdown3' }
local GO_SOUND = 'event:UI_CountdownGo'
-- passing a checkpoint, the finish and the line included: the game's race
-- system's sound for its checkpoints, laps and finish
local CHECKPOINT_SOUND = 'event:UI_Checkpoint'

local function playSound(event)
  local engine = rawget(_G, 'Engine')
  if not event or not engine or not engine.Audio then return end
  local ok, err = pcall(function() engine.Audio.playOnce('AudioGui', event) end)
  if not ok then logm('W', 'Could not play ' .. event .. ': ' .. tostring(err)) end
end

-- The car is passing checkpoint i: one still without an altitude takes the
-- car's (heights.passed), and the route is saved.
local function altitudeFromCar(i)
  local p = geo.pose()
  if p and heights.passed(st.route, i, p.alt) then
    logm('I', string.format('%s altitude set from the car: %.2f m', i == 1 and 'Start' or ('Checkpoint ' .. (i - 1)), p.alt))
    routeStore.saveRoute(st.route)
    st.session:invalidate()
  end
end

-- A sprint with cutscenes (the freeCameraAtFinish setting): the finish's
-- slow motion and side-on shot (startFinishShot).
local function finishShotOn()
  return st.route and st.route.type ~= 'circuit' and settings.get('freeCameraAtFinish')
end

-- A sprint with the finishRamp setting: the Metal Ramp (a physics object) on its
-- finish line (finishRamp.lua) to jump, with or without cutscenes.
local function rampOn()
  return st.route and st.route.type ~= 'circuit' and settings.get('finishRamp')
end

-- A route's map (the line its first clean run drove) in game coordinates,
-- for the barriers to find its turns: a function they call when planning
-- (nil without a map, or before the world is there). The last route's is
-- kept (not a new function each frame).
local lineRoute, lineFn = nil, nil
local function barrierLine(route)
  if route == lineRoute and lineFn then return lineFn end
  local f = function()
    local t = route and routeStore.routeTrace(route)
    if not t then return nil end
    local out = {}
    for i, q in ipairs(t.points) do
      local g = geo.toGame(q[1], q[2], 0)
      if not g then return nil end
      out[i] = g
    end
    return out
  end
  lineRoute, lineFn = route, f
  return f
end

-- A route's stored barriers (the sets a clean run planned, if by this
-- planner) in game coordinates, for the barriers to stand instead of
-- planning: a function they call (nil without a current plan). Worked out
-- again after a rebase.
-- preview (editing a route): its stored plan whichever planner or build
-- made it, to see it (a run plans again if it isn't this one's).
local storedFns = {}   -- [preview and 'preview' or 'run'] = { route, fn }
local function storedBarriers(route, preview)
  local slot = preview and 'preview' or 'run'
  local had = storedFns[slot]
  if had and had.route == route then return had.fn end
  local cache, cacheEpoch, cacheOf = nil, nil, nil
  local f = function()
    local b
    if preview then
      b = type(route) == 'table' and type(route.barriers) == 'table' and type(route.barriers.sets) == 'table'
        and route.barriers or nil
    else
      b = routeStore.routeBarriers(route, planAs())
    end
    if not b then return nil end
    local epoch = geo.originEpoch()
    if cache and cacheEpoch == epoch and cacheOf == b then return cache end
    local out = {}
    for i, st in ipairs(b.sets) do
      local g = geo.toGame(st.lat, st.lon, st.alt)
      local d = geo.headingToGame(st.lat, st.lon, st.alt, st.heading)
      if not g or not d then return nil end
      out[i] = { cp = st.cp, type = st.type, x = g.x, y = g.y, z = g.z, arx = d.x, ary = d.y, count = st.count,
                 curve = st.curve }
    end
    cache, cacheEpoch, cacheOf = out, epoch, b
    return out
  end
  storedFns[slot] = { route = route, fn = f }
  return f
end

-- Keeping a plan of the barriers on a run (barriers.record): the map so far,
-- on the run recording it (its samples, in game coordinates, converted as
-- they come and again after a rebase).
local keptLine = { trace = nil, epoch = nil, pts = {} }
local function mapSoFar()
  local t = st.trace
  if not t then return nil end
  local epoch = geo.originEpoch()
  if keptLine.trace ~= t or keptLine.epoch ~= epoch then keptLine = { trace = t, epoch = epoch, pts = {} } end
  local pts = keptLine.pts
  for i = #pts + 1, #t.samples do
    local q = t.samples[i]
    local g = geo.toGame(q[1], q[2], q[3])
    if not g then return nil end
    pts[i] = g
  end
  return pts
end

-- The run's checkpoints in game coordinates (false where not yet known).
local function runFrames()
  local cps = {}
  for i = 1, #st.session.route.checkpoints do cps[i] = st.session:checkpointFrame(i) or false end
  return cps
end

-- Where the car is now (nil without one).
local function carPos()
  local veh = playerVehicle()
  return veh and (carState(veh)) or nil
end

-- The plan of the barriers kept along the way, given the route (with its
-- map), its checkpoints in game coordinates (frames: false where not
-- known), whether it's a circuit and where the car is: stored with the
-- route if every turn of its map was planned (else they're planned as
-- they're driven, as before, and the next clean run tries again). Saves the
-- route unless noSave (the caller saves it). Stops keeping.
local function storePlan(route, frames, circuit, pos, noSave)
  if not barriers.recording() then
    -- (say why, when the route has no plan by this planner)
    if not routeStore.routeBarriers(route, planAs()) then
      logm('I', 'Route ' .. route.id .. ': barriers not stored (no plan kept on this run)')
    end
    return
  end
  if not routeStore.routeTrace(route) then
    barriers.recordStop()
    logm('I', 'Route ' .. route.id .. ': barriers not stored (no route map)')
    return
  end
  local sets, complete, missing = barriers.recordFinish(frames, circuit, pos, barrierLine(route),
    geo.originEpoch())
  if not sets then
    logm('I', 'Route ' .. route.id .. ': barriers not stored (the route map couldn\'t be read)')
    return
  end
  if not complete then
    logm('I', string.format('Route %s: barriers not stored (%d turn(s) not planned)', route.id, missing))
    return
  end
  local out = {}
  for i, q in ipairs(sets) do
    local lat, lon, alt = geo.toGeo(q)
    local lat2, lon2 = geo.toGeo({ x = q.x + 10 * q.arx, y = q.y + 10 * q.ary, z = q.z })
    if not lat or not lat2 then
      logm('W', 'Route ' .. route.id .. ': barriers not stored (positions not converted)')
      return
    end
    out[i] = { cp = q.cp, type = q.type, lat = lat, lon = lon, alt = alt,
               heading = geo.bearing(lat, lon, lat2, lon2), count = q.count }
    -- (a row bent round: degrees each barrier turns from the one before)
    if q.curve and q.curve ~= 0 then out[i].curve = math.floor(q.curve * 10 + 0.5) / 10 end
  end
  local planner, build = planAs()
  routeStore.setBarriers(route, out, planner, build)
  if not noSave and not routeStore.saveRoute(route) then
    logm('W', 'Route ' .. route.id .. ': could not save its barriers')
    return
  end
  logm('I', string.format('Route %s: barriers stored (%d set(s), planner %d%s)', route.id, #out, planner,
    build and (', build ' .. build) or (DEV and ', as a release' or '')))
end

-- A clean run's end (after its map's saved, if it recorded one): the plan
-- of the barriers kept along the way, stored with the route.
local function keepBarriers(pos)
  storePlan(st.route, runFrames(), st.session.circuit, pos)
end

-- Making a new route: its map recorded as it's made (st.trace, as on a
-- run), from the start placed from the car, and its plan of the barriers
-- kept along the way. Each checkpoint placed from the car is where the map
-- may end (st.mapEnd: a sprint's ends at its last); a circuit's ends where
-- the car is on Save, once it's back at the start. Anything that changes
-- the course behind the car (a checkpoint edited, deleted, inserted, or
-- added from the GPS), or moves the car other than by driving (a reset, a
-- teleport, a jump), cancels it, with a notification: the route's first
-- clean run maps it, as before.
mapping = {}

function mapping.start()
  st.trace = traceMod.new()
  st.trace:add(tracePose())
  st.mapEnd = nil
  barriers.recordStart()
  logm('I', 'New route: recording its map as it\'s made')
end

-- Dropped without a word (the route closed).
function mapping.drop()
  if st.trace then barriers.recordStop() end
  st.trace, st.mapEnd = nil, nil
end

function mapping.cancel(why)
  if not st.trace then return end
  mapping.drop()
  logm('I', 'New route: map cancelled (' .. why .. ')')
  notify('Route map cancelled: ' .. why)
  pushState()
end

-- A checkpoint placed from the car (not the start).
function mapping.checkpoint()
  if not st.trace then return end
  st.mapEnd = st.trace:endHere(tracePose())
  if not st.mapEnd then mapping.cancel('the vehicle was moved') end
end

-- Each frame: cps, the checkpoints in game coordinates (false where not
-- known); circuit, the form's box.
function mapping.update(cps, circuit, pos, dtReal)
  if not st.trace then return end
  st.trace:add(tracePose())
  if not st.trace.ok then return mapping.cancel('the vehicle was moved') end
  if pos and not geo.rebasing() then
    barriers.record(cps, circuit, pos, dtReal, mapSoFar, false, geo.originEpoch())
  end
end

-- Save: the map (and plan) given to the route before it's saved, if it
-- ends right. Returns whether it was.
function mapping.finish(route)
  local t, e = st.trace, st.mapEnd
  st.trace, st.mapEnd = nil, nil
  if not t then return false end
  local circuit = route.type == 'circuit'
  local map
  if circuit then
    -- one lap: the car back at the start
    local p, s = geo.pose(), route.checkpoints[1]
    if p and p.lat and s and geo.distance(p.lat, p.lon, s.lat, s.lon) <= (s.width or checkpointDetector.DEFAULT_WIDTH) then
      map = t:finish(p.lat, p.lon, p.alt)
    end
  elseif e then
    -- ends at the finish, what was driven after it left out
    t:cut(e)
    map = t:finish(e.lat, e.lon, e.alt)
  end
  if not map then
    barriers.recordStop()
    logm('I', 'Route ' .. route.id .. ': map not kept (' .. (circuit and 'not back at the start' or 'too short') .. ')')
    return false
  end
  routeStore.setTrace(route, map)
  route.estimatedDistance = math.floor(map.length + 0.5)
  logm('I', string.format('Route %s: map recorded as it was made (%d points, %.0f m)', route.id, #map.points, map.length))
  if gatesRoute(route.cpType) then
    local frames = {}
    for i, g in ipairs(route.checkpoints) do
      local pos = geo.toGame(g.lat, g.lon, g.alt or 0)
      frames[i] = pos and { pos = pos, width = g.width or checkpointDetector.DEFAULT_WIDTH } or false
    end
    storePlan(route, frames, circuit, carPos(), true)
  else
    barriers.recordStop()
  end
  return true
end

-- Where the barriers are stood round while making a route: the car; or,
-- while looking at a checkpoint (the eye) too far off for the car's range to
-- show the barriers round it (barriers.LOOK_AROUND m), that checkpoint, so
-- they're seen as a run would show them. (The road graph there may not have
-- loaded: a route's stored plan doesn't need it.)
local function barrierFocus(frames, carPos)
  local look = st.lookCamera
  local f = look and look.index and frames[look.index]
  if not (f and f.pos and carPos) then return carPos end
  local dx, dy = f.pos.x - carPos.x, f.pos.y - carPos.y
  if math.sqrt(dx * dx + dy * dy) + barriers.LOOK_AROUND <= barriers.RANGE then return carPos end
  return f.pos
end

-- The way the route arrives at a checkpoint (cp, its game frame, and the
-- frame of the checkpoint before), as a gate faces: a gate's heading; else
-- the checkpoint's own saved heading (the car's, placed from the car); or,
-- with none (0: placed from the GPS), from the checkpoint before. nil
-- without any.
local function arrivalDir(cp, frame, before)
  if frame.gate then return frame.gate end
  local h = routeStore.normalHeading(cp.heading)
  if h and h ~= 0 then
    local d = geo.headingToGame(cp.lat, cp.lon, cp.alt or 0, h)
    if d then return { x = d.x, y = d.y } end
  end
  if before then
    local dx, dy = frame.pos.x - before.pos.x, frame.pos.y - before.pos.y
    local l = math.sqrt(dx * dx + dy * dy)
    if l > 1e-6 then return { x = dx / l, y = dy / l } end
  end
end

-- The finish's frame and the way the route arrives at it (arrivalDir).
-- nil, nil without them.
local function finishAndDir()
  local s = st.session
  local n = #st.route.checkpoints
  if n < 2 then return nil end
  local finish = s:checkpointFrame(n)
  if not finish then return nil end
  return finish, arrivalDir(st.route.checkpoints[n], finish, s:checkpointFrame(n - 1))
end

-- Dev: the finish ramp on a sprint's finish while making a route (the
-- devRampWhenEditing setting), placed as in a run. Made again whenever the
-- finish (or the checkpoint before it, its direction) changes; removed once
-- it's off, not a sprint or no longer making a route (clearEditRamp).
local function clearEditRamp()
  if not st.editRampKey then return end
  st.editRampKey = nil
  finishRamp.clear()
end

local function editRamp(cps, last, circuit, carPos)
  if not settings.devGet('devRampWhenEditing', DEV) or circuit or #cps < 2 or not last
      or not last.dir or last.needsAlt then
    clearEditRamp()
    return
  end
  local a, b = cps[#cps - 1], cps[#cps]
  local key = table.concat({ #cps, a.lat, a.lon, b.lat, b.lon, b.alt or '', b.heading or '',
    tostring(last.gate ~= nil) }, ',')
  if key ~= st.editRampKey then
    finishRamp.clear()
    st.editRampKey = key
  end
  finishRamp.update(last.pos, last.dir, carPos)
end

-- Spawned as the car nears the finish in a run, facing the way the route
-- arrives.
local function updateFinishRamp(veh, carPos)
  local s = st.session
  if not rampOn() then return end
  if s.state == 'running' then
    if s:nextCheckpointIndex() ~= #st.route.checkpoints then return end
    local finish, dir = finishAndDir()
    -- (not while its height isn't known: the ramp would be lost)
    if finish and not finish.needsAlt then finishRamp.update(finish.pos, dir, carPos) end
  end
end

local function handleEvents()
  for _, e in ipairs(st.session:popEvents()) do
    if e.event == 'finished' then
      st.runExpanded = true   -- show the result (the player's own choice is kept for the next run)
      -- a sprint's finish ends the map's trace; a circuit stopped before its
      -- first lap was done has none
      if st.route.type ~= 'circuit' then
        finishTrace()
        keepBarriers(carPos())
      else
        st.trace = nil
      end
      barriers.recordStop()   -- (a circuit's plan is kept at its first lap)
      -- a sprint's barriers stay as long as its finish cutscene; a circuit's
      -- (stopped) go at once
      if st.route.type ~= 'circuit' then st.barriersLeft = BARRIERS_AFTER else barriersDown() end
      onFinished()
      clearRunGps()
      -- (a sprint, with cutscenes: slow motion, then the side-on shot)
      if finishShotOn() then startFinishShot() end
    elseif e.event == 'split' then
      playSound(CHECKPOINT_SOUND)
      altitudeFromCar(e.checkpoint)
      if st.trace then st.trace:mark(tracePose()) end
      gpsToNextCheckpoint()
      -- the delta on the best at this checkpoint takes the timer's place for a moment
      -- and the split (since GO), the sector's own time, or at the line the
      -- lap's time takes the footer's middle
      local rows = st.session.rows
      local row = st.route.type == 'circuit' and rows and rows[#rows]
      local t, record = e.time, nil
      if row then t = (row.n == row.total and row.lapTime) or row.time end
      -- a lap that's the run's fastest and beats the lap record as it stood
      -- when the run began (or the first ever): purple, as in the list
      if row and row.n == row.total and (row.delta == nil or row.delta < 0) then
        local rec = st.lapRecord and st.lapRecord.time
        record = type(rec) ~= 'number' or row.lapTime < rec
      end
      st.deltaFlash = { delta = e.delta, time = t, record = record or nil, left = DELTA_SHOW }
    elseif e.event == 'lap' then
      onLap(e)
      if st.trace then finishTrace() end   -- the map is one lap
      keepBarriers(carPos())                 -- (so is the plan of its barriers)
    elseif e.event == 'reset' then
      -- not a clean run: no map from it, nor a plan of the barriers on the
      -- run recording the map (it's planned from the map so far). With a
      -- map, the plan's kept: its turns are planned from the map.
      if st.trace and barriers.recording() then
        barriers.recordStop()
        logm('I', 'Route ' .. st.route.id .. ': no plan of the barriers kept from this run (a reset while recording the map)')
      end
      st.trace = nil
      -- the penalty (already on the clock) takes the timer's place for as
      -- long as a checkpoint's delta would; the next checkpoint's replaces it
      if e.penalty and e.penalty > 0 then st.deltaFlash = { penalty = e.penalty, left = DELTA_SHOW } end
    elseif e.event == 'cancelled' then
      endHold()
      notify(CANCEL_TEXT[e.reason] or 'Run cancelled', 3)
      finishRamp.clear()
      clearRunGps()
      st.trace = nil
      barriers.recordStop()
      barriersDown()
    elseif e.event == 'restart' then
      endHold()
      restoreCamera()
      finishRamp.clear()
      clearRunGps()
      st.trace = nil
      barriers.recordStop()
      barriersDown()
    elseif e.event == 'staged' then
      endHold()   -- (Start: the countdown's own hold from here)
      -- a new run starts as the player last left the times (opened or folded
      -- with the button, kept between play sessions), not as the finish left them
      st.runExpanded = settings.get('timesOpen')
      restoreCamera()
      finishRamp.clear()
      st.deltaFlash, st.goLeft, st.pbLeft = nil, nil, nil
      -- Start pressed: checkpoint 1 is next, the GPS too
      gpsToNextCheckpoint()
    elseif e.event == 'count' then
      playSound(COUNT_SOUNDS[e.n])   -- a longer countdown is silent until 3
    elseif e.event == 'go' then
      playSound(GO_SOUND)
      st.goLeft = GO_SHOW   -- "GO!" over the screen for a moment
      st.message = nil
      -- the route's been driven: lastDriven, for sorting routes by later
      -- (and the car's in the start: its altitude, if it hasn't one)
      st.route.lastDriven = routeStore.isoNow()
      altitudeFromCar(1)
      routeStore.saveRoute(st.route)
      -- no map yet: record it on this run (kept if the run's clean)
      if not st.traceUi then
        st.trace = traceMod.new()
        st.trace:add(tracePose())
      end
      -- no stored plan of the barriers (or one by an older planner): keep
      -- one on this run (stored if it's clean), with barriers off in the
      -- settings too (none stood: they're ready when turned on)
      local planner = planAs()
      local _, why = routeStore.routeBarriers(st.route, planAs())
      if why and gatesRoute(st.route.cpType) then
        barriers.recordStart()
        logm('I', string.format('Route %s: keeping a plan of the barriers on this run (planner %d; stored: %s)',
          st.route.id, planner, why))
      else
        barriers.recordStop()
      end
      -- the car as it is now (its setup may have changed since the route
      -- was loaded), and the records it's up against
      refreshVehicle()
      if st.route.type ~= 'circuit' then
        st.session.fastestRun = st.vehicle and routeStore.fastestRunFor(st.route.id, st.vehicle) or nil
      end
      -- circuits: what a record lap this run has to beat
      if st.route.type == 'circuit' then
        st.lapRecord = st.vehicle and routeStore.lapRecordFor(st.route.id, st.vehicle) or nil
      end
    end
    pushState()
  end
end

-- The Stop button (circuits): end hot lapping, keeping the laps done.
function M.stop()
  if st.session and st.session:stop() then
    handleEvents()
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
  -- the times and the map as they were left last play session
  st.runExpanded = settings.get('timesOpen')
  st.mapOpen = settings.get('mapOpen')
  st.collapsed = settings.get('collapsed')   -- minimised, if it was left so
  -- no user folder yet (the first run, or it was deleted): the default routes
  local okD, errD = pcall(importDefaults)
  if not okD then logm('W', 'Importing the default routes failed: ' .. tostring(errD)) end
  -- the import folder, ready for files (after the defaults: it makes the user folder)
  local okI, errI = pcall(routeStore.ensureImportDir)
  if not okI then logm('W', 'Could not make the import folder: ' .. tostring(errI)) end
  -- TEMP migration (remove later): route maps into their route files
  local okM, moved = pcall(routeStore.migrateTraces)
  if not okM then logm('W', 'Moving route maps failed: ' .. tostring(moved))
  elseif moved > 0 then logm('I', 'Moved ' .. moved .. ' route map(s) into their route files') end
  checkAvailable()
  -- (experimental) barriers: say what they're doing on screen while debugging
  barriers.say = function(text) geo.notify(text, 6) end
  barriers.version = version.mod
  logm('I', 'Barriers (experimental) built in, debug ' .. (barriers.DEBUG and 'on' or 'off')
    .. (settings.devGet('devBarrierDebug', DEV) and ' (shown, and the roads saved)' or ''))
end

-- A gate's heading as a unit game direction, or nil.
local function gateDir(lat, lon, alt, heading)
  local d = geo.headingToGame(lat, lon, alt or 0, heading or 0)
  local l = d and math.sqrt(d.x * d.x + d.y * d.y)
  if l and l > 1e-6 then return { x = d.x / l, y = d.y / l } end
end

local update

-- Each frame: the race markers are declared while
-- drawing (renderer), then made, moved or removed (raceMarkers), whatever
-- the frame ends up drawing; the minimap's marks are collected the same way
-- (minimapMarks), for the minimap's own hook to draw.
function M.onUpdate(dtReal, dtSim, dtRaw)
  raceMarkers.beginFrame()
  minimapMarks.beginFrame()
  update(dtReal, dtSim, dtRaw)
  raceMarkers.endFrame(dtReal, dtSim)
end

update = function(dtReal, dtSim, _dtRaw)
  if st.mode ~= 'recording' then clearEditRamp() end   -- (the dev ramp: only while making a route)
  -- barriers: only during a run and while making a route, on a Gates route
  -- (gatesRoute), and not with them off in the settings (a run keeps a plan
  -- of them all the same)
  barriers.SHOW_DEBUG = settings.devGet('devBarrierDebug', DEV) and true or false
  barriers.OPTIONAL_SHOWN.bendOutside = settings.get('bendBarriers') and true or false
  barriers.OPTIONAL_SHOWN.sideExit = settings.get('exitBarriers') and true or false
  barriers.SHOW_RANGE = settings.get('barrierDistance')
  if (st.mode ~= 'recording' and st.mode ~= 'run') or not settings.get('barriers') then
    barriers.update(nil, false, nil, dtReal)
  end
  -- (keeping a plan: on a run, or making a new route mapped as it's made)
  if st.mode ~= 'run' and not (st.mode == 'recording' and st.trace) then barriers.recordStop() end
  if st.mode == 'unavailable' then
    st.checkTimer = st.checkTimer + dtReal
    if st.checkTimer >= CHECK_INTERVAL then
      st.checkTimer = 0
      checkAvailable()
    end
    return
  end

  -- stop waiting for the reset our own placement causes, if it never came
  if st.ownResetLeft then
    st.ownResetLeft = st.ownResetLeft - dtReal
    if st.ownResetLeft <= 0 then st.ownResetLeft = nil end
  end

  local veh = playerVehicle()
  if not veh then return end

  if st.mode == 'recording' then
    if st.cpTeleportTurnReady and geo.ready() then turnAfterCpTeleport() end
    if geo.ready() then
      local frames = {}
      -- a route of gates: each with its gate's direction, as it would be saved
      local cpType = st.recorder.form and st.recorder.form.cpType
      local gates = cpType == routeStore.CP_GATES
      local headings = gates and st.recorder:gateHeadings(cpType)
      -- a gate being edited: drawn at its draft, as its buttons move it
      local ed = gates and st.recorder.edit
      local byIndex = {}   -- (each checkpoint's, false where not known: for mapping)
      for i, g in ipairs(st.recorder.checkpoints) do
        local h = headings and headings[i]
        if ed and i == ed.index and not ed.carPreview then
          g = ed.point
          h = g.headingSet and g.heading or ed.gateHeading or h
        end
        local pos = geo.toGame(g.lat, g.lon, g.alt or 0)
        if pos then
          local f = { pos = pos, width = g.width, needsAlt = g.needsAlt }
          if gates then f.gate = gateDir(g.lat, g.lon, g.alt, h) end
          -- its arrow, the way through: a gate's; on a Simple route the start's only
          f.arrow = f.gate or (i == 1 and gateDir(g.lat, g.lon, g.alt, g.heading)) or nil
          frames[#frames + 1] = f
        end
        byIndex[i] = (pos and frames[#frames]) or false
      end
      -- a sprint's finish: the way it faces (arrivalDir), for its ramp
      local cps, last = st.recorder.checkpoints, frames[#frames]
      local circuit = st.recorder.form and st.recorder.form.circuit
      if not circuit and #frames >= 2 and #frames == #cps then
        last.dir = arrivalDir(cps[#cps], last, frames[#frames - 1])
      end
      editRamp(cps, last, circuit, carState(veh))
      local carPos = carState(veh)
      mapping.update(byIndex, circuit or false, carPos, dtReal)
      local okDir, dir = pcall(function() return veh:getDirectionVector() end)
      -- a checkpoint's draft moved from the car, in the dialog: where it would go
      local e, preview = st.recorder.edit, nil
      if e and e.carPreview and e.point.lat then
        local pos = geo.toGame(e.point.lat, e.point.lon, e.point.alt or 0)
        if pos then
          preview = { pos = pos, width = e.point.width, start = e.index == 1 }
          if gates then preview.gate = gateDir(e.point.lat, e.point.lon, e.point.alt, e.point.heading or 0) end
          preview.arrow = preview.gate
            or (preview.start and gateDir(e.point.lat, e.point.lon, e.point.alt, e.point.heading)) or nil
        end
      end
      renderer.drawRecorder(frames, carPos, okDir and dir and { x = dir.x, y = dir.y } or nil,
        st.recorder.form and st.recorder.form.circuit or false, preview)
      -- (an edited route's map, until the edit changes its course)
      local ed = st.recorder.editing
      if ed and ed.original and not ed.barrierLine then
        ed.barrierLine = function()
          local form = st.recorder.form
          if st.recorder:changesCourse(ed.original, form and form.circuit or false) then return nil end
          return barrierLine(ed.original)()
        end
        -- (and its stored barriers, as long)
        ed.storedBarriers = function()
          local form = st.recorder.form
          if st.recorder:changesCourse(ed.original, form and form.circuit or false) then return nil end
          return storedBarriers(ed.original, true)()
        end
      end
      local line = ed and ed.barrierLine
      -- (none on a route not mapped yet, a new one, or one whose course the
      -- edit changes: its turns only guessed till a clean run maps it)
      local form = st.recorder.form
      local mapped = ed and ed.original and routeStore.routeTrace(ed.original)
        and not st.recorder:changesCourse(ed.original, form and form.circuit or false)
      if settings.get('barriers') and mapped and gatesRoute(form and form.cpType) then
        barriers.update(frames, circuit or false, barrierFocus(frames, carPos), dtReal,
          geo.originEpoch(), geo.rebasing(), line, ed.storedBarriers)
      else
        barriers.update(nil, false, nil, dtReal)
      end
    end
    -- Add from GPS is greyed out without a new destination: tell the app when
    -- one is set, changed or cleared on the world map; and how far the car is
    -- from the last checkpoint, as it changes (to the metre)
    st.uiTimer = st.uiTimer + dtReal
    if st.uiTimer >= UI_INTERVAL then
      st.uiTimer = 0
      local set = gpsKey()
      local dist = lastCheckpointDistance()
      local leg = insertionLeg()
      local editDist = editDistance()
      local _, cpDistKey = checkpointDistances()
      -- the eye's camera left by the player (the camera key): not looking now
      if st.lookCamera and rawget(_G, 'core_camera') and not stillLooking(st.lookCamera) then
        st.lookCamera = nil
        pushState()
      end
      if set ~= st.gpsSetShown or dist ~= st.lastCpDistance or leg ~= st.insertLegShown
          or editDist ~= st.editDistShown or cpDistKey ~= st.cpDistShown then
        st.gpsSetShown = set
        st.lastCpDistance = dist
        st.insertLegShown = leg
        pushState()
      end
    end
    return
  end

  -- the route list's distances (and its order, nearest first) follow the
  -- car while the list or Home shows them
  if st.mode == 'idle' and (st.routesOpen or currentTab() == 'home') then
    st.routesTimer = (st.routesTimer or 0) + dtReal
    if st.routesTimer >= ROUTES_REFRESH then
      st.routesTimer = 0
      pushRoutes()
    end
  end

  if st.mode ~= 'run' or not st.session then return end

  -- after "Teleport to start": turn the car to the start's heading
  if st.turnPending and geo.ready() then turnToStart() end

  local pos, speed = carState(veh)
  st.session:update({ pos = pos, speed = speed, dt = dtSim, dtReal = dtReal, shape = carShape(veh, pos) })
  pollPendingCar(dtReal)
  pollCutscene(dtReal)
  if st.trace and st.session.state == 'running' then st.trace:add(tracePose()) end
  handleEvents()
  syncFreeze()
  pollHold(veh, dtReal)

  if geo.ready() then
    local okDir, dir = pcall(function() return veh:getDirectionVector() end)
    renderer.drawSession(st.session, pos, true, okDir and dir and { x = dir.x, y = dir.y } or nil,
      { noLabels = not settings.get('showLabels'),
        flagLift = rampOn() and finishRamp.height() or nil })
    updateFinishRamp(veh, pos)
    local cps = runFrames()
    local route = st.session.route
    -- (up from Start, or a run started by itself after a teleport; none
    -- till the route's mapped, its turns only guessed before: the mapping
    -- run keeps a plan all the same)
    local rs = st.session.state
    if rs == 'staged' or rs == 'running' then st.barriersUp = true end
    if st.barriersLeft then
      st.barriersLeft = st.barriersLeft - dtReal
      if st.barriersLeft <= 0 then barriersDown() end
    end
    if settings.get('barriers') and st.barriersUp and routeStore.routeTrace(route) and gatesRoute(route.cpType) then
      barriers.update(cps, st.session.circuit, pos, dtReal, geo.originEpoch(), geo.rebasing(), barrierLine(route),
        storedBarriers(route))
    else
      barriers.update(nil, false, nil, dtReal)
    end
    -- keeping a plan: from the map so far on the run recording it, else the map
    if barriers.recording() and st.session.state == 'running' and not geo.rebasing() then
      local epoch = geo.originEpoch()
      if st.trace then barriers.record(cps, st.session.circuit, pos, dtReal, mapSoFar, false, epoch)
      else barriers.record(cps, st.session.circuit, pos, dtReal, barrierLine(route), true, epoch) end
    end
    st.altTimer = st.altTimer + dtReal
    if st.altTimer >= 1 then
      st.altTimer = 0
      fillAltitudes(pos)
    end
  end

  if st.goLeft then
    st.goLeft = st.goLeft - dtReal
    if st.goLeft <= 0 then
      st.goLeft = nil
      pushState()
    end
  end
  if st.pbLeft then
    st.pbLeft = st.pbLeft - dtReal
    if st.pbLeft <= 0 or st.session.state ~= 'finished' then
      st.pbLeft = nil
      pushState()
    end
  end
  pollFinishShot(dtReal)
  if st.deltaFlash then
    st.deltaFlash.left = st.deltaFlash.left - dtReal
    if st.deltaFlash.left <= 0 then
      st.deltaFlash = nil
      pushState()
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
  if st.mode == 'recording' then mapping.cancel('teleported') end
  if st.session then
    st.session:onTeleported()
    handleEvents()
  end
end

function M.onBeamNGEarthWorldReady(_info)
  pushRoutes()   -- after a teleport: the distances to the routes changed
  -- a teleport to a checkpoint while making a route: turn the car next frame
  if st.cpTeleportPending then
    st.cpTeleportPending = false
    st.cpTeleportTurnReady = true
  end
  if st.pendingTeleport then
    st.pendingTeleport = false
    if st.session then startTurn() end
    pushState()
  end
end

-- Game hooks for the cancel rules (and resets) ------------------------------------------------

function M.onVehicleResetted(vehId)
  local veh = playerVehicle()
  if st.mode == 'recording' and veh and veh:getID() == vehId then mapping.cancel('vehicle reset') end
  if st.session and veh and veh:getID() == vehId then
    -- our own placement at the start isn't the player's reset (it would
    -- cancel the countdown it comes with)
    if st.ownResetLeft then
      st.ownResetLeft = nil
      st.holdBase = nil   -- (the controls as the reset leaves them: the hold's start)
      syncFreeze(true)   -- the reset undid the freeze
    else
      endHold()   -- (the player's own reset: they're driving)
      st.session:onReset()   -- allowed during a run; cancels during the countdown
    end
    handleEvents()
    refreshVehicle()   -- (changing parts resets the car)
    pushState()
  end
end

-- The game's minimap (0.40) asks every frame for anything to draw on it:
-- the checkpoints marked this frame (minimapMarks).
function M.onDrawOnMinimap(_td)
  minimapMarks.draw()
end

-- The level ending: its objects go with it, the race markers among them.
function M.onClientEndMission()
  endFinishShot()   -- (never left in slow motion,
  endCutscene(false)   -- or with the UI hidden)
  raceMarkers.clear()
  finishRamp.clear()
  barriers.clear(false)   -- (the level's objects go with it: no collision rebuild)
end

function M.onExtensionUnloaded()
  endFinishShot()   -- (never left in slow motion,
  endCutscene(false)   -- or with the UI hidden)
  raceMarkers.clear()
  finishRamp.clear()
  barriers.clear(true)
  if st.frozenVehId then
    local veh = vehicleById(st.frozenVehId)
    if veh then setFreeze(veh, false) end
    st.frozenVehId = nil
  end
end

-- Restart with a record's car: the new car's vehicle Lua answering a ping
-- (pollPendingCar), so it has loaded. (A car replaced in place fires neither
-- onVehicleSpawned nor onVehicleMapmgrUpdate, seen in game.) Acted on next
-- frame, for the player's car, while waiting.
function M.carPing(vehId)
  if not st.pendingCar or st.carSpawned then return end
  local veh = playerVehicle()
  if veh and veh:getID() == vehId then
    st.carSpawned = true
    logm('I', string.format('Car changed (answered after %.1f s)', CAR_WAIT - st.pendingCar))
  end
end

function M.onVehicleSwitched(_oldId, _newId, _player)
  endHold()
  endCutscene(false)
  if st.session then
    st.session:cancel('vehicle')
    handleEvents()
    syncFreeze()   -- let the old car go
    -- records are per car (model and config): the new car's from now on
    refreshVehicle()
    st.session.fastestRun = st.vehicle and routeStore.fastestRunFor(st.route.id, st.vehicle)
  end
end

return M
