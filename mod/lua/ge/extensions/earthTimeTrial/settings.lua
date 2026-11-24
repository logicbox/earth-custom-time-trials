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
  roadSnapGps = false,          -- move GPS checkpoints onto the nearest road's centre line (roadSnap.lua)
  showLabels = false,           -- label the checkpoints during a run (always while making a route)
}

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
    for k, default in pairs(M.DEFAULTS) do
      -- only keep a saved value of the default's type
      if type(data[k]) == type(default) then cache[k] = data[k] end
    end
  end
  return cache
end

-- A setting's value: the saved one, else the default.
function M.get(key)
  local v = load()[key]
  if v == nil then return M.DEFAULTS[key] end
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

-- Change a known setting and save. Returns ok.
function M.set(key, value)
  local default = M.DEFAULTS[key]
  if default == nil or type(value) ~= type(default) then return false end
  load()[key] = value
  return pcall(io_().write, M.PATH, cache) and true or false
end

return M
