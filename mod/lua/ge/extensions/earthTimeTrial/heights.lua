-- heights: give checkpoints a ground altitude, measured near the car. Pure
-- Lua: the car's position and the ground measurement are passed in.
--
-- A checkpoint added from the GPS has no altitude (`needsAlt`): its terrain
-- usually hasn't streamed in, and a downward search from a guessed height can
-- start underground. So we only measure once the car is near, searching down
-- from just above the car, and only accept an altitude that is plausible for
-- how far the checkpoint is from the car. A saved altitude that doesn't look
-- plausible from where the car is is measured again, and replaced only if a
-- plausible measurement disagrees with it by more than REMEASURE_TOL (a bad
-- measurement from an older version, say), so such routes repair themselves.
-- It's never dropped: on a steep road with hairpins the car can be well below
-- (or above) a checkpoint it's close to, and the altitude is still right. And a checkpoint still
-- without one when the car drives through it takes the car's altitude there
-- (as Add from car does), so it never stays unmeasured once it's been passed.

local M = {}

M.RADIUS = 150     -- m, measure checkpoints this close to the car
M.MAX_GRADE = 0.5  -- steeper than 50% between car and checkpoint is implausible
M.SLACK = 20       -- m, plus this much, for bridges, banks and bad car altitudes
M.CAST_ABOVE = 100 -- m above the car to start the downward search
M.REMEASURE_TOL = 5 -- m a measurement must differ by to replace a saved altitude

-- Could a checkpoint `dist` metres from the car (horizontally) really be at
-- `alt`, with the car at `carAlt`? Altitudes in m over the ellipsoid.
function M.plausible(alt, carAlt, dist)
  return math.abs(alt - carAlt) <= dist * M.MAX_GRADE + M.SLACK
end

-- Check the checkpoints near the car and measure the ones that need it.
-- route: a route table. car: { lat, lon, alt }. distance(lat1, lon1, lat2,
-- lon2): metres. measure(checkpoint): ground altitude there, or nil.
-- Returns true if any checkpoint changed (the caller saves the route).
function M.update(route, car, distance, measure)
  if not (route and car and car.lat and car.alt) then return false end
  local changed = false
  for _, c in ipairs(route.checkpoints) do
    local d = distance(car.lat, car.lon, c.lat, c.lon)
    if d < M.RADIUS then
      if not c.needsAlt and type(c.alt) ~= 'number' then
        -- no altitude at all: it needs one
        c.alt, c.needsAlt = nil, true
        changed = true
      end
      if c.needsAlt then
        local alt = measure(c)
        if type(alt) == 'number' and M.plausible(alt, car.alt, d) then
          c.alt, c.needsAlt = math.floor(alt * 100 + 0.5) / 100, nil
          changed = true
        end
      elseif not M.plausible(c.alt, car.alt, d) then
        -- a saved altitude that looks wrong from here: kept unless a
        -- plausible measurement says otherwise
        local alt = measure(c)
        if type(alt) == 'number' and M.plausible(alt, car.alt, d)
            and math.abs(alt - c.alt) > M.REMEASURE_TOL then
          c.alt = math.floor(alt * 100 + 0.5) / 100
          changed = true
        end
      end
    end
  end
  return changed
end

-- The car passed checkpoint i (an index into route.checkpoints) at altitude
-- alt: if it still needs one, it has the car's now. Returns true if it
-- changed (the caller saves the route).
function M.passed(route, i, alt)
  local c = route and route.checkpoints and route.checkpoints[i]
  if not c or not c.needsAlt or type(alt) ~= 'number' then return false end
  c.alt, c.needsAlt = math.floor(alt * 100 + 0.5) / 100, nil
  return true
end

return M
