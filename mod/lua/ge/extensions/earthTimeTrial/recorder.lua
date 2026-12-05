-- recorder: turns the route creation panel's button presses into checkpoints.
-- Pure Lua: the pose and GPS readings are passed in.

local checkpointDetector = require('earthTimeTrial/checkpointDetector')
local geo = require('earthTimeTrial/geo')

local M = {}

M.DEFAULT_WIDTH = checkpointDetector.DEFAULT_WIDTH  -- cylinder diameter, m
M.MIN_WIDTH, M.MAX_WIDTH = checkpointDetector.MIN_WIDTH, checkpointDetector.MAX_WIDTH
M.CIRCUIT_MIN = 3   -- checkpoints, the start included, before a route can be a circuit

local Recorder = {}
Recorder.__index = Recorder

function M.new(opts)
  opts = opts or {}
  return setmetatable({
    checkpoints = {},
    defaultWidth = opts.defaultWidth or M.DEFAULT_WIDTH,
  }, Recorder)
end

-- A recorder holding a saved route, to edit it (Edit Route): its
-- checkpoints, and `form` with its name and type. A checkpoint still waiting
-- for its altitude counts as placed from the map (fromGps), so the app asks
-- for a test drive.
function M.fromRoute(route, opts)
  local r = M.new(opts)
  for i, c in ipairs(route.checkpoints or {}) do
    r.checkpoints[i] = { lat = c.lat, lon = c.lon, alt = c.alt, heading = c.heading or 0,
                         width = c.width or M.DEFAULT_WIDTH, needsAlt = c.needsAlt or nil,
                         fromGps = c.needsAlt or nil }
  end
  r.form = { name = route.name or '', circuit = route.type == 'circuit', cpType = route.cpType or 1 }
  return r
end

local function round(v, places)
  local m = 10 ^ places
  return math.floor(v * m + 0.5) / m
end

-- Would saving these checkpoints (and this type, and kind of checkpoint)
-- change the route's course from `route` as it was saved? Its positions,
-- widths, the start's heading (where the car is set down), how many there
-- are, sprint / circuit, or the kind of checkpoint; with gates, every
-- checkpoint's heading (the way its line lies). Altitudes and the name don't
-- count. Then its times no longer match it. cpType: nil for the route's own.
function Recorder:changesCourse(route, circuit, cpType)
  local old = route.checkpoints or {}
  if (route.type == 'circuit') ~= (circuit and true or false) then return true end
  local oldType = route.cpType or 1
  cpType = cpType or oldType
  if cpType ~= oldType then return true end
  if #old ~= #self.checkpoints then return true end
  local headings = self:gateHeadings(cpType)
  for i, g in ipairs(self.checkpoints) do
    local o = old[i]
    if g.lat ~= o.lat or g.lon ~= o.lon or (g.width or 0) ~= (o.width or 0) then return true end
    if (i == 1 or cpType == M.CP_GATES) and (headings[i] or 0) ~= (o.heading or 0) then return true end
  end
  return false
end

-- Are the checkpoints any different from `route`'s as saved: how many, or
-- any checkpoint's position, altitude, heading, width or waiting for its
-- altitude? (Unlike changesCourse, an altitude or a heading counts: saving
-- would write it.) The app's Save is disabled until something changes.
function Recorder:differsFrom(route)
  local old = route.checkpoints or {}
  if #old ~= #self.checkpoints then return true end
  for i, g in ipairs(self.checkpoints) do
    local o = old[i]
    if g.lat ~= o.lat or g.lon ~= o.lon or g.alt ~= o.alt or (g.heading or 0) ~= (o.heading or 0)
        or (g.width or 0) ~= (o.width or 0) or (g.needsAlt and true or false) ~= (o.needsAlt and true or false) then
      return true
    end
  end
  return false
end

-- Each checkpoint's heading as it would be saved: its own, except that with
-- gates (cpType 2) a checkpoint with none (placed from the GPS and not set by
-- hand, or 0) faces along the line from the checkpoint before it (the start:
-- towards the next), so its gate lies across that line.
M.CP_GATES = 2
function Recorder:gateHeadings(cpType)
  local cps, out = self.checkpoints, {}
  for i, g in ipairs(cps) do
    local h = g.heading or 0
    if cpType == M.CP_GATES and ((g.fromGps and not g.headingSet) or h == 0) then
      local a, b = cps[i - 1], g
      if not a then a, b = g, cps[i + 1] end
      if a and b and (a.lat ~= b.lat or a.lon ~= b.lon) then
        h = round(geo.bearing(a.lat, a.lon, b.lat, b.lon) % 360, 1) % 360
      end
    end
    out[i] = h
  end
  return out
end


-- A checkpoint position from the car. pose: beamngEarth_api.pose(). Returns
-- { lat, lon, alt, heading }, or nil, why.
function M.pointFromCar(pose)
  if not pose or not pose.lat then return nil, 'No position yet' end
  if pose.camera then return nil, 'Get in a car to place a checkpoint from it' end
  return {
    lat = round(pose.lat, 7),
    lon = round(pose.lon, 7),
    alt = round(pose.alt or 0, 2),
    -- the car's heading: the start's is what the car faces after a teleport;
    -- the others are stored but not used yet
    heading = type(pose.heading) == 'number' and round(pose.heading % 360, 1) % 360 or 0,
  }
end

-- A checkpoint position from the GPS destination set on BeamNG.Earth's world
-- map. gps: api.gps(). It has no altitude yet: that is measured when the car
-- comes near (heights.lua), since the terrain there usually hasn't streamed
-- in. Nor a direction (and only the start's is used).
-- at: { lat, lon } to put it at instead (the destination moved onto the
-- road, roadSnap.lua); the destination itself is kept in `src` (not saved),
-- so Add from GPS still waits for a new one.
function M.pointFromGps(gps, at)
  if not gps or not gps.lat then return nil, 'Set a destination on the world map (M) first' end
  local p = {
    lat = round((at or gps).lat, 7),
    lon = round((at or gps).lon, 7),
    needsAlt = true,
    heading = 0,
    fromGps = true,   -- placed from the map, not driven: the app asks for a test drive (not saved)
  }
  if at then p.src = { lat = round(gps.lat, 7), lon = round(gps.lon, 7) } end
  return p
end

-- A checkpoint position typed in (decimal degrees), as from the GPS: no
-- altitude or direction yet. nil, why if it isn't a place.
function M.pointFromText(lat, lon)
  lat, lon = tonumber(lat), tonumber(lon)
  if not lat or not lon or lat < -90 or lat > 90 or lon < -180 or lon > 180 then
    return nil, 'Not a position: give latitude, longitude in degrees'
  end
  local p = M.pointFromGps({ lat = lat, lon = lon })
  return p
end

-- Set a point's altitude (m; nil: none yet, measured when the car comes
-- near), heading (degrees, wrapped into 0..360) or width (diameter in m,
-- MIN_WIDTH..MAX_WIDTH), as typed in the editor's Advanced section. Returns
-- ok, or nil, why.
function M.setPointField(p, field, value)
  if field == 'alt' then
    if value == nil or value == '' then
      p.alt, p.needsAlt = nil, true
      return true
    end
    local v = tonumber(value)
    if not v or v ~= v or math.abs(v) > 9000 then return nil, 'Not an altitude' end
    p.alt, p.needsAlt = round(v, 2), nil
    return true
  elseif field == 'heading' then
    local v = tonumber(value)
    if not v or v ~= v or math.abs(v) == math.huge then return nil, 'Not a heading: give degrees from north' end
    p.heading, p.headingSet = round(v % 360, 1) % 360, true
    return true
  elseif field == 'width' then
    local v = tonumber(value)
    if not v or v ~= v or v < M.MIN_WIDTH or v > M.MAX_WIDTH then
      return nil, string.format('Width: %d to %d m', M.MIN_WIDTH, M.MAX_WIDTH)
    end
    p.width = round(v, 1)
    return true
  end
  return nil, 'Unknown field'
end

-- Nudge a point (a gate's edit, its buttons): what = 'heading' (degrees,
-- + clockwise, from baseHeading if it has none set: the heading its gate
-- shows), 'forward' / 'right' (metres along the way it faces, or across it;
-- - for back / left), 'width' (metres,
-- kept within MIN_WIDTH..MAX_WIDTH) or 'alt' (metres; not without a height
-- yet). Returns ok, or nil, why.
function M.nudgePoint(p, what, amount, baseHeading)
  amount = tonumber(amount)
  if not p or not p.lat or not amount or amount ~= amount or math.abs(amount) == math.huge then
    return nil, 'Not a step'
  end
  local h = p.headingSet and p.heading or baseHeading or p.heading or 0   -- (the way its gate faces)
  if what == 'heading' then
    p.heading, p.headingSet = round((h + amount) % 360, 1) % 360, true
  elseif what == 'forward' or what == 'right' then
    local bearing = (h + (what == 'right' and 90 or 0) + (amount < 0 and 180 or 0)) % 360
    local lat, lon = geo.destination(p.lat, p.lon, bearing, math.abs(amount))
    p.lat, p.lon = round(lat, 7), round(lon, 7)
  elseif what == 'width' then
    p.width = round(math.max(M.MIN_WIDTH, math.min(M.MAX_WIDTH, (p.width or M.MIN_WIDTH) + amount)), 1)
  elseif what == 'alt' then
    if p.needsAlt or type(p.alt) ~= 'number' then return nil, 'No height yet' end
    p.alt = round(p.alt + amount, 2)
  else
    return nil, 'Unknown field'
  end
  return true
end

-- Whether an edit's draft p differs from checkpoint g (a gate's edit:
-- Update disabled until it does). Headings compare as the gate shows them:
-- gateHeading for one with none set.
function M.pointDiffers(p, g, gateHeading)
  if not p or not g then return false end
  if p.lat ~= g.lat or p.lon ~= g.lon or p.width ~= g.width then return true end
  if (p.needsAlt and true or false) ~= (g.needsAlt and true or false) then return true end
  if not p.needsAlt and p.alt ~= g.alt then return true end
  local hp = p.headingSet and p.heading or gateHeading or p.heading or 0
  local hg = g.headingSet and g.heading or gateHeading or g.heading or 0
  return hp ~= hg
end

-- Add a checkpoint at the car. pose: beamngEarth_api.pose().
function Recorder:addFromCar(pose)
  local g, err = M.pointFromCar(pose)
  if not g then return nil, err end
  g.width = self.defaultWidth
  self.checkpoints[#self.checkpoints + 1] = g
  return g
end

-- Inserting a checkpoint while driving along the route: the leg the car is
-- on is the one it adds least to (car to each end, less the leg itself), so a
-- road winding between far-apart checkpoints still counts. Only legs the car
-- is alongside count (between the lines square to it through its ends): just
-- past a checkpoint where the road turns, the leg before can add less than
-- one would think (twice the distance past), and past the last checkpoint
-- there's no leg ahead at all. Not when that
-- detour is more than INSERT_SLACK of the leg (and INSERT_SLACK_MIN m), or
-- while the car is within INSERT_CLEAR m of any checkpoint (or inside a
-- wider one): just inserted one, the legs either side of it would otherwise
-- drop out and leave the one before them nearest.
M.INSERT_SLACK = 0.5
M.INSERT_SLACK_MIN = 50
M.INSERT_CLEAR = 10

-- The leg the car at lat, lon is on: i, for between checkpoints i and i + 1
-- (a circuit's last, #checkpoints: back to the start), or nil.
function Recorder:insertionLeg(lat, lon, circuit)
  local cps = self.checkpoints
  if not lat or #cps < 2 then return nil end
  for _, g in ipairs(cps) do
    local clear = math.max((g.width or M.DEFAULT_WIDTH) / 2, M.INSERT_CLEAR)
    if geo.distance(lat, lon, g.lat, g.lon) <= clear then return nil end
  end
  local legs = (circuit and self:canCircuit()) and #cps or #cps - 1
  local flat = geo.flatFrame(lat, lon)   -- the car at 0, 0
  local best, bestExcess
  for i = 1, legs do
    local a, b = cps[i], cps[i % #cps + 1]
    local ax, ay = flat.toGame(a.lat, a.lon)
    local bx, by = flat.toGame(b.lat, b.lon)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = len2 > 0 and -(ax * dx + ay * dy) / len2 or -1   -- how far along it the car is, 0 to 1
    local da, db = geo.distance(lat, lon, a.lat, a.lon), geo.distance(lat, lon, b.lat, b.lon)
    local leg = geo.distance(a.lat, a.lon, b.lat, b.lon)
    local excess = da + db - leg
    if t > 0 and t < 1 and excess <= math.max(leg * M.INSERT_SLACK, M.INSERT_SLACK_MIN)
        and (not bestExcess or excess < bestExcess) then
      best, bestExcess = i, excess
    end
  end
  return best
end

-- Insert a checkpoint at the car on leg i (see insertionLeg): it becomes
-- checkpoint i + 1, the ones after it moving down.
function Recorder:insertFromCar(i, pose, circuit)
  local n = #self.checkpoints
  local last = (circuit and self:canCircuit()) and n or n - 1
  if type(i) ~= 'number' or i < 1 or i > last then return nil, 'Not between two checkpoints' end
  local g, err = M.pointFromCar(pose)
  if not g then return nil, err end
  g.width = self.defaultWidth
  table.insert(self.checkpoints, i + 1, g)
  return g
end

-- Is this GPS destination already one of the checkpoints (added from the
-- GPS)? Then Add from GPS waits for a new one.
function Recorder:hasGpsPoint(gps)
  if not gps or not gps.lat then return false end
  local lat, lon = round(gps.lat, 7), round(gps.lon, 7)
  for _, g in ipairs(self.checkpoints) do
    local src = g.src or g
    if g.fromGps and src.lat == lat and src.lon == lon then return true end
  end
  return false
end

-- Add a checkpoint at the GPS destination, or at `at` (see pointFromGps).
function Recorder:addFromGps(gps, at)
  -- the start needs a heading, which only the car gives
  if #self.checkpoints == 0 then return nil, 'Add the start from the car' end
  if not gps or not gps.lat then return nil, 'Set a destination on the world map (M) first' end
  if self:hasGpsPoint(gps) then return nil, 'Set a new destination on the world map (M) first' end
  local g = M.pointFromGps(gps, at)
  g.width = self.defaultWidth
  self.checkpoints[#self.checkpoints + 1] = g
  return g
end

-- Move checkpoint i to point p (pointFromCar / pointFromGps / pointFromText),
-- keeping its width unless p has one. The start keeps its heading unless p comes from the car
-- (a GPS or typed point has none) or sets one itself (headingSet).
function Recorder:replace(i, p)
  local old = type(i) == 'number' and self.checkpoints[i]
  if not old or not p or not p.lat then return nil end
  local g = { lat = p.lat, lon = p.lon, alt = p.alt, heading = p.heading or 0, needsAlt = p.needsAlt,
              fromGps = p.fromGps, src = p.src, width = p.width or old.width,
              headingSet = p.headingSet }   -- a heading typed in (not saved: build copies what it needs)
  if i == 1 and p.fromGps and not p.headingSet then g.heading = old.heading end
  self.checkpoints[i] = g
  return g
end

-- Remove checkpoint i; the ones after it move up (and are renumbered). The
-- start can only go when it's the only one: the next checkpoint would become
-- the start without a heading (a GPS point has none).
function Recorder:remove(i)
  if type(i) ~= 'number' or not self.checkpoints[i] then return nil end
  if i == 1 and #self.checkpoints > 1 then return nil, 'The start can only be removed last' end
  return table.remove(self.checkpoints, i)
end

-- A circuit's checkpoint i becomes the start: the loop is turned round so
-- it's first, the order round it unchanged (S, 1, 2, 3 with 2 chosen: 2, 3,
-- S, 1). The start needs a heading (the way the car is set down after
-- Teleport to start): its own if it was placed from the car, else (a GPS
-- point: none, 0) towards the next checkpoint.
function Recorder:makeStart(i)
  local cps = self.checkpoints
  if type(i) ~= 'number' or i < 2 or not cps[i] then return nil end
  local turned = {}
  for k = 1, #cps do turned[k] = cps[(i + k - 2) % #cps + 1] end
  self.checkpoints = turned
  local s, nx = turned[1], turned[2]
  if s.fromGps or (s.heading or 0) == 0 then
    s.heading = round(geo.bearing(s.lat, s.lon, nx.lat, nx.lon) % 360, 1) % 360
  end
  return s
end

-- Can the route be made a circuit yet? It needs CIRCUIT_MIN checkpoints, the
-- start included, to go round.
function Recorder:canCircuit()
  return #self.checkpoints >= M.CIRCUIT_MIN
end

function Recorder:setWidth(i, w)
  local g = self.checkpoints[i]
  w = tonumber(w)
  if not g or not w then return false end
  g.width = math.max(M.MIN_WIDTH, math.min(M.MAX_WIDTH, w))
  return true
end

-- Roughly how long the route is, in m: the straight lines from the start
-- through each checkpoint added up, and for a circuit back to the start (one
-- lap). The same sum the panel shows against each checkpoint; saved with the
-- route as estimatedDistance, to sort routes by later.
function Recorder:estimatedDistance(circuit)
  local cps, total = self.checkpoints, 0
  for i = 2, #cps do total = total + geo.distance(cps[i - 1].lat, cps[i - 1].lon, cps[i].lat, cps[i].lon) end
  if circuit and #cps > 1 then total = total + geo.distance(cps[#cps].lat, cps[#cps].lon, cps[1].lat, cps[1].lon) end
  return total
end

-- Build a route table ready for routeStore.saveRoute.
-- opts: { name, circuit = bool, id, createdAt, createdWith, lastDriven, cpType }
function Recorder:build(opts)
  local name = opts.name and opts.name:gsub('^%s+', ''):gsub('%s+$', '') or ''
  if name == '' then return nil, 'Give the route a name' end
  if #self.checkpoints < 2 then return nil, 'A route needs at least two checkpoints' end
  local circuit = opts.circuit and true or false
  if circuit and not self:canCircuit() then
    return nil, 'A circuit needs at least ' .. M.CIRCUIT_MIN .. ' checkpoints'
  end
  local cpType = opts.cpType or 1
  local headings = self:gateHeadings(cpType)
  local checkpoints = {}
  for i, g in ipairs(self.checkpoints) do
    checkpoints[i] = { lat = g.lat, lon = g.lon, alt = g.alt, heading = headings[i], width = g.width,
                       needsAlt = g.needsAlt }
  end
  return {
    format = 1,
    id = opts.id,
    name = name,
    type = circuit and 'circuit' or 'sprint',   -- a circuit is hot lapped: no lap count
    cpType = cpType,   -- the kind of checkpoint (routeStore.CP_TYPES)
    createdAt = opts.createdAt,
    createdWith = opts.createdWith,
    lastDriven = opts.lastDriven,   -- kept through an edit; set when a run starts
    estimatedDistance = math.floor(self:estimatedDistance(circuit) + 0.5),   -- m, whole
    checkpoints = checkpoints,
  }
end

return M
