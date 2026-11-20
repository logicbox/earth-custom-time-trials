-- orient: which way to turn the car after "Teleport to start", from the
-- game's AI road graph. Pure Lua: the graph is passed in as functions, and
-- everything is in game coordinates ({x, y, z} tables).
--
-- On a road: face along it, towards the end that leads to the first
-- checkpoint after the start (by the graph's shortest path; if that
-- checkpoint isn't in the graph yet, whichever way along the road is nearer
-- the start -> checkpoint 1 direction). Otherwise, and wherever the road is
-- ambiguous, face the direction from the start (checkpoint 0) to checkpoint 1:
--
--   offRoad   no road under the car (farther from its centre line than its
--             half width plus ROAD_MARGIN)
--   junction  a junction (a node with more than two roads) within JUNCTION m
--   noGraph   the graph wasn't rebuilt for the new place within TIMEOUT s
--
-- graph = {
--   closestRoad(pos, searchRadius) -> nodeA, nodeB, distance   (map.findClosestRoad)
--   node(id) -> { pos = {x, y, z}, radius }                     (map.getMap().nodes)
--   linkCount(id) -> n                                          (map.getNodeLinkCount)
--   path(fromId, toId) -> { ids }, {} when there is none        (map.getPath)
-- }

local M = {}

M.ROAD_MARGIN = 1.5 -- m past the road's half width that still counts as on it
M.JUNCTION = 15     -- m
M.SEARCH = 50       -- m to look for the closest road
M.TIMEOUT = 15      -- s to wait for the graph of the new place

local function sub(a, b) return { x = a.x - b.x, y = a.y - b.y } end
local function len(v) return math.sqrt(v.x * v.x + v.y * v.y) end
local function unit(v)
  local l = len(v)
  if l < 1e-6 then return nil end
  return { x = v.x / l, y = v.y / l }
end
local function dist(a, b) return len(sub(a, b)) end

-- start -> checkpoint 1, or car -> checkpoint 1 if those are the same spot
function M.fallback(car, start, cp1)
  return unit(sub(cp1, start)) or unit(sub(cp1, car)) or { x = 0, y = 1 }
end

local function pathLength(graph, ids)
  local total = 0
  for i = 2, #ids do
    local a, b = graph.node(ids[i - 1]), graph.node(ids[i])
    if not a or not b then return nil end
    total = total + dist(a.pos, b.pos)
  end
  return total
end

-- Cost of reaching the target node from node id: the path's length, or nil.
local function reach(graph, id, target)
  if id == target then return 0 end
  local ok, ids = pcall(graph.path, id, target)
  if not ok or type(ids) ~= 'table' or #ids < 2 then return nil end
  return pathLength(graph, ids)
end

-- The unit direction to face ({x, y}) and why: 'road', 'offRoad' or
-- 'junction'. car, start, cp1: game positions of the car, the start and the
-- first checkpoint after it.
function M.choose(graph, car, start, cp1)
  local fb = M.fallback(car, start, cp1)
  local a, b, d = graph.closestRoad(car, M.SEARCH)
  local na, nb = a and graph.node(a), b and graph.node(b)
  if not na or not nb or type(d) ~= 'number' then return fb, 'offRoad' end

  local edge = sub(nb.pos, na.pos)
  local e = unit(edge)
  if not e then return fb, 'offRoad' end
  -- the road's half width where the car is, between the two nodes' widths
  local t = ((car.x - na.pos.x) * edge.x + (car.y - na.pos.y) * edge.y) / (len(edge) ^ 2)
  t = math.max(0, math.min(1, t))
  local r = (na.radius or 0) + ((nb.radius or 0) - (na.radius or 0)) * t
  if d > r + M.ROAD_MARGIN then return fb, 'offRoad' end

  for _, n in ipairs({ { a, na }, { b, nb } }) do
    if dist(car, n[2].pos) <= M.JUNCTION and (graph.linkCount(n[1]) or 0) > 2 then
      return fb, 'junction'
    end
  end

  -- which way along the road leads to checkpoint 1?
  local ta, tb = graph.closestRoad(cp1, M.SEARCH)
  local target
  if ta then
    local nta, ntb = graph.node(ta), tb and graph.node(tb)
    target = (ntb and nta and dist(cp1, ntb.pos) < dist(cp1, nta.pos)) and tb or ta
  end
  local costA = target and reach(graph, a, target)
  local costB = target and reach(graph, b, target)
  if costA or costB then
    costA = costA and costA + dist(car, na.pos) or math.huge
    costB = costB and costB + dist(car, nb.pos) or math.huge
    if costB <= costA then return e, 'road' end
    return { x = -e.x, y = -e.y }, 'road'
  end
  -- checkpoint 1 isn't in the graph (yet): the way nearer start -> checkpoint 1
  if e.x * fb.x + e.y * fb.y >= 0 then return e, 'road' end
  return { x = -e.x, y = -e.y }, 'road'
end

-- Waiting for the graph of the new place. buildSerial: the graph's build
-- serial before the teleport (map.getMap().buildSerial), or nil.
function M.newJob(buildSerial)
  return { serial0 = buildSerial, waited = 0 }
end

-- Once a frame: 'rebuilt' once the graph has been rebuilt since the job
-- began, 'timeout' after TIMEOUT s without, else nil (keep waiting).
function M.step(job, dt, buildSerial)
  job.waited = job.waited + (dt or 0)
  if buildSerial ~= nil and buildSerial ~= job.serial0 then return 'rebuilt' end
  if job.waited >= M.TIMEOUT then return 'timeout' end
  return nil
end

return M
