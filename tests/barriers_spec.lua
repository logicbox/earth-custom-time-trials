local barriers = require('earthTimeTrial/barriers')

-- A road graph: nodes { id = { pos, radius, links } }, linked both ways.
local function graph(points, edges, radius)
  local nodes = {}
  for id, p in pairs(points) do nodes[id] = { pos = { x = p[1], y = p[2], z = p[3] or 0 }, radius = radius or 4, links = {} } end
  for _, e in ipairs(edges) do
    nodes[e[1]].links[e[2]] = true
    nodes[e[2]].links[e[1]] = true
  end
  return {
    nodes = nodes,
    closest = function(p)   -- the nearest node (enough for the search)
      local best, bd
      for id, n in pairs(nodes) do
        local d = (n.pos.x - p.x) ^ 2 + (n.pos.y - p.y) ^ 2
        if not bd or d < bd then best, bd = id, d end
      end
      return { best }
    end,
  }
end

-- A crossroads at the origin: roads 100 m north, south, east and west, each
-- with a bend node half way (two links) so walks carry on through it.
local function crossroads()
  return graph({
    J = { 0, 0 }, N1 = { 0, 50 }, N = { 0, 100 }, S1 = { 0, -50 }, S = { 0, -100 },
    E1 = { 50, 0 }, E = { 100, 0 }, W1 = { -50, 0 }, W = { -100, 0 },
  }, { { 'J', 'N1' }, { 'N1', 'N' }, { 'J', 'S1' }, { 'S1', 'S' }, { 'J', 'E1' }, { 'E1', 'E' }, { 'J', 'W1' }, { 'W1', 'W' } })
end

local function p(x, y) return { x = x, y = y, z = 0 } end
local function cp(x, y, w) return { pos = p(x, y), width = w or 8 } end

-- the planned barriers by the road they block (the key's first part)
local function byRoad(list)
  local t = {}
  for _, b in ipairs(list) do
    local road = b.key:match('^([^:]+)')
    t[road] = t[road] or {}
    t[road][#t[road] + 1] = b
  end
  return t
end

local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end

describe('barriers.planCheckpoint', function()
  it('blocks straight on and the far side at a right turn, not the road taken', function()
    -- arriving from the south going north, turning right (east)
    local list = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), crossroads(), 3)
    local roads = byRoad(list)
    assert.is_not_nil(roads.N1, 'straight on')
    assert.is_not_nil(roads.W1, 'the outside (left)')
    assert.is_nil(roads.E1, 'the road taken')
    assert.is_nil(roads.S1, 'the road arrived on')
  end)

  it('stands the row across the road, just past the junction road\'s edge', function()
    local list = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), crossroads(), 3)
    local north = byRoad(list).N1
    -- 8 m wide road, 3 m barriers: three across, centred on the road
    assert.equal(3, #north)
    for _, b in ipairs(north) do
      assert.near(4 + barriers.MOUTH_GAP, b.y, 1e-6, 'at the mouth')
    end
    local xs = { north[1].x, north[2].x, north[3].x }
    table.sort(xs)
    assert.near(-3, xs[1], 1e-6); assert.near(0, xs[2], 1e-6); assert.near(3, xs[3], 1e-6)
  end)

  it('points the arrows towards the road taken', function()
    -- right turn: straight on (north), the right is +x: the model's +y along
    -- the road (north, yaw 0) puts the viewer on its -y side, arrows to +x
    local right = byRoad(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), crossroads(), 3))
    assert.near(0, right.N1[1].yaw, 1e-6)
    -- left turn: turned round (yaw 180), arrows to -x
    local left = byRoad(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(-300, 0), crossroads(), 3))
    assert.near(180, math.abs(left.N1[1].yaw), 1e-6)
    assert.is_not_nil(left.E1, 'the outside of a left turn is the right')
    assert.is_nil(left.W1)
  end)

  it('blocks nothing on a turn gentler than TURN_MIN', function()
    -- a fork: one road straight on, one off TURN_MIN - 10 degrees to the right
    local a = math.rad(barriers.TURN_MIN - 10)
    local g = graph({ J = { 0, 0 }, S = { 0, -100 }, N = { 0, 100 }, F = { 100 * math.sin(a), 100 * math.cos(a) } },
      { { 'J', 'S' }, { 'J', 'N' }, { 'J', 'F' } })
    local list = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300 * math.sin(a), 300 * math.cos(a)), g, 3)
    assert.equal(0, #list)
  end)

  it('blocks only the outside at a T-junction turning off the main road', function()
    -- main road east-west, a side road south; arriving from the west, turning right (south)
    local g = graph({ J = { 0, 0 }, W = { -100, 0 }, E = { 100, 0 }, S = { 0, -100 } },
      { { 'J', 'W' }, { 'J', 'E' }, { 'J', 'S' } })
    local roads = byRoad(barriers.planCheckpoint(cp(0, 0), p(-300, 0), p(0, -300), g, 3))
    assert.is_not_nil(roads.E, 'straight on')
    assert.equal(1, count(roads))
  end)

  it('finds a junction near the checkpoint, not one far off', function()
    local near = barriers.planCheckpoint(cp(0, 10), p(0, -300), p(300, 0), crossroads(), 3)
    assert.truthy(#near > 0, 'the junction 10 m off')
    local far = barriers.planCheckpoint(cp(0, 4 + barriers.JUNCTION_REACH + 20), p(0, -300), p(300, 300), crossroads(), 3)
    assert.equal(0, #far)
  end)

  it('says why, for the log', function()
    local _, why = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), crossroads(), 3)
    assert.truthy(why:find('turn 90 deg (right), 2 road(s) blocked, 6 barrier(s)', 1, true), why)
    local _, gentle = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(20, 300), crossroads(), 3)
    assert.truthy(gentle:find('under ' .. barriers.TURN_MIN, 1, true), gentle)
    local _, none = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), nil, 3)
    assert.equal('no road graph', none)
  end)

  it('says it doesn\'t know without a road graph', function()
    assert.is_nil(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), nil, 3))
    local g = crossroads()
    g.closest = function() return nil end
    assert.is_nil(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), g, 3))
  end)
end)

describe('barriers.candidates', function()
  local cps = { cp(0, -300), cp(0, 0), cp(300, 0), cp(300, 300) }

  it('leaves out a sprint\'s start and finish', function()
    local list = barriers.candidates(cps, false, p(0, 0), 1e9, 0)
    assert.equal(2, #list)
    assert.equal(2, list[1].i); assert.equal(3, list[2].i)
  end)

  it('wraps round a circuit', function()
    local list = barriers.candidates(cps, true, p(0, 0), 1e9, 0)
    assert.equal(4, #list)
    assert.equal(300, list[1].prev.y, 'the first comes after the last')
  end)

  it('only takes checkpoints in range, keeping ones that had barriers a little longer', function()
    local car = p(0, -barriers.RANGE - 50)   -- cp 2 is RANGE + 50 away
    assert.equal(0, #barriers.candidates(cps, false, car, barriers.RANGE, barriers.RANGE_KEEP))
    local kept = barriers.candidates(cps, false, car, barriers.RANGE, barriers.RANGE_KEEP, { [2] = true })
    assert.equal(1, #kept)
  end)
end)

describe('barriers.update', function()
  local made, removed, moved, rebuilds, g

  before_each(function()
    made, removed, moved, rebuilds = {}, 0, 0, 0
    g = crossroads()
    barriers.setGame({
      graph = function() return g end,
      make = function(b) local o = { b = b }; made[#made + 1] = o; return o, 3 end,
      move = function() moved = moved + 1 end,
      remove = function() removed = removed + 1 end,
      rebuild = function() rebuilds = rebuilds + 1 end,
      range = function() return barriers.RANGE end,
    })
    barriers.reset()
    barriers.clear()
    made, removed, moved, rebuilds = {}, 0, 0, 0
  end)

  local route = { cp(0, -300), cp(0, 0), cp(300, 0) }

  it('makes the barriers, then rebuilds the collision once things are quiet', function()
    barriers.update(route, false, p(0, -100), 0.1, 1)
    assert.equal(6, barriers.count(), 'two roads, three barriers each')
    assert.equal(0, rebuilds)
    barriers.update(route, false, p(0, -100), barriers.REBUILD_AFTER, 1)
    assert.equal(1, rebuilds)
    barriers.update(route, false, p(0, -100), barriers.REBUILD_AFTER, 1)
    assert.equal(1, rebuilds, 'nothing changed since')
  end)

  it('plans again after a rebase, moving them', function()
    barriers.update(route, false, p(0, -100), 0.1, 1)
    local shifted = {}
    for id, n in pairs(g.nodes) do n.pos = { x = n.pos.x + 10, y = n.pos.y, z = 0 } end
    for i, c in ipairs(route) do shifted[i] = cp(c.pos.x + 10, c.pos.y) end
    barriers.update(shifted, false, p(10, -100), 0.01, 2)
    assert.equal(6, moved)
    assert.equal(6, barriers.count())
  end)

  it('keeps them while the roads there aren\'t known, and removes them out of range', function()
    barriers.update(route, false, p(0, -100), 0.1, 1)
    local real = g
    g = nil
    barriers.update(route, false, p(0, -100), barriers.PLAN_EVERY, 1)
    assert.equal(6, barriers.count(), 'kept')
    g = real
    barriers.update(route, false, p(0, barriers.RANGE + barriers.RANGE_KEEP + 10), barriers.PLAN_EVERY, 1)
    assert.equal(0, barriers.count())
    assert.equal(6, removed)
  end)

  it('removes them all without a route', function()
    barriers.update(route, false, p(0, -100), 0.1, 1)
    barriers.update(nil, false, p(0, -100), 0.1, 1)
    assert.equal(0, barriers.count())
    barriers.update(nil, false, p(0, -100), barriers.REBUILD_AFTER, 1)
    assert.equal(1, rebuilds, 'the collision rebuilt without them')
  end)

  it('waits while the world is being moved', function()
    barriers.update(route, false, p(0, -100), 0.1, 1, true)
    assert.equal(0, barriers.count())
  end)
end)
