-- barriers: concrete arrow barriers across the roads a driver could run on
-- into at a sharp turn (experimental). At a checkpoint by a road junction,
-- the turn is measured on the roads themselves (the game's road graph): the
-- road the route arrives on and the one it leaves on. If it turns by TURN_MIN
-- degrees or more, every other road leaving the junction on the outside of
-- the bend (straight on included) gets a row of barriers across its mouth,
-- facing the junction, its arrows pointing the way the route goes.
--
-- The barrier is the game's own /art/shapes/race/s_concrete_arrow_barrier.dae
-- (RESEARCH.md, Props): unturned its faces look along y, and from the -y side
-- its arrows point to +x; turned 180 degrees they point the other way.
--
-- Barriers are TSStatic objects, solid. A static made mid-game only collides
-- after be:reloadCollision(), which rebuilds the whole world's collision, so
-- changes are batched: one rebuild once nothing has changed for REBUILD_AFTER
-- seconds (a removed or moved barrier would otherwise leave its old collision
-- behind).
--
-- Only checkpoints within RANGE m of the car get barriers (less if the
-- level's visible distance is shorter); the road graph only holds the roads
-- BeamNG.Earth has streamed in, so a junction further off may have none yet.
-- The plan is worked out again every PLAN_EVERY seconds and at once after a
-- rebase (game coordinates move then), and the objects made, moved or removed
-- to match.
--
-- Pure planning at the top (plain {x, y, z} tables and a graph of
-- { nodes = { id = { pos, radius, links } } }); the game parts (the graph,
-- the objects, the rebuild) come in through setGame, so tests can fake them.

local M = {}

M.SHAPE = '/art/shapes/race/s_concrete_arrow_barrier.dae'
M.TURN_MIN = 45        -- degrees: a turn at least this sharp gets barriers
M.JUNCTION_REACH = 20  -- m past the checkpoint's edge: how far its junction may be
M.SEARCH_DEPTH = 8     -- graph links walked from the nearest road looking for it
M.DIR_SAMPLE = 12      -- m along a road where its direction is taken
M.MOUTH_GAP = 1.5      -- m past the junction road's edge: where the row stands
M.MIN_BRANCH = 4       -- m: a stub of road shorter than this isn't blocked
M.LENGTH = 3           -- m, one barrier's length, until the model's own is measured
M.MAX_PER_ROAD = 6     -- barriers in one row at most
M.RANGE = 900          -- m from the car to a checkpoint (BeamNG.Earth drops road tiles past ~960 m)
M.RANGE_KEEP = 100     -- m more before a checkpoint's barriers go again
M.PLAN_EVERY = 1       -- s between plans
M.REBUILD_AFTER = 0.5  -- s with no change before the collision rebuild
M.MOVE_EPS = 0.05      -- m: a barrier moved less than this isn't set again
M.DEBUG = true         -- log every checkpoint's outcome as it changes, and show it on screen (M.say)

-- ---------------------------------------------------------------------------
-- Pure planning
-- ---------------------------------------------------------------------------

local sqrt, atan2, deg = math.sqrt, math.atan2, math.deg

local function unit(x, y)
  local l = sqrt(x * x + y * y)
  if l < 1e-6 then return nil end
  return x / l, y / l
end

local function dist2d(a, b) return sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

local function linkIds(node)
  local ids = {}
  for id in pairs(node.links or {}) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b) return tostring(a) < tostring(b) end)
  return ids
end

-- Degrees from forward (fx, fy) to (x, y), -180..180, positive to the right.
function M.signedAngle(fx, fy, x, y)
  return deg(atan2(x * fy - y * fx, x * fx + y * fy))
end

-- Walk dist m along the road from node `from` through its neighbour `to`,
-- carrying on through nodes with two links (a road's bends) and stopping at a
-- junction or dead end. Returns the point {x, y, z}, the unit direction of
-- the road there {x, y}, and how far it got (less than dist at an end).
function M.walk(nodes, from, to, dist)
  local prev, cur = from, to
  local done = 0
  local seen = { [from] = true }
  while true do
    local a, b = nodes[prev], nodes[cur]
    if not (a and b) then return nil end
    local seg = dist2d(a.pos, b.pos)
    local dx, dy = unit(b.pos.x - a.pos.x, b.pos.y - a.pos.y)
    if done + seg >= dist and dx then
      local t = (dist - done) / seg
      return { x = a.pos.x + t * (b.pos.x - a.pos.x), y = a.pos.y + t * (b.pos.y - a.pos.y),
               z = (a.pos.z or 0) + t * ((b.pos.z or 0) - (a.pos.z or 0)) }, { x = dx, y = dy }, dist
    end
    done = done + seg
    seen[cur] = true
    local ids = linkIds(b)
    local nxt = nil
    if #ids == 2 then
      nxt = ids[1] == prev and ids[2] or ids[1]
      if seen[nxt] then nxt = nil end
    end
    if not nxt then
      if not dx then return nil end
      return { x = b.pos.x, y = b.pos.y, z = b.pos.z or 0 }, { x = dx, y = dy }, done
    end
    prev, cur = cur, nxt
  end
end

-- The junction (a node with three or more links) nearest the checkpoint at
-- pos, within reach m of it, searched from the nearest road's nodes (start:
-- a list of ids). Returns its id or nil.
function M.findJunction(nodes, start, pos, reach)
  local best, bestD = nil, nil
  local depth, frontier, seen = 0, {}, {}
  for _, id in ipairs(start) do
    if nodes[id] and not seen[id] then seen[id] = true; frontier[#frontier + 1] = id end
  end
  while #frontier > 0 and depth <= M.SEARCH_DEPTH do
    local nextF = {}
    for _, id in ipairs(frontier) do
      local n = nodes[id]
      local d = dist2d(n.pos, pos)
      if #linkIds(n) >= 3 and d <= reach and (not bestD or d < bestD) then best, bestD = id, d end
      if d <= reach + 50 then
        for _, l in ipairs(linkIds(n)) do
          if nodes[l] and not seen[l] then seen[l] = true; nextF[#nextF + 1] = l end
        end
      end
    end
    frontier, depth = nextF, depth + 1
  end
  return best
end

-- The barriers for one checkpoint: cp = {pos, width}, prevPos / nextPos the
-- checkpoints before and after it. graph = { nodes, closest = function(pos)
-- -> list of node ids near it, or nil }. length: one barrier's length (m).
-- Returns a list of { key, x, y, z, yaw } (yaw: degrees clockwise from the
-- game's +y that the model's +y is turned to), {} when there's nothing to
-- block, or nil when the roads there aren't known (no road graph near it).
-- Second result: why, for the log.
function M.planCheckpoint(cp, prevPos, nextPos, graph, length)
  local nodes = graph and graph.nodes
  if not nodes then return nil, 'no road graph' end
  local start = graph.closest and graph.closest(cp.pos)
  if not start or #start == 0 then return nil, 'no road near it in the graph' end
  local reach = (cp.width or 0) / 2 + M.JUNCTION_REACH
  local j = M.findJunction(nodes, start, cp.pos, reach)
  if not j then
    local near = nodes[start[1]]
    return {}, string.format('no junction within %d m (nearest road %s)', math.floor(reach + 0.5),
      near and string.format('%.0f m off', dist2d(near.pos, cp.pos)) or 'unknown')
  end
  local jn = nodes[j]
  local jd = dist2d(jn.pos, cp.pos)

  -- each road out of the junction: its direction a little way along it
  local inx, iny = unit(cp.pos.x - prevPos.x, cp.pos.y - prevPos.y)
  local outx, outy = unit(nextPos.x - cp.pos.x, nextPos.y - cp.pos.y)
  if not (inx and outx) then return {}, 'checkpoints on top of each other' end
  local roads = {}
  for _, id in ipairs(linkIds(jn)) do
    local p, _, got = M.walk(nodes, j, id, M.DIR_SAMPLE)
    local dx, dy
    if p then dx, dy = unit(p.x - jn.pos.x, p.y - jn.pos.y) end
    if dx then roads[#roads + 1] = { id = id, x = dx, y = dy, len = got } end
  end
  if #roads < 3 then return {}, string.format('junction %.0f m off has only %d usable roads', jd, #roads) end

  -- the road arrived on points back the way the route came; the one left on
  -- points the way it goes
  local arrive, leave, bestA, bestL = nil, nil, -2, -2
  for _, r in ipairs(roads) do
    local a = -(r.x * inx + r.y * iny)
    if a > bestA then arrive, bestA = r, a end
  end
  for _, r in ipairs(roads) do
    local l = r.x * outx + r.y * outy
    if r ~= arrive and l > bestL then leave, bestL = r, l end
  end
  if not (arrive and leave) then return {}, 'no road to arrive on or leave by' end
  local fx, fy = -arrive.x, -arrive.y
  local turn = M.signedAngle(fx, fy, leave.x, leave.y)
  if math.abs(turn) < M.TURN_MIN then
    return {}, string.format('turn %d deg, under %d (junction %.0f m off, %d roads)', math.floor(turn + 0.5), M.TURN_MIN, jd, #roads)
  end

  local out = {}
  local blocked = 0
  local len = length or M.LENGTH
  for _, r in ipairs(roads) do
    local a = M.signedAngle(fx, fy, r.x, r.y)
    -- the outside of the bend: on the far side of the road left on
    local outside = r ~= arrive and r ~= leave and ((turn > 0 and a < turn) or (turn < 0 and a > turn))
    local s = (jn.radius or 0) + M.MOUTH_GAP
    if outside and r.len >= M.MIN_BRANCH then
      local p, d = M.walk(nodes, j, r.id, s)
      local nb = nodes[r.id]
      if p then
        local width = 2 * ((nb and nb.radius) or jn.radius or 3)
        local count = math.max(1, math.min(M.MAX_PER_ROAD, math.ceil(width / len - 0.01)))
        -- facing back at the junction, its arrows pointing towards the road
        -- left on: from the -y side they point to +x, so +y goes along the
        -- road when that's to its right, else against it
        local right = leave.x * r.y - leave.y * r.x > 0   -- (leave . (r.y, -r.x))
        local yx, yy = d.x, d.y
        if not right then yx, yy = -d.x, -d.y end
        local yaw = deg(atan2(yx, yy))
        local ax, ay = d.y, -d.x   -- across the road
        blocked = blocked + 1
        for k = 1, count do
          local off = (k - (count + 1) / 2) * len
          out[#out + 1] = { key = tostring(r.id) .. ':' .. k, x = p.x + ax * off, y = p.y + ay * off, z = p.z, yaw = yaw }
        end
      end
    end
  end
  return out, string.format('turn %d deg (%s), %d road(s) blocked, %d barrier(s)', math.floor(turn + 0.5),
    turn > 0 and 'right' or 'left', blocked, #out)
end

-- The checkpoints to plan for: cps (a list of {pos, width}, or false where a
-- position isn't known), circuit, the car's position. A sprint's start and
-- finish have no turn; a circuit's checkpoints wrap round. Within range m of
-- the car, or keep m more for one that had barriers (had[i]). Returns a list
-- of { i, cp, prev, next }.
function M.candidates(cps, circuit, carPos, range, keep, had)
  local n = #cps
  local list = {}
  if n < 3 then return list end
  for i = 1, n do
    local cp = cps[i]
    local pi, ni = i - 1, i + 1
    if circuit then pi, ni = (i - 2) % n + 1, i % n + 1
    elseif i == 1 or i == n then cp = nil end
    local prev, nxt = cps[pi], cps[ni]
    if cp and prev and nxt then
      local d = carPos and dist2d(cp.pos, carPos) or 0
      if d <= range or (had and had[i] and d <= range + keep) then
        list[#list + 1] = { i = i, cp = cp, prev = prev.pos, next = nxt.pos }
      end
    end
  end
  return list
end

-- A yaw (degrees clockwise from +y) as the quaternion the game's setPosRot
-- takes, as BeamNG.Earth's own props: { x, y, z, w }.
function M.yawQuat(yaw)
  local h = math.rad(yaw) / 2
  return { 0, 0, -math.sin(h), math.cos(h) }
end

-- ---------------------------------------------------------------------------
-- The game side: objects and collision
-- ---------------------------------------------------------------------------

local function gameGraph()
  local map_ = rawget(_G, 'map')
  if not (map_ and map_.getMap and map_.findClosestRoad and rawget(_G, 'vec3')) then return nil end
  local okM, m = pcall(map_.getMap)
  if not okM or type(m) ~= 'table' or type(m.nodes) ~= 'table' or next(m.nodes) == nil then return nil end
  return {
    nodes = m.nodes,
    closest = function(p)
      local ok, n1, n2 = pcall(map_.findClosestRoad, vec3(p.x, p.y, p.z or 0))
      if not ok or not n1 then return nil end
      return { n1, n2 }
    end,
  }
end

local function gameMake(b)
  local o = createObject('TSStatic')
  o:setField('shapeName', 0, M.SHAPE)
  o:setField('collisionType', 0, 'Collision Mesh')
  o:setField('decalType', 0, 'None')
  o.canSave = false
  o:setPosRot(b.x, b.y, b.z, 0, 0, 0, 1)
  o:registerObject('')
  scenetree.MissionGroup:addObject(o)
  -- the model's own length (along x, unturned), once
  local length = nil
  pcall(function()
    local e = o:getWorldBox():getExtents()
    if e and e.x and e.x > 0.5 then length = e.x end
  end)
  local q = M.yawQuat(b.yaw)
  o:setPosRot(b.x, b.y, b.z, q[1], q[2], q[3], q[4])
  return o, length
end

local function gameMove(o, b)
  local q = M.yawQuat(b.yaw)
  o:setPosRot(b.x, b.y, b.z, q[1], q[2], q[3], q[4])
end

local function gameRemove(o) o:delete() end

local function gameRebuild() be:reloadCollision() end

local function gameRange()
  local r = M.RANGE
  pcall(function()
    local li = scenetree.findObject('theLevelInfo')
    local v = li and tonumber(li.visibleDistance)
    if v and v > 100 then r = math.min(r, v) end
  end)
  return r
end

local game = {
  graph = gameGraph, make = gameMake, move = gameMove, remove = gameRemove,
  rebuild = gameRebuild, range = gameRange,
}
local defaults = game

-- Stand-ins for the game (tests): any of graph, make, move, remove, rebuild,
-- range; nil puts the game's own back.
function M.setGame(g)
  game = {}
  for k, f in pairs(defaults) do game[k] = (g and g[k]) or f end
end

local objs = {}       -- key -> { obj, b = {x, y, z, yaw} }
local plans = {}      -- checkpoint index -> its list (planCheckpoint), this frame's origin
local planEpoch = nil
local planLeft = 0
local dirty, quiet = false, 0
local length = nil    -- the model's measured length
local failed = false

local function warn(what, err)
  if failed then return end
  failed = true
  local log = rawget(_G, 'log')
  if log then pcall(log, 'W', 'earthTimeTrial', 'Barriers: ' .. what .. ': ' .. tostring(err)) end
end

local function info(msg)
  local log = rawget(_G, 'log')
  if log then pcall(log, 'I', 'earthTimeTrial', 'Barriers: ' .. msg) end
end

-- On screen (debugging): set by the extension (BeamNG.Earth's notification).
M.say = nil
local function debug(msg, onScreen)
  if not M.DEBUG then return end
  info(msg)
  if onScreen and M.say then pcall(M.say, 'Barriers: ' .. msg) end
end

local status = {}     -- checkpoint index -> its last reason, so each change is logged once
local active = false  -- a route was given last frame
local noneSaid = false -- 'no checkpoint in range' logged (until one is)
local counts = { made = 0, moved = 0, removed = 0 }

local function removeKey(key)
  local e = objs[key]
  objs[key] = nil
  if e and e.obj then
    local ok, err = pcall(game.remove, e.obj)
    if not ok then warn('removing one', err) end
  end
  counts.removed = counts.removed + 1
  dirty, quiet = true, 0
end

local function changed(a, b)
  return math.abs(a.x - b.x) > M.MOVE_EPS or math.abs(a.y - b.y) > M.MOVE_EPS
      or math.abs(a.z - b.z) > M.MOVE_EPS or math.abs(a.yaw - b.yaw) > 0.5
end

-- Make, move or remove objects to match the plans.
local function sync()
  local want = {}
  for i, list in pairs(plans) do
    for _, b in ipairs(list) do want[i .. ':' .. b.key] = b end
  end
  for key in pairs(objs) do
    if not want[key] then removeKey(key) end
  end
  for key, b in pairs(want) do
    local e = objs[key]
    if not e then
      local ok, o, len = pcall(game.make, b)
      if ok and o then
        objs[key] = { obj = o, b = b }
        counts.made = counts.made + 1
        dirty, quiet = true, 0
        if len and not length then
          length = len
          info(string.format('the model is %.2f m long', len))
        end
      elseif not ok then warn('making one', o) end
    elseif changed(e.b, b) then
      local ok, err = pcall(game.move, e.obj, b)
      if not ok then warn('moving one', err) end
      e.b = b
      counts.moved = counts.moved + 1
      dirty, quiet = true, 0
    end
  end
  if counts.made + counts.moved + counts.removed > 0 then
    debug(string.format('made %d, moved %d, removed %d: %d now', counts.made, counts.moved, counts.removed, M.count()),
      counts.made + counts.removed > 0)
    counts.made, counts.moved, counts.removed = 0, 0, 0
  end
end

-- Each frame. cps: the route's checkpoints in game coordinates (a list of
-- {pos, width}, false where unknown), or nil for none (barriers go);
-- circuit; carPos; dt (real s); epoch: the origin's (geo.originEpoch), so a
-- rebase plans again at once; rebasing: hold everything while the world moves.
function M.update(cps, circuit, carPos, dt, epoch, rebasing)
  if rebasing then return end
  if not cps then
    if active then debug('off (no run or route being made)'); active, status, noneSaid = false, {}, false end
    if next(plans) or next(objs) then
      plans = {}
      sync()
    end
  else
    planLeft = planLeft - (dt or 0)
    if epoch ~= planEpoch or planLeft <= 0 then
      if epoch ~= planEpoch then
        if planEpoch then debug('the origin moved: planning again') end
        plans = {}   -- (the old positions are another frame's)
      end
      planEpoch, planLeft = epoch, M.PLAN_EVERY
      local graph = game.graph()
      local range = game.range()
      if not active then
        local nodes = 0
        if graph then for _ in pairs(graph.nodes) do nodes = nodes + 1 end end
        debug(string.format('on: %d checkpoint(s), %s, range %d m, road graph %s', #cps, circuit and 'circuit' or 'sprint',
          math.floor(range), graph and (nodes .. ' nodes') or 'not available'), true)
        active, status = true, {}
      end
      local had = {}
      for i, list in pairs(plans) do if #list > 0 then had[i] = true end end
      local fresh, seen = {}, {}
      local cands = M.candidates(cps, circuit, carPos, range, M.RANGE_KEEP, had)
      for _, c in ipairs(cands) do
        local ok, list, why = pcall(M.planCheckpoint, c.cp, c.prev, c.next, graph, length)
        if not ok then warn('planning', list); why = 'error: ' .. tostring(list); list = nil end
        -- roads not known there (yet): keep what it had
        if list == nil then
          list = plans[c.i]
          if list then why = why .. ' (keeping its ' .. #list .. ')' end
        end
        if list then fresh[c.i] = list end
        seen[c.i] = true
        if status[c.i] ~= why then
          status[c.i] = why
          debug(string.format('checkpoint %d (%.0f m away): %s', c.i,
            carPos and dist2d(c.cp.pos, carPos) or 0, tostring(why)), true)
        end
      end
      for i in pairs(status) do
        if not seen[i] then status[i] = nil; debug(string.format('checkpoint %d: out of range', i)) end
      end
      if #cands == 0 and not noneSaid then
        noneSaid = true
        local nearest = nil
        for i = 1, #cps do
          if cps[i] and carPos then
            local d = dist2d(cps[i].pos, carPos)
            if not nearest or d < nearest then nearest = d end
          end
        end
        debug(string.format('no checkpoint that can have barriers within %d m (nearest checkpoint %s)', math.floor(range),
          nearest and string.format('%.0f m', nearest) or 'unknown'), true)
      elseif #cands > 0 then noneSaid = false end
      plans = fresh
      sync()
    end
  end
  if dirty then
    quiet = quiet + (dt or 0)
    if quiet >= M.REBUILD_AFTER then
      dirty = false
      local ok, err = pcall(game.rebuild)
      if not ok then warn('rebuilding the collision', err)
      else debug(string.format('collision rebuilt (%d barrier(s))', M.count())) end
    end
  end
end

-- Remove every barrier. rebuild: also rebuild the collision now (not when
-- the level is ending: its objects go with it).
function M.clear(rebuild)
  plans = {}
  for key in pairs(objs) do removeKey(key) end
  counts.made, counts.moved, counts.removed = 0, 0, 0
  status, active, noneSaid = {}, false, false
  dirty = false
  planEpoch, planLeft = nil, 0
  if rebuild then pcall(game.rebuild) end
end

-- How many barriers there are now (tests).
function M.count()
  local n = 0
  for _ in pairs(objs) do n = n + 1 end
  return n
end

-- The barriers now, as { key = {x, y, z, yaw} } (tests).
function M.placed()
  local t = {}
  for key, e in pairs(objs) do t[key] = e.b end
  return t
end

-- Forget the measured length (tests).
function M.reset() length = nil; failed = false end

return M
