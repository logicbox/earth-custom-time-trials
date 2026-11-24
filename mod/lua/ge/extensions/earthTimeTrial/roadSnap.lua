-- roadSnap: move a checkpoint placed from the GPS onto the centre line of the
-- nearest road (the roadSnapGps setting, off by default; experimental).
-- Pure Lua: the game's road graph and BeamNG.Earth's conversions are passed
-- in, so tests can fake them.
--
-- Two sources, as BeamNG.Earth's own navgraph does it:
-- 1. The game's road graph (map.findClosestRoad), where the world has
--    streamed in round the point: the point projected onto the nearest road
--    segment, if that's within SNAP_MAX m.
-- 2. Otherwise BeamNG.Earth's planned GPS route to the destination: its last
--    point is where OSRM put the destination on the road, used if within
--    ROUTE_MAX m. While the route is still being planned, wait.
-- A point with no road close by is kept as it is.

local M = {}

M.SNAP_MAX = 20     -- m: snap to the road graph's nearest road this close
M.ROUTE_MAX = 150   -- m: or move to the GPS route's end this close

-- The point on segment a-b nearest (x, y), in the plane: qx, qy and the
-- distance to it. a, b: { x, y }.
function M.projectOnEdge(a, b, x, y)
  local ex, ey = b.x - a.x, b.y - a.y
  local l2 = ex * ex + ey * ey
  local t = l2 > 0.01 and math.max(0, math.min(1, ((x - a.x) * ex + (y - a.y) * ey) / l2)) or 0
  local qx, qy = a.x + t * ex, a.y + t * ey
  return qx, qy, math.sqrt((x - qx) ^ 2 + (y - qy) ^ 2)
end

-- Where to put a GPS checkpoint. gps: the destination { lat, lon, planning,
-- routeVersion }. deps:
--   toGame(lat, lon, alt) -> {x, y, z} or nil; toGeo(p) -> lat, lon or nil
--   closestEdge(p) -> a, b (the nearest road segment's ends, {x, y}) or nil
--   route() -> { version, points = {{lat, lon}, ...} } or nil (the GPS route)
--   distance(lat1, lon1, lat2, lon2) -> m
-- Returns lat, lon, how ('road' or 'route'), moved (m); or the destination
-- itself with how nil when there's no road close by; or nil, 'planning' while
-- the GPS route is still being planned and the graph has no road there.
function M.snap(gps, deps)
  local p = deps.toGame and deps.toGame(gps.lat, gps.lon, 0)
  if p and deps.closestEdge then
    local a, b = deps.closestEdge(p)
    if a and b then
      local qx, qy, d = M.projectOnEdge(a, b, p.x, p.y)
      if d <= M.SNAP_MAX then
        local lat, lon = deps.toGeo({ x = qx, y = qy, z = p.z or 0 })
        if lat then return lat, lon, 'road', d end
      end
    end
  end
  -- the GPS route's end, if the route is this destination's
  if gps.planning then return nil, 'planning' end
  local r = deps.route and deps.route()
  local e = r and r.points and r.points[#r.points]
  if e and not (gps.routeVersion and r.version ~= gps.routeVersion) then
    local d = deps.distance(gps.lat, gps.lon, e[1], e[2])
    if d <= M.ROUTE_MAX then return e[1], e[2], 'route', d end
  end
  return gps.lat, gps.lon, nil, nil
end

-- A short note for the player on what happened.
function M.note(how, moved)
  if not how then return 'No road close by: the checkpoint is where the GPS destination is' end
  if moved < 0.5 then return 'The checkpoint is on the road' end
  return string.format('Moved %d m onto the road', math.floor(moved + 0.5))
end

return M
