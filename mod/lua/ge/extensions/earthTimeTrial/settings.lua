-- settings: the player's settings, saved as JSON under the user folder so they
-- survive mod updates:
--
--   settings/earthTimeTrial/settings.json
--
-- Missing or unreadable values fall back to the defaults. File access goes
-- through a small backend (BeamNG's jsonReadFile / jsonWriteFile by default)
-- so tests can swap in an in-memory one. (A settings page will come later.)

local checkpointDetector = require('earthTimeTrial/checkpointDetector')

local M = {}

M.PATH = 'settings/earthTimeTrial/settings.json'

M.DEFAULTS = {
  gpsToNextCheckpoint = true,   -- point the GPS at the next checkpoint during a run
  placeCarAtStart = true,       -- Start sets the car down behind the start line (earthTimeTrial.lua)
  roadSnapGps = false,          -- move GPS checkpoints onto the nearest road's centre line (roadSnap.lua)
  -- dev builds only (DEV_KEYS): shown and read only in a dev build
  devRampWhenEditing = false,   -- the finish ramp (finishRamp.lua) on a sprint's finish while making a route
  devBarrierDebug = false,      -- the barriers' debugging: on screen, their arrows and labels drawn, and the
                                -- roads saved (barriers_debug.json); beamng.log's lines either way (barriers.lua)
  devBarrierPlanner = 0,        -- plan barriers as a release would with this planner version (stored with no
                                -- build, a stored plan of it stood); 0: as this build (earthTimeTrial.lua)
  showLabels = false,           -- label the checkpoints during a run (always while making a route)
  useArrows = false,            -- the which-way sign in the next checkpoint during a run (renderer.lua)
  checkpointWidth = checkpointDetector.DEFAULT_WIDTH,   -- m: new checkpoints' width (recorder.lua)
  debugCylinders = false,       -- Simple checkpoints as the debugDrawer columns, not race markers (renderer.lua)
  barriers = true,              -- (experimental) concrete barriers across wrong turns during a run, and while making a
                                -- route; off: none stood (a run still keeps a plan of them) (barriers.lua)
  bendBarriers = true,          -- with barriers: rows on the outside of sharp bends too (bendOutside: optional,
                                -- planned and kept either way) (barriers.lua)
  exitBarriers = false,         -- with barriers: rows across every road off the route at its junctions, the race
                                -- barrier (sideExit: optional, planned and kept either way) (barriers.lua)
  barrierDistance = 600,        -- m from the car: barriers stood within this (RANGES), turns' and a stored plan's
                                -- sets; exits planned during a run nearer still (barriers.lua SHOW_RANGE, EXIT_RANGE)
  hideSectorTimes = true,       -- a circuit's timing list: lap rows only, no sector rows (the app)
  freeCameraAtFinish = true,    -- "Enable Cutscenes": the start cutscene on a route's first Start, and a
                                -- sprint finish's slow motion and side-on shot (earthTimeTrial.lua); the key
                                -- kept from when it was the free camera at the finish, so saved settings carry over
}

-- Settings for dev builds only: the settings panel shows them, and
-- devGet reads them, only when isDevVersion says the build is one.
M.DEV_KEYS = { devRampWhenEditing = true, devBarrierDebug = true, devBarrierPlanner = true }

-- Is this a dev build? Any version but a plain X.Y.Z (a release's): a build
-- past a tag (1.1.1-6-gabc1234, -dirty), or 0.0.0-dev unzipped from the repo.
function M.isDevVersion(v)
  return type(v) ~= 'string' or not v:match('^%d+%.%d+%.%d+$')
end

-- What the app was last left showing, kept in the same file so it lasts
-- between play sessions. Not settings: not in all(), so not in the settings
-- panel.
M.UI_DEFAULTS = {
  timesOpen = false,   -- a loaded route's timing list opened (its fold button)
  mapOpen = false,     -- the compass tab's course map opened
  collapsed = false,   -- the app minimised to its nav bar (Home's collapse button)
}

local function default(key)
  local d = M.DEFAULTS[key]
  if d == nil then d = M.UI_DEFAULTS[key] end
  return d
end

local backend, cache

local function gameBackend()
  return {
    read = function(path) return jsonReadFile(path) end,
    write = function(path, data) return jsonWriteFile(path, data, true) end,
  }
end

function M.setBackend(b) backend, cache = b, nil end

local function io_()
  if not backend then backend = gameBackend() end
  return backend
end

local function load()
  if cache then return cache end
  local ok, data = pcall(io_().read, M.PATH)
  cache = {}
  if ok and type(data) == 'table' then
    for _, defaults in ipairs({ M.DEFAULTS, M.UI_DEFAULTS }) do
      for k, d in pairs(defaults) do
        -- only keep a saved value of the default's type (and in range, and
        -- whole if it must be)
        local v, r = data[k], M.RANGES[k]
        if type(v) == type(d) and (not r or (v >= r[1] and v <= r[2])) and not (M.WHOLE[k] and v % 1 ~= 0) then
          cache[k] = v
        end
      end
    end
  end
  return cache
end

-- A setting's (or kept UI state's) value: the saved one, else the default.
function M.get(key)
  local v = load()[key]
  if v == nil then return default(key) end
  return v
end

-- Every setting's current value (a copy).
function M.all()
  local out = {}
  for k in pairs(M.DEFAULTS) do out[k] = M.get(k) end
  return out
end

-- A dev setting's value: false (or nil) unless dev, a dev build.
function M.devGet(key, dev)
  if not dev or not M.DEV_KEYS[key] then return nil end
  return M.get(key)
end

-- Number settings' ranges: { min, max }.
M.RANGES = { checkpointWidth = { checkpointDetector.MIN_WIDTH, checkpointDetector.MAX_WIDTH },
             barrierDistance = { 300, 900 },   -- (900: barriers.RANGE, BeamNG.Earth's roads loaded to ~960 m)
             devBarrierPlanner = { 0, 999 } }
-- Number settings that are whole numbers.
M.WHOLE = { barrierDistance = true, devBarrierPlanner = true }

-- Is value a valid value for a known setting?
function M.valid(key, value)
  local default = M.DEFAULTS[key]
  if default == nil or type(value) ~= type(default) then return false end
  if M.WHOLE[key] and value % 1 ~= 0 then return false end
  local r = M.RANGES[key]
  return not r or (value == value and value >= r[1] and value <= r[2])
end

-- Change a known setting (or kept UI state) and save. Returns ok.
function M.set(key, value)
  local d = default(key)
  if d == nil or type(value) ~= type(d) then return false end
  if M.DEFAULTS[key] ~= nil and not M.valid(key, value) then return false end
  load()[key] = value
  return pcall(io_().write, M.PATH, cache) and true or false
end

return M
