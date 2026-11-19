-- recorder: turns the route creation overlay's button presses into gates.
-- Pure Lua: the pose and GPS readings are passed in.

local geoMath = require('earthTimeTrial/geo')

local M = {}

M.DEFAULT_WIDTH = 12
M.MIN_WIDTH, M.MAX_WIDTH = 3, 60

local Recorder = {}
Recorder.__index = Recorder

function M.new(opts)
  opts = opts or {}
  return setmetatable({
    gates = {},
    defaultWidth = opts.defaultWidth or M.DEFAULT_WIDTH,
  }, Recorder)
end

local function round(v, places)
  local m = 10 ^ places
  return math.floor(v * m + 0.5) / m
end

-- Add a gate at the car. pose: beamngEarth_api.pose().
function Recorder:addFromCar(pose)
  if not pose or not pose.lat then return nil, 'No position yet' end
  if pose.camera or pose.heading == nil then return nil, 'Get in a car to add a gate from it' end
  local g = {
    lat = round(pose.lat, 7),
    lon = round(pose.lon, 7),
    alt = round(pose.alt or 0, 2),
    heading = round(pose.heading % 360, 1),
    width = self.defaultWidth,
  }
  self.gates[#self.gates + 1] = g
  return g
end

-- Heading for a GPS gate: the direction of the last stretch of the planned
-- route (which arrives along the road), else from the previous gate.
function M.gpsHeading(gps, gpsRoute, prev)
  local pts = gpsRoute and gpsRoute.points
  if pts and #pts >= 2 then
    local last = pts[#pts]
    for i = #pts - 1, 1, -1 do
      local p = pts[i]
      if geoMath.distance(p.lat or p[1], p.lon or p[2], last.lat or last[1], last.lon or last[2]) > 2 then
        return geoMath.bearing(p.lat or p[1], p.lon or p[2], last.lat or last[1], last.lon or last[2])
      end
    end
  end
  if prev then return geoMath.bearing(prev.lat, prev.lon, gps.lat, gps.lon) end
  return nil
end

-- Add a gate at the GPS destination set on BeamNG.Earth's world map.
-- gps: api.gps(); gpsRoute: api.gpsRoute() or nil; alt: ground altitude if
-- already known, else the gate is marked as needing one.
function Recorder:addFromGps(gps, gpsRoute, alt, fallbackHeading)
  if not gps or not gps.lat then return nil, 'Set a destination on the world map (M) first' end
  local prev = self.gates[#self.gates]
  local heading = M.gpsHeading(gps, gpsRoute, prev) or fallbackHeading or 0
  local g = {
    lat = round(gps.lat, 7),
    lon = round(gps.lon, 7),
    alt = alt and round(alt, 2) or nil,
    needsAlt = (alt == nil) or nil,
    heading = round(heading % 360, 1),
    width = self.defaultWidth,
  }
  self.gates[#self.gates + 1] = g
  return g
end

function Recorder:undo()
  return table.remove(self.gates)
end

function Recorder:setWidth(i, w)
  local g = self.gates[i]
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
  if #self.gates < 2 then return nil, 'A route needs at least two gates' end
  local circuit = opts.circuit and true or false
  local laps = circuit and math.max(1, math.floor(tonumber(opts.laps) or 1)) or 1
  local gates = {}
  for i, g in ipairs(self.gates) do
    gates[i] = { lat = g.lat, lon = g.lon, alt = g.alt, heading = g.heading, width = g.width, needsAlt = g.needsAlt }
  end
  return {
    format = 1,
    id = opts.id,
    name = name,
    type = circuit and 'circuit' or 'sprint',
    laps = laps,
    createdAt = opts.createdAt,
    createdWith = opts.createdWith,
    gates = gates,
  }
end

return M
