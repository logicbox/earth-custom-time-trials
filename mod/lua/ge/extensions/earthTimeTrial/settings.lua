-- settings: the player's settings, saved as JSON under the user folder so they
-- survive mod updates:
--
--   settings/earthTimeTrial/settings.json
--
-- Missing or unreadable values fall back to the defaults. File access goes
-- through a small backend (BeamNG's jsonReadFile / jsonWriteFile by default)
-- so tests can swap in an in-memory one. (A settings page will come later.)

local M = {}

M.PATH = 'settings/earthTimeTrial/settings.json'

M.DEFAULTS = {
  gpsToNextCheckpoint = true,   -- point the GPS at the next checkpoint during a run
  placeCarAtStart = true,       -- Start sets the car down behind the start line (earthTimeTrial.lua)
  roadSnapGps = false,          -- move GPS checkpoints onto the nearest road's centre line (roadSnap.lua)
  showLabels = false,           -- label the checkpoints during a run (always while making a route)
  useArrows = false,            -- the which-way sign in the next checkpoint during a run (renderer.lua)
  debugCylinders = false,       -- Simple checkpoints as the debugDrawer columns, not race markers (renderer.lua)
  freeCameraAtFinish = true,    -- the free camera at a sprint's finish, for FREE_CAMERA_SHOW s (earthTimeTrial.lua)
}

-- What the app was last left showing, kept in the same file so it lasts
-- between play sessions. Not settings: not in all(), so not in the settings
-- panel.
M.UI_DEFAULTS = {
  timesOpen = false,   -- a loaded route's timing list opened (its fold button)
  mapOpen = false,     -- the compass tab's course map opened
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
        -- only keep a saved value of the default's type
        if type(data[k]) == type(d) then cache[k] = data[k] end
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

-- Is value a valid value for a known setting?
function M.valid(key, value)
  local default = M.DEFAULTS[key]
  return default ~= nil and type(value) == type(default)
end

-- Change a known setting (or kept UI state) and save. Returns ok.
function M.set(key, value)
  local d = default(key)
  if d == nil or type(value) ~= type(d) then return false end
  load()[key] = value
  return pcall(io_().write, M.PATH, cache) and true or false
end

return M
