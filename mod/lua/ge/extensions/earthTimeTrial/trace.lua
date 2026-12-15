-- trace: the route map and height graph, recorded on a route's first clean
-- run. Pure Lua: the car's position comes in as lat/lon/alt.
--
-- While a run is driven, the car's position is kept every STEP m travelled
-- (by distance, not time, so the points are evenly spaced at any speed). A
-- jump of more than JUMP m between two frames (a teleport) spoils the
-- trace, as does anything the caller counts as unclean (a reset). At the
-- finish (a sprint) or the end of the first lap (a circuit) it's boiled down:
--   points      the line, simplified: no point within SIMPLIFY m of the line
--               between its neighbours (Douglas-Peucker), as { lat, lon }
--   heights     the altitude smoothed over SMOOTH m either side, at HEIGHTS
--               evenly spaced distances from the start to the end
--   checkpoints how far along the route each checkpoint between the start
--               and the end was passed, as fractions of the length
--   length, climb (the smoothed rises added up), descent (the falls),
--   minAlt, maxAlt   m

local geo = require('earthTimeTrial/geo')

local M = {}

M.STEP = 10        -- m between samples
M.JUMP = 50        -- m in one frame: a teleport, not driving
M.SIMPLIFY = 2     -- m: Douglas-Peucker tolerance
M.SMOOTH = 50      -- m either side the altitude is averaged over
M.HEIGHTS = 100    -- points in the height graph
M.MIN_LENGTH = 50  -- m: a shorter trace isn't kept

local Trace = {}
Trace.__index = Trace

function M.new()
  return setmetatable({ samples = {}, marks = {}, ok = true }, Trace)
end

-- The car's position this frame. force: keep it as a sample however close
-- it is to the last (a checkpoint passed, the end).
function Trace:add(lat, lon, alt, force)
  if not self.ok or type(lat) ~= 'number' or type(lon) ~= 'number' then return end
  local last = self.last
  if last and geo.distance(last[1], last[2], lat, lon) > M.JUMP then
    self.ok = false
    return
  end
  self.last = { lat, lon }
  local s = self.samples
  local prev = s[#s]
  if not prev then
    s[1] = { lat, lon, alt or 0, 0 }
    return
  end
  local d = geo.distance(prev[1], prev[2], lat, lon)
  if d >= M.STEP or (force and d > 0.5) then
    s[#s + 1] = { lat, lon, alt or prev[3], prev[4] + d }
  end
end

-- Not a clean run after all (a reset): nothing is kept.
function Trace:spoil() self.ok = false end

-- A checkpoint passed here.
function Trace:mark(lat, lon, alt)
  self:add(lat, lon, alt, true)
  local s = self.samples[#self.samples]
  if self.ok and s then self.marks[#self.marks + 1] = s[4] end
end

-- A possible end here (a checkpoint placed while making a route, which may
-- be its finish): the car's position, kept with it as a sample and a mark,
-- for cut to go back to. nil if the trace is spoilt.
function Trace:endHere(lat, lon, alt)
  self:mark(lat, lon, alt)
  if not self.ok then return nil end
  return { n = #self.samples, marks = #self.marks, lat = lat, lon = lon, alt = alt }
end

-- Back to an end endHere gave (what was driven after it dropped), so that
-- finish ends the trace there.
function Trace:cut(e)
  for i = #self.samples, e.n + 1, -1 do self.samples[i] = nil end
  for i = #self.marks, e.marks + 1, -1 do self.marks[i] = nil end
  local s = self.samples[#self.samples]
  self.last = s and { s[1], s[2] } or nil
end

-- Indices of the points Douglas-Peucker keeps, in order. xy: { {x, y}, ... }.
function M.simplify(xy, tol)
  local n = #xy
  if n < 3 then
    local all = {}
    for i = 1, n do all[i] = i end
    return all
  end
  local keep = { [1] = true, [n] = true }
  local stack = { { 1, n } }
  while #stack > 0 do
    local seg = table.remove(stack)
    local a, b = seg[1], seg[2]
    local ax, ay, bx, by = xy[a][1], xy[a][2], xy[b][1], xy[b][2]
    local dx, dy = bx - ax, by - ay
    local len = math.sqrt(dx * dx + dy * dy)
    local far, farD = nil, tol
    for i = a + 1, b - 1 do
      local px, py = xy[i][1], xy[i][2]
      local d
      if len < 1e-9 then
        d = math.sqrt((px - ax) ^ 2 + (py - ay) ^ 2)
      else
        d = math.abs(dy * (px - ax) - dx * (py - ay)) / len
      end
      if d > farD then far, farD = i, d end
    end
    if far then
      keep[far] = true
      stack[#stack + 1] = { a, far }
      stack[#stack + 1] = { far, b }
    end
  end
  local out = {}
  for i = 1, n do if keep[i] then out[#out + 1] = i end end
  return out
end

-- Local metres east (x) and north (y) of a centre latitude/longitude: fine
-- for a map over tens of km.
function M.toLocal(lat, lon, lat0, lon0)
  local k = math.rad(1) * geo.EARTH_RADIUS
  return (lon - lon0) * k * math.cos(math.rad(lat0)), (lat - lat0) * k
end

local function round(v, step) return math.floor(v / step + 0.5) * step end

-- The end of the run (the finish, or the first lap's end): the trace boiled
-- down (see the top), or nil if it was spoilt or too short.
function Trace:finish(lat, lon, alt)
  self:add(lat, lon, alt, true)
  local s = self.samples
  if not self.ok or #s < 2 then return nil end
  local length = s[#s][4]
  if length < M.MIN_LENGTH then return nil end

  -- the line, simplified in local metres
  local lat0, lon0 = s[1][1], s[1][2]
  local xy = {}
  for i, p in ipairs(s) do
    local x, y = M.toLocal(p[1], p[2], lat0, lon0)
    xy[i] = { x, y }
  end
  local points = {}
  for _, i in ipairs(M.simplify(xy, M.SIMPLIFY)) do
    points[#points + 1] = { round(s[i][1], 1e-6), round(s[i][2], 1e-6) }
  end

  -- the altitude smoothed over SMOOTH m either side (a moving window)
  local smooth, lo, hi, sum = {}, 1, 0, 0
  for i = 1, #s do
    local d = s[i][4]
    while hi < #s and s[hi + 1][4] <= d + M.SMOOTH do hi = hi + 1; sum = sum + s[hi][3] end
    while s[lo][4] < d - M.SMOOTH do sum = sum - s[lo][3]; lo = lo + 1 end
    smooth[i] = sum / (hi - lo + 1)
  end
  local climb, descent, minAlt, maxAlt = 0, 0, math.huge, -math.huge
  for i = 1, #s do
    if i > 1 then
      local dz = smooth[i] - smooth[i - 1]
      if dz > 0 then climb = climb + dz else descent = descent - dz end
    end
    minAlt = math.min(minAlt, smooth[i])
    maxAlt = math.max(maxAlt, smooth[i])
  end

  -- the height graph: the smoothed altitude at evenly spaced distances
  local heights, j = {}, 1
  for k = 0, M.HEIGHTS - 1 do
    local d = length * k / (M.HEIGHTS - 1)
    while j < #s - 1 and s[j + 1][4] < d do j = j + 1 end
    local d1, d2 = s[j][4], s[j + 1][4]
    local t = d2 > d1 and math.max(0, math.min(1, (d - d1) / (d2 - d1))) or 0
    heights[k + 1] = round(smooth[j] + t * (smooth[j + 1] - smooth[j]), 0.1)
  end

  -- the checkpoints between the start and the end (not the finish or line)
  local checkpoints = {}
  for _, d in ipairs(self.marks) do
    if d < length - 5 then checkpoints[#checkpoints + 1] = round(d / length, 1e-4) end
  end

  return {
    length = round(length, 1), climb = round(climb, 1), descent = round(descent, 1),
    minAlt = round(minAlt, 0.1), maxAlt = round(maxAlt, 0.1),
    points = points, heights = heights, checkpoints = checkpoints,
  }
end

-- What the app draws: the line and the route's checkpoints in local metres
-- (x east, y north) round the line's centre, and the height graph's values.
function M.forUi(t, route)
  if type(t) ~= 'table' or type(t.points) ~= 'table' or #t.points < 2 then return nil end
  local minLat, maxLat, minLon, maxLon = math.huge, -math.huge, math.huge, -math.huge
  for _, p in ipairs(t.points) do
    minLat, maxLat = math.min(minLat, p[1]), math.max(maxLat, p[1])
    minLon, maxLon = math.min(minLon, p[2]), math.max(maxLon, p[2])
  end
  local lat0, lon0 = (minLat + maxLat) / 2, (minLon + maxLon) / 2
  local pts = {}
  for i, p in ipairs(t.points) do
    local x, y = M.toLocal(p[1], p[2], lat0, lon0)
    pts[i] = { round(x, 0.1), round(y, 0.1) }
  end
  local cps = {}
  for i, c in ipairs(route and route.checkpoints or {}) do
    local x, y = M.toLocal(c.lat, c.lon, lat0, lon0)
    cps[i] = { round(x, 0.1), round(y, 0.1) }
  end
  -- a map recorded before descent was kept: its falls from the height graph
  local descent = t.descent
  if descent == nil and type(t.heights) == 'table' then
    descent = 0
    for i = 2, #t.heights do
      if t.heights[i] < t.heights[i - 1] then descent = descent + t.heights[i - 1] - t.heights[i] end
    end
  end
  return { pts = pts, cps = cps, heights = t.heights, cpFrac = t.checkpoints, length = t.length,
           climb = t.climb, descent = descent, minAlt = t.minAlt, maxAlt = t.maxAlt, lat0 = lat0, lon0 = lon0 }
end

-- A route with no map yet: straight lines between its checkpoints (and back
-- to the start for a circuit), for the timer panel's map. straight = true.
function M.fromCheckpoints(route)
  local cs = route and route.checkpoints or {}
  if #cs < 2 then return nil end
  local points = {}
  for i, c in ipairs(cs) do points[i] = { c.lat, c.lon } end
  if route.type == 'circuit' then points[#points + 1] = { cs[1].lat, cs[1].lon } end
  local ui = M.forUi({ points = points }, route)
  if ui then ui.straight = true end
  return ui
end

-- Where (lat, lon) is on a map from forUi or fromCheckpoints, in its metres.
function M.onMap(ui, lat, lon)
  if not ui or not ui.lat0 or type(lat) ~= 'number' then return nil end
  local x, y = M.toLocal(lat, lon, ui.lat0, ui.lon0)
  return round(x, 0.1), round(y, 0.1)
end

return M
