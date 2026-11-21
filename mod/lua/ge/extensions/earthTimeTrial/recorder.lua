-- recorder: turns the route creation overlay's button presses into checkpoints.
-- Pure Lua: the pose and GPS readings are passed in.

local checkpointDetector = require('earthTimeTrial/checkpointDetector')

local M = {}

M.DEFAULT_WIDTH = checkpointDetector.DEFAULT_WIDTH  -- cylinder diameter, m
M.MIN_WIDTH, M.MAX_WIDTH = 3, 60

local Recorder = {}
Recorder.__index = Recorder

function M.new(opts)
  opts = opts or {}
  return setmetatable({
    checkpoints = {},
    defaultWidth = opts.defaultWidth or M.DEFAULT_WIDTH,
  }, Recorder)
end

local function round(v, places)
  local m = 10 ^ places
  return math.floor(v * m + 0.5) / m
end

-- Add a checkpoint at the car. pose: beamngEarth_api.pose().
function Recorder:addFromCar(pose)
  if not pose or not pose.lat then return nil, 'No position yet' end
  if pose.camera then return nil, 'Get in a car to add a checkpoint from it' end
  local g = {
    lat = round(pose.lat, 7),
    lon = round(pose.lon, 7),
    alt = round(pose.alt or 0, 2),
    width = self.defaultWidth,
    -- the car's heading: the start's is what the car faces after a teleport;
    -- the others are stored but not used yet
    heading = type(pose.heading) == 'number' and round(pose.heading % 360, 1) % 360 or 0,
  }
  self.checkpoints[#self.checkpoints + 1] = g
  return g
end

-- Add a checkpoint at the GPS destination set on BeamNG.Earth's world map.
-- gps: api.gps(). It has no altitude yet: that is measured when the car comes
-- near (heights.lua), since the terrain there usually hasn't streamed in.
function Recorder:addFromGps(gps)
  -- the start needs a heading, which only the car gives
  if #self.checkpoints == 0 then return nil, 'Add the start from the car' end
  if not gps or not gps.lat then return nil, 'Set a destination on the world map (M) first' end
  local g = {
    lat = round(gps.lat, 7),
    lon = round(gps.lon, 7),
    needsAlt = true,
    width = self.defaultWidth,
    heading = 0,   -- a GPS point has no direction (and only the start's is used)
  }
  self.checkpoints[#self.checkpoints + 1] = g
  return g
end

function Recorder:undo()
  return table.remove(self.checkpoints)
end

function Recorder:setWidth(i, w)
  local g = self.checkpoints[i]
  w = tonumber(w)
  if not g or not w then return false end
  g.width = math.max(M.MIN_WIDTH, math.min(M.MAX_WIDTH, w))
  return true
end

-- Build a route table ready for routeStore.saveRoute.
-- opts: { name, circuit = bool, laps, id, createdAt, createdWith }
function Recorder:build(opts)
  local name = opts.name and opts.name:gsub('^%s+', ''):gsub('%s+$', '') or ''
  if name == '' then return nil, 'Give the route a name' end
  if #self.checkpoints < 2 then return nil, 'A route needs at least two checkpoints' end
  local circuit = opts.circuit and true or false
  local laps = circuit and math.max(1, math.floor(tonumber(opts.laps) or 1)) or 1
  local checkpoints = {}
  for i, g in ipairs(self.checkpoints) do
    checkpoints[i] = { lat = g.lat, lon = g.lon, alt = g.alt, heading = g.heading or 0, width = g.width,
                       needsAlt = g.needsAlt }
  end
  return {
    format = 1,
    id = opts.id,
    name = name,
    type = circuit and 'circuit' or 'sprint',
    laps = laps,
    createdAt = opts.createdAt,
    createdWith = opts.createdWith,
    checkpoints = checkpoints,
  }
end

return M
