local barriers = require('earthTimeTrial/barriers')

-- A road graph: nodes { id = { pos, radius, links } }. Like the game's, each
-- link is listed at one end only (the first named).
local function graph(points, edges, radius)
  local nodes = {}
  for id, p in pairs(points) do nodes[id] = { pos = { x = p[1], y = p[2], z = p[3] or 0 }, radius = radius or 4, links = {} } end
  for _, e in ipairs(edges) do
    nodes[e[1]].links[e[2]] = true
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

-- Sets or barriers split: those not exits (sideExit), and the exits.
local function splitExits(list)
  local rest, exits = {}, {}
  for _, b in ipairs(list or {}) do
    if b.type == 'sideExit' then exits[#exits + 1] = b else rest[#rest + 1] = b end
  end
  return rest, exits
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

-- the planned barriers by the road they block (the key's first part: its
-- angle from straight on, positive right)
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

-- the barriers but those on the outside of a bend (bendOutside): a
-- junction's own rows
local function notBend(list)
  local out = {}
  for _, b in ipairs(list or {}) do if b.type ~= 'bendOutside' then out[#out + 1] = b end end
  return out
end

describe('barriers.planCheckpoint', function()
  it('blocks straight on at a right turn, not the road taken nor the one across from it', function()
    -- arriving from the south going north, turning right (east)
    local list = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), crossroads(), 3)
    local roads = byRoad(list)
    assert.is_not_nil(roads['0'], 'straight on')
    assert.is_nil(roads['-90'], 'the side road across from the turn (left)')
    assert.is_nil(roads['90'], 'the road taken')
    assert.is_nil(roads['180'], 'the road arrived on')
  end)

  it('stands the row across the road, just past the junction road\'s edge', function()
    local list = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), crossroads(), 3)
    local north = byRoad(list)['0']
    -- 8 m wide road, 3 m barriers: three across, centred on the road
    assert.equal(3, #north)
    for _, b in ipairs(north) do
      assert.near(math.max(barriers.MOUTH_MIN, 4 + barriers.MOUTH_GAP), b.y, 1e-6, 'at the mouth')
    end
    local xs = { north[1].x, north[2].x, north[3].x }
    table.sort(xs)
    assert.near(-3, xs[1], 1e-6); assert.near(0, xs[2], 1e-6); assert.near(3, xs[3], 1e-6)
  end)

  it('sizes the row straight on to that road\'s own link, not the wide junction node', function()
    -- the junction's node as wide as a big road; the road north a narrow one
    local g = crossroads()
    local wide, own = barriers.MAX_PER_ROAD * 3 / 2, 2
    g.nodes.J.radius, g.nodes.N1.radius = wide, wide
    g.nodes.J.links.N1 = { inRadius = own, outRadius = own }
    local north = byRoad(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), g, 3))['0']
    assert.equal(math.max(1, math.min(barriers.MAX_PER_ROAD, math.ceil(2 * own / 3 - 0.01))), #north)
    assert.truthy(#north < math.min(barriers.MAX_PER_ROAD, math.ceil(2 * wide / 3 - 0.01)), 'fewer than the node\'s width takes')
  end)

  it('points the arrows towards the road taken', function()
    -- right turn: straight on (north), the right is +x: the model's +y along
    -- the road (north, yaw 0) puts the viewer on its -y side, arrows to +x
    local right = byRoad(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), crossroads(), 3))
    assert.near(0, right['0'][1].yaw, 1e-6)
    -- left turn: turned round (yaw 180), arrows to -x
    local left = byRoad(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(-300, 0), crossroads(), 3))
    assert.near(180, math.abs(left['0'][1].yaw), 1e-6)
    assert.is_nil(left['90'], 'the side road across from a left turn')
    assert.is_nil(left['-90'], 'the road taken')
  end)

  it('blocks roads within FAR_SIDE of straight on away from the turn, not further round', function()
    -- arriving from the south, turning right (east); two roads off to the
    -- left, one just inside FAR_SIDE of straight on and one just outside
    local function at(deg) local r = math.rad(deg); return { 100 * math.sin(r), 100 * math.cos(r) } end
    local g = graph({ J = { 0, 0 }, S = { 0, -100 }, E = { 100, 0 },
      IN = at(-(barriers.FAR_SIDE - 10)), OUT = at(-(barriers.FAR_SIDE + 30)) },
      { { 'J', 'S' }, { 'J', 'E' }, { 'J', 'IN' }, { 'J', 'OUT' } })
    local roads = byRoad(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), g, 3))
    assert.is_not_nil(roads[tostring(-(barriers.FAR_SIDE - 10))])
    assert.is_nil(roads[tostring(-(barriers.FAR_SIDE + 30))])
  end)

  it('points the arrows the way the route turns, seen from the junction, on a slanting road', function()
    -- a sharp right turn (150 degrees) with a road bearing off left of
    -- straight on, inside FAR_SIDE: its arrows point to the right of
    -- someone at the junction looking down it, though the road taken is
    -- behind them
    local function at(deg) local r = math.rad(deg); return { 100 * math.sin(r), 100 * math.cos(r) } end
    local side = -(barriers.FAR_SIDE - 5)
    local g = graph({ J = { 0, 0 }, S = { 0, -100 }, L = at(150), R = at(side) },
      { { 'J', 'S' }, { 'J', 'L' }, { 'J', 'R' } })
    local nx, ny = 300 * math.sin(math.rad(150)), 300 * math.cos(math.rad(150))
    local list = byRoad(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(nx, ny), g, 3))[tostring(side)]
    assert.is_not_nil(list)
    local rr = math.rad(side + 90)   -- to the right of the road, looking down it
    for _, b in ipairs(list) do
      assert.near(math.sin(rr), b.arx, 1e-6); assert.near(math.cos(rr), b.ary, 1e-6)
    end
  end)

  it('stands a row at the head of a T, past the far side of the road turned onto', function()
    -- arriving from the south up the stem of a T, turning left onto an
    -- east-west road; nothing straight on
    local g = graph({ J = { 0, 0 }, S = { 0, -100 }, E = { 100, 0 }, W = { -100, 0 } },
      { { 'J', 'S' }, { 'J', 'E' }, { 'J', 'W' } })
    local list, why = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(-300, 0), g, 3)
    local head = byRoad(list)['T']
    assert.is_not_nil(head, why)
    assert.truthy(why:find('head of the T', 1, true), why)
    -- 8 m wide road arrived on, 3 m barriers: three across it, straight ahead
    assert.equal(3, #head)
    for _, b in ipairs(head) do assert.equal('tHead', b.type) end
    local xs = {}
    for _, b in ipairs(head) do
      assert.near(math.max(barriers.MOUTH_MIN, 4 + barriers.MOUTH_GAP), b.y, 1e-6, 'past the far side')
      xs[#xs + 1] = b.x
      -- a left turn: arrows to the left of someone at the junction looking north
      assert.near(-1, b.arx, 1e-6); assert.near(0, b.ary, 1e-6)
    end
    table.sort(xs)
    assert.near(-3, xs[1], 1e-6); assert.near(3, xs[3], 1e-6)
    -- the road east, across from the turn, stays open
    assert.is_nil(byRoad(list)['90'])
  end)

  it('stands no row at the head when a road goes on straight', function()
    local list = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), crossroads(), 3)
    assert.is_nil(byRoad(list)['T'])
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
    assert.is_not_nil(roads['0'], 'straight on')
    assert.equal(1, count(roads))
  end)

  it('finds a junction near the checkpoint, not one far off', function()
    local near = barriers.planCheckpoint(cp(0, 10), p(0, -300), p(300, 0), crossroads(), 3)
    assert.truthy(#near > 0, 'the junction 10 m off')
    -- along the north road, past the reach of the junction: only two roads leave
    local far = barriers.planCheckpoint(cp(0, barriers.CENTRE_REACH + barriers.ARM_RADIUS + 5), p(0, -300), p(300, 300), crossroads(), 3)
    assert.equal(0, #far)
  end)

  it('finds a junction whose streets share no node', function()
    -- a north-south street and an east-west one crossing, each one long piece
    local g = graph({ N = { 0, 100 }, S = { 0, -100 }, E = { 100, 0 }, W = { -100, 0 } },
      { { 'N', 'S' }, { 'E', 'W' } })
    local list, why = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), g, 3)
    local roads = byRoad(list)
    assert.is_not_nil(roads['0'], why)
    assert.truthy(why:find('4 roads', 1, true), why)
    assert.truthy(why:find('round the checkpoint', 1, true), why)
  end)

  it('finds streets that are single long pieces, their ends far off', function()
    -- crossing at the checkpoint, each end 400 m away (many grid cells)
    local g = graph({ N = { 0, 400 }, S = { 0, -400 }, E = { 400, 0 }, W = { -400, 0 } },
      { { 'N', 'S' }, { 'E', 'W' } })
    local list, why = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), g, 3)
    assert.truthy(why:find('4 roads', 1, true), why)
    assert.equal(1, count(byRoad(list)))
  end)

  it('takes a divided road\'s two sides as one road, and leaves a street alongside out', function()
    -- arriving from the south; straight on, a divided road (sides 3 m either
    -- side of x = 0); a right turn east; and a street 30 m to the west, alongside
    local g = graph({ J = { 0, 0 }, S = { 0, -100 }, E = { 100, 0 },
      NL = { -3, 100 }, NR = { 3, 100 }, P1 = { -30, -100 }, P2 = { -30, 100 } },
      { { 'J', 'S' }, { 'J', 'E' }, { 'J', 'NL' }, { 'J', 'NR' }, { 'P1', 'P2' } }, 2)
    local list, why = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), g, 3)
    local roads = byRoad(list)
    assert.equal(1, count(roads), why)
    assert.is_not_nil(roads['0'], 'the divided road, once')
    assert.truthy(why:find('3 roads', 1, true), why)
  end)

  it('says why, for the log', function()
    local _, why = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), crossroads(), 3)
    assert.truthy(why:find('turn 90 deg (right), 1 road(s) blocked, 3 barrier(s), 4 roads, junction node 0 m off', 1, true), why)
    local _, gentle = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(20, 300), crossroads(), 3)
    assert.truthy(gentle:find('under ' .. barriers.TURN_MIN, 1, true), gentle)
    local _, none = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), nil, 3)
    assert.equal('no road graph', none)
  end)

  it('says it doesn\'t know without a road graph', function()
    assert.is_nil(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), nil, 3))
    -- roads, but none near it (not streamed in there yet)
    local g = graph({ A = { 5000, 5000 }, B = { 5100, 5000 } }, { { 'A', 'B' } })
    assert.is_nil(barriers.planCheckpoint(cp(0, 0), p(0, -300), p(300, 0), g, 3))
  end)
end)

describe('barriers.toSets and fromSets', function()
  it('keeps a plan as one set per row, and stands the same barriers from them', function()
    -- the head of a T: a row of three, and the road east
    local g = graph({ J = { 0, 0 }, S = { 0, -100 }, E = { 100, 0 }, W = { -100, 0 }, N = { 0, 100 } },
      { { 'J', 'S' }, { 'J', 'E' }, { 'J', 'W' }, { 'J', 'N' } })
    local list = barriers.planCheckpoint(cp(0, 0), p(0, -300), p(-300, 0), g, 3)
    assert.truthy(#list > 0)
    local sets = barriers.toSets(list, 4)
    local rows = {}
    for _, b in ipairs(list) do rows[b.key:match('^(.*):%d+$')] = true end
    assert.equal(count(rows), #sets, 'one set per row')
    for _, st in ipairs(sets) do
      assert.equal(4, st.cp)
      assert.truthy(barriers.ROW_TYPES[st.type], tostring(st.type))
    end
    local again = barriers.fromSets(sets, 3)
    assert.equal(#list, #again)
    -- each planned barrier stood again: the same place and way round
    for _, b in ipairs(list) do
      local found = false
      for _, a in ipairs(again) do
        if math.abs(a.x - b.x) < 1e-6 and math.abs(a.y - b.y) < 1e-6 then
          found = true
          assert.near(b.yaw % 360, a.yaw % 360, 1e-6)
          assert.near(b.arx, a.arx, 1e-6); assert.near(b.ary, a.ary, 1e-6)
          assert.equal(b.type, a.type)
        end
      end
      assert.is_true(found, string.format('(%.1f, %.1f)', b.x, b.y))
    end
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

describe('barriers.corners', function()
  it('finds a sharp turn of the route map, where its lines meet', function()
    local list = barriers.corners({ p(0, -100), p(0, 0), p(100, 0) })
    assert.equal(1, #list)
    assert.near(90, list[1].turn, 1e-6)
    assert.near(0, list[1].pos.x, 1e-6); assert.near(0, list[1].pos.y, 1e-6)
    assert.near(1, list[1].iny, 1e-6); assert.near(1, list[1].outx, 1e-6)
  end)

  it('takes a corner driven round in two bends as one turn, at the corner of the road', function()
    -- two 45 degree bends 10 m apart: one right turn, its lines meeting at (0, 0)
    local list = barriers.corners({ p(0, -100), p(0, -5), p(5, 0), p(100, 0) })
    assert.equal(1, #list)
    assert.near(90, list[1].turn, 1e-6)
    assert.near(0, list[1].pos.x, 1e-6); assert.near(0, list[1].pos.y, 1e-6)
  end)

  it('leaves out bends further apart than CORNER_JOIN and gentler turns', function()
    -- two 30 degree bends far apart: neither is a turn
    local far = barriers.CORNER_JOIN + 20
    local r = math.rad(30)
    local b = p(far * math.sin(r), far * math.cos(r))
    local r2 = math.rad(60)
    assert.equal(0, #barriers.corners({ p(0, -100), p(0, 0), b, p(b.x + 100 * math.sin(r2), b.y + 100 * math.cos(r2)) }))
    -- a turn just under TURN_MIN
    local t = math.rad(barriers.TURN_MIN - 5)
    assert.equal(0, #barriers.corners({ p(0, -100), p(0, 0), p(100 * math.sin(t), 100 * math.cos(t)) }))
  end)

  it('reads a circuit\'s map as a loop, so the turn at its start is found', function()
    -- a square lap starting on one of its corners, ending there again
    local lap = { p(100, 0), p(100, 100), p(-100, 100), p(-100, 0), p(100, 0) }
    assert.equal(3, #barriers.corners(lap), 'the corners between its ends')
    local loop = barriers.corners(lap, true)
    assert.equal(4, #loop, 'and the one at the start, a lap round')
    local atStart = false
    for _, c in ipairs(loop) do
      if math.abs(c.pos.x - 100) < 1e-6 and math.abs(c.pos.y) < 1e-6 then atStart = true; assert.near(-90, c.turn, 1e-6) end
    end
    assert.is_true(atStart)
    -- one starting on a side: the same four
    local fromSide = { p(0, 0), p(100, 0), p(100, 100), p(-100, 100), p(-100, 0), p(0, 0) }
    assert.equal(4, #barriers.corners(fromSide, true))
  end)

  it('turns left as well', function()
    local list = barriers.corners({ p(0, -100), p(0, 0), p(-100, 0) })
    assert.near(-90, list[1].turn, 1e-6)
  end)
end)

describe('barriers.planCheckpoint, a turn of the route map', function()
  -- plan the route map's first turn (line: a list of points) on graph g
  local function planLine(line, g)
    local c = barriers.corners(line)[1]
    assert.is_not_nil(c, 'a turn')
    local cand = barriers.cornerCandidates({ c }, { cp(c.pos.x, c.pos.y) }, false, p(0, 0), 1e9, 0)[1]
    return barriers.planCheckpoint(cand.cp, cand.prev, cand.next, g, 3)
  end

  it('blocks the road straight on from a hairpin, arrows the way it turns', function()
    -- up x = -12, round an apex at (0, 10), back down x = 12; a road carries
    -- on north from the apex
    local g = graph({ A1 = { -12, -100 }, A2 = { -12, -10 }, A3 = { -8, 6 }, J = { 0, 10 },
      B3 = { 8, 6 }, B2 = { 12, -10 }, B1 = { 12, -100 }, X = { 0, 100 } },
      { { 'A1', 'A2' }, { 'A2', 'A3' }, { 'A3', 'J' }, { 'J', 'B3' }, { 'B3', 'B2' }, { 'B2', 'B1' }, { 'J', 'X' } })
    local line = { p(-12, -100), p(-12, -10), p(-8, 6), p(0, 10), p(8, 6), p(12, -10), p(12, -100) }
    local list, why = planLine(line, g)
    assert.truthy(why:find('turn 180 deg (right)', 1, true), why)
    assert.truthy(#list > 0, why)
    for _, b in ipairs(list) do
      assert.truthy(b.y > 10, 'across the road north')
      -- a right turn: arrows to the right of someone at the junction looking north
      assert.near(1, b.arx, 1e-6); assert.near(0, b.ary, 1e-6)
      assert.falsy(b.key:find('T', 1, true), 'no row at the head of a T')
    end
  end)

  it('finds roads that curve in to a junction off to one side of a hairpin, rows square across the exit', function()
    -- as the Bosch Loop's: the junction node (J) is on the apex's right; the
    -- legs reach it in several short pieces, and the exit curves away east
    -- then south
    local g = graph({
      L1 = { -13, -60 }, L2 = { -13, -13 }, L3 = { -10, -5 }, L4 = { -6, -2 }, L5 = { -2, 0 }, L6 = { 1, 0 }, J = { 7, 0 },
      R1 = { 10, -5 }, R2 = { 12, -14 }, R3 = { 13, -60 },
      X1 = { 12, 2 }, X2 = { 17, 2 }, X3 = { 22, 0 }, X4 = { 26, -10 }, X5 = { 28, -60 },
    }, { { 'L1', 'L2' }, { 'L2', 'L3' }, { 'L3', 'L4' }, { 'L4', 'L5' }, { 'L5', 'L6' }, { 'L6', 'J' },
         { 'J', 'R1' }, { 'R1', 'R2' }, { 'R2', 'R3' },
         { 'J', 'X1' }, { 'X1', 'X2' }, { 'X2', 'X3' }, { 'X3', 'X4' }, { 'X4', 'X5' } }, 3)
    local line = { p(-13, -60), p(-13, -13), p(-4, 0), p(4, 1), p(12, -14), p(13, -60) }
    local list, why = planLine(line, g)
    assert.truthy(why:find('1 road(s) blocked', 1, true), why)
    for _, b in ipairs(list) do
      -- on the exit where it leaves the junction (X1-X2), not out in the field
      assert.truthy(b.x > 8 and b.x < 18 and b.y > -3 and b.y < 6, string.format('(%.1f, %.1f)', b.x, b.y))
      -- square across it: facing along it (east, a little north), not along the line from the junction
      local yaw = b.yaw % 360
      assert.truthy(yaw > 60 and yaw < 100, 'yaw ' .. yaw)
    end
  end)

  it('blocks nothing at a junction the route runs straight through, past the turn', function()
    -- a right turn at J, then straight through J2 25 m on, which has a road
    -- off at a slant to the left
    local g = graph({ S = { 0, -100 }, J = { 0, 0 }, N = { 0, 100 }, J2 = { 25, 0 }, E = { 150, 0 },
      O = { 25 + 70 * math.sin(math.rad(60)), 70 * math.cos(math.rad(60)) } },
      { { 'S', 'J' }, { 'J', 'N' }, { 'J', 'J2' }, { 'J2', 'E' }, { 'J2', 'O' } })
    local list, why = planLine({ p(0, -100), p(0, 0), p(150, 0) }, g)
    for _, b in ipairs(list) do assert.falsy(b.key:find('j2/', 1, true), why) end
    assert.truthy(why:find('straight through', 1, true), why)
  end)

  it('blocks a road leaving on the outside of a long bend, not one on the inside', function()
    -- a 120 degree left bend round a 60 m radius, a point every 20 degrees
    local R, line = 60, { p(0, -100) }
    for k = 0, 6 do local t = math.rad(k * 20); line[#line + 1] = p(-60 + R * math.cos(t), R * math.sin(t)) end
    local e, t = line[#line], math.rad(120)
    line[#line + 1] = p(e.x - 100 * math.sin(t), e.y + 100 * math.cos(t))
    local pts, edges = {}, {}
    for i, q in ipairs(line) do
      pts['L' .. i] = { q.x, q.y }
      if i > 1 then edges[#edges + 1] = { 'L' .. (i - 1), 'L' .. i } end
    end
    -- 60 degrees round (L5): an exit bearing off to the outside (the right),
    -- 30 degrees from the way the road went there
    local m, h = line[5], math.rad(-30)
    pts.X = { m.x + 100 * math.sin(h), m.y + 100 * math.cos(h) }
    edges[#edges + 1] = { 'L5', 'X' }
    -- 20 degrees round (L3): a side road in towards the bend's centre
    pts.I = { -60 + (line[3].x + 60) * 0.2, line[3].y * 0.2 }
    edges[#edges + 1] = { 'L3', 'I' }
    local list, why = planLine(line, graph(pts, edges))
    assert.truthy(why:find('turn -120 deg (left)', 1, true), why)
    assert.truthy(#list > 0, why)
    for _, b in ipairs(list) do
      -- by the exit (L5), not the side road (L3)
      assert.truthy(math.sqrt((b.x - m.x) ^ 2 + (b.y - m.y) ^ 2) < 20, why)
      assert.falsy(b.key:find('T', 1, true), 'no row at the head of a T on a bend')
    end
  end)
  it('blocks the side road off the outside of a bend through a junction the map makes look like a T', function()
    -- the road arrived on (from the east) runs on nearly straight through J
    -- before curving away south; a side road leaves J north-north-east, on
    -- the outside of the bend. The map's line cuts the corner: a sharp left
    -- turn, roads square at ARM_RADIUS, like the head of a T
    local g = graph({ A = { 60, 0 }, J = { 0, 0 }, L1 = { -6, -1 }, L2 = { -10, -6 }, L3 = { -14, -20 }, L4 = { -20, -100 },
      S = { 34, 94 } },
      { { 'A', 'J' }, { 'J', 'L1' }, { 'L1', 'L2' }, { 'L2', 'L3' }, { 'L3', 'L4' }, { 'J', 'S' } }, 3)
    local list, why = planLine({ p(60, 0), p(0, 0), p(-14, -20), p(-20, -100) }, g)
    assert.truthy(why:find('a bend through it', 1, true), why)
    assert.truthy(#list > 0, why)
    for _, b in ipairs(list) do
      assert.falsy(b.key:find('T', 1, true), 'no row at the head of a T')
      assert.equal('bendSide', b.type)
      -- across the side road (along J to S), out from J
      local ux, uy = 34 / 100, 94 / 100
      local along, off = b.x * ux + b.y * uy, b.x * uy - b.y * ux
      assert.truthy(along > 3 and math.abs(off) < 6, string.format('(%.1f, %.1f)', b.x, b.y))
    end
  end)

  it('blocks the made road carrying on where the route leaves it for a dirt track, however sharply it bends', function()
    -- as on the way up Vesuvius: down a made road from the north-west, the
    -- route bending right onto a dirt track going on south; the made road
    -- doubles back west-south-west
    local g = graph({ A = { -80, 40 }, A1 = { -10, 5 }, J = { 0, 0 }, D = { 5, -100 }, W1 = { -12, -8 }, W = { -100, -20 } },
      { { 'A', 'A1' }, { 'A1', 'J' }, { 'J', 'D' }, { 'J', 'W1' }, { 'W1', 'W' } }, 3)
    local made, dirt = { drivability = 0.9 }, { drivability = 0.2 }
    g.nodes.A.links.A1, g.nodes.A1.links.J, g.nodes.J.links.W1, g.nodes.W1.links.W = made, made, made, made
    g.nodes.J.links.D = dirt
    local line = { p(-80, 40), p(-10, 5), p(0, 0), p(5, -100) }
    local list, why = planLine(line, g)
    list = notBend(list)
    assert.truthy(#list > 0, why)
    for _, b in ipairs(list) do
      -- across the made road west of J, not the track
      assert.truthy(b.x < -3 and b.y < 2 and b.y > -15, string.format('(%.1f, %.1f)', b.x, b.y))
      assert.equal('offTrack', b.type)
      -- its arrows towards the track, south (the turn, right, would point
      -- them north, looking west along the made road)
      assert.truthy(b.ary < -0.5, string.format('arrows (%.2f, %.2f)', b.arx, b.ary))
    end
    -- the same, all made road: nothing (the road bending back is behind the turn)
    g.nodes.J.links.D = made
    g.index = nil
    local none = notBend(planLine(line, g))
    assert.equal(0, #none)
  end)

  it('blocks nothing where another part of the route crosses the junction (a figure of eight)', function()
    -- a right turn at a crossroads; later the route comes back through it
    -- on a diagonal
    local line = { p(0, -300), p(0, 0), p(300, 0), p(300, 300), p(-300, -300) }
    local list, why = planLine(line, crossroads())
    assert.equal(0, #list, why)
    assert.truthy(why:find('crosses itself', 1, true), why)
    -- the same turn without the way back through it: barriers
    local alone = planLine({ p(0, -300), p(0, 0), p(300, 0), p(300, 300), p(600, 300) }, crossroads())
    assert.truthy(#alone > 0)
  end)

  it('takes no road for one leaving a bend unless it joins the road driven (a divided road\'s other side)', function()
    -- a left bend on one side of a divided road; the other side, 10 m
    -- out, bends with it, joined to it nowhere near (where it heads off
    -- would be blocked, on the way between straight on and the turn)
    local g = graph({ A1 = { -100, 0 }, A2 = { 0, 0 }, A3 = { 0, 100 }, B1 = { 10, 100 }, B2 = { 10, -10 }, B3 = { -100, -10 } },
      { { 'A1', 'A2' }, { 'A2', 'A3' }, { 'B1', 'B2' }, { 'B2', 'B3' } }, 3)
    local list, why = planLine({ p(-100, 0), p(0, 0), p(0, 100) }, g)
    assert.equal(0, #notBend(list), why)
    assert.truthy(why:find('not a junction', 1, true), why)
  end)
end)

describe('barriers.planCheckpoint, the outside of a bend (bendOutside)', function()
  -- a road north up x = 0 bending east at the origin, no junction; radius 4
  local function bend(deg)
    local a = math.rad(deg)
    local ex, ey = 100 * math.sin(a), 100 * math.cos(a)
    return graph({ S = { 0, -100 }, C = { 0, 0 }, E = { ex, ey } }, { { 'S', 'C' }, { 'C', 'E' } }), p(ex, ey)
  end
  local function planLine(line, g)
    local c = barriers.corners(line)[1]
    assert.is_not_nil(c, 'a turn')
    local cand = barriers.cornerCandidates({ c }, { cp(c.pos.x, c.pos.y) }, false, p(0, 0), 1e9, 0)[1]
    return barriers.planCheckpoint(cand.cp, cand.prev, cand.next, g, barriers.LENGTH)
  end
  before_each(function() barriers.setGame(nil) end)

  it('stands a row straight ahead of the way in, back from the road\'s edge, the arrows the way it turns', function()
    -- a sharp corner: BEND_COUNT barriers (the road turns too sharply there for BEND_MAX)
    local g, e = bend(90)
    local list, why = planLine({ p(0, -100), p(0, 0), e }, g)
    assert.equal(barriers.BEND_COUNT, #list, why)
    local y = 4 + barriers.BEND_BACK + barriers.BEND_DEPTH / 2
    for _, b in ipairs(list) do
      assert.equal('bendOutside', b.type)
      assert.near(y, b.y, 0.3, 'past the road\'s north edge, BEND_BACK back')
      assert.truthy(math.abs(b.x) <= barriers.LENGTH, string.format('(%.1f, %.1f)', b.x, b.y))
      assert.truthy(b.arx > 0.9, 'arrows east: the way it turns')
    end
    -- fewer than BEND_MAX: its end on the turn's side (east) where
    -- BEND_MAX's would be, half BEND_MAX's length east of straight ahead
    local hi, lo = -math.huge, math.huge
    for _, b in ipairs(list) do hi, lo = math.max(hi, b.x), math.min(lo, b.x) end
    local L = barriers.LENGTH
    assert.near(barriers.BEND_MAX * L / 2, hi + L / 2, 0.3, 'its east end')
    -- (end to end, bent round the corner by at most BEND_CURVE_MAX each)
    for k = 2, #list do
      local d = math.sqrt((list[k].x - list[k - 1].x) ^ 2 + (list[k].y - list[k - 1].y) ^ 2)
      assert.near(L * math.cos(math.rad(barriers.BEND_CURVE_MAX / 2)), d, 0.1 * L)
    end
    -- a left bend: arrows west
    local w = planLine({ p(0, -100), p(0, 0), p(-100, 0) }, graph({ S = { 0, -100 }, C = { 0, 0 }, W = { -100, 0 } },
      { { 'S', 'C' }, { 'C', 'W' } }))
    assert.equal(barriers.BEND_COUNT, #w)
    for _, b in ipairs(w) do assert.truthy(b.arx < -0.9, 'arrows west') end
    -- (its end on the turn's side, west, where BEND_MAX's would be)
    local west = math.huge
    for _, b in ipairs(w) do west = math.min(west, b.x) end
    assert.near(-barriers.BEND_MAX * L / 2, west - L / 2, 0.3, 'its west end')
  end)

  it('stands none on a bend gentle for its turn (BEND_GRADUAL)', function()
    for _, k in ipairs({ 0.9, 1.1 }) do
      local turn = 60
      local R = barriers.BEND_GRADUAL * turn * k
      local pts, names, edges, pos, line = { { 0, -100 } }, {}, {}, {}, {}
      for a = 0, turn, 10 do local r = math.rad(a); pts[#pts + 1] = { R - R * math.cos(r), R * math.sin(r) } end
      local last, r = pts[#pts], math.rad(turn)
      pts[#pts + 1] = { last[1] + 100 * math.sin(r), last[2] + 100 * math.cos(r) }
      for i, q in ipairs(pts) do names[i] = 'n' .. i; pos[names[i]] = q; line[i] = p(q[1], q[2]) end
      for i = 1, #pts - 1 do edges[i] = { names[i], names[i + 1] } end
      local list, why = planLine(line, graph(pos, edges))
      local bends = 0
      for _, b in ipairs(list) do if b.type == 'bendOutside' then bends = bends + 1 end end
      if k < 1 then assert.truthy(bends > 0, why) else assert.equal(0, bends, why) end
    end
  end)

  it('stands BEND_MAX on a gently rounded bend, turned BEND_TURN of the way to the road', function()
    -- north, then round to the east, as gently as a bend still gets a row
    -- (BEND_GRADUAL) and well over BEND_GENTLE round
    local R, pts, names, edges = math.floor(barriers.BEND_GRADUAL * 90 * 0.9), { { 0, -100 } }, {}, {}
    assert.truthy(R >= 2 * barriers.BEND_GENTLE)
    for a = 0, 90, 10 do local r = math.rad(a); pts[#pts + 1] = { R - R * math.cos(r), R * math.sin(r) } end
    pts[#pts + 1] = { R + 100, R }
    local pos, line = {}, {}
    for i, q in ipairs(pts) do names[i] = 'n' .. i; pos[names[i]] = q; line[i] = p(q[1], q[2]) end
    for i = 1, #pts - 1 do edges[i] = { names[i], names[i + 1] } end
    local list, why = planLine(line, graph(pos, edges))
    assert.equal(barriers.BEND_MAX, #list, why)
    for _, b in ipairs(list) do
      -- on the outside (further from the bend's centre, (R, 0), than the
      -- road), straight ahead from BEND_ALONG of the way round
      local out = math.sqrt((b.x - R) ^ 2 + b.y ^ 2)
      local round = math.deg(math.atan2(b.y, R - b.x))
      local from = barriers.BEND_ALONG * 90
      assert.truthy(out > R + 4 and round > from and round < from + 30,
        string.format('(%.1f, %.1f): %.0f m from the centre, %.0f deg round', b.x, b.y, out, round))
      -- arrows from east (square to the way in) BEND_TURN of the way to
      -- the road's way beside it (round the bend's centre, (R, 0))
      local rx, ry = b.x - R, b.y
      local rl = math.sqrt(rx * rx + ry * ry)
      local T = barriers.BEND_TURN
      local ex, ey = (1 - T) + T * ry / rl, T * -rx / rl
      local el = math.sqrt(ex * ex + ey * ey)
      local cos = (b.arx * ex + b.ary * ey) / el
      assert.truthy(cos > math.cos(math.rad(barriers.BEND_CURVE_MAX)) and b.arx > 0,
        string.format('arrows (%.2f, %.2f), the way (%.2f, %.2f)', b.arx, b.ary, ex / el, ey / el))
    end
    -- the same bend tight (15 m radius): BEND_COUNT
    R, pts, names, edges, pos, line = 15, { { 0, -100 } }, {}, {}, {}, {}
    for a = 0, 90, 10 do local r = math.rad(a); pts[#pts + 1] = { R - R * math.cos(r), R * math.sin(r) } end
    pts[#pts + 1] = { R + 100, R }
    for i, q in ipairs(pts) do names[i] = 'n' .. i; pos[names[i]] = q; line[i] = p(q[1], q[2]) end
    for i = 1, #pts - 1 do edges[i] = { names[i], names[i + 1] } end
    local tight, whyT = planLine(line, graph(pos, edges))
    assert.equal(barriers.BEND_COUNT, #tight, whyT)
  end)

  it('takes the road\'s way from the route\'s own road, not a road off it by the edge', function()
    -- a shallow right bend (north, then 50 degrees right); a narrow track
    -- leaves east from by the road's edge straight ahead, square across the
    -- way in (the road out runs north-east)
    local a = math.rad(50)
    local ex, ey = 100 * math.sin(a), 100 * math.cos(a)
    local g = graph({ S = { 0, -100 }, C = { 0, 0 }, E = { ex, ey }, J = { 0.8, 5.6 }, X = { 40, 5.6 } },
      { { 'S', 'C' }, { 'C', 'E' }, { 'J', 'X' } })
    g.nodes.J.radius, g.nodes.X.radius = 0.5, 0.5
    local list, why = planLine({ p(0, -100), p(0, 0), p(ex, ey) }, g)
    assert.truthy(#list > 0, why)
    -- arrows turned up towards the road out (north-east), not along the track (east)
    local mid = list[math.ceil(#list / 2)]
    assert.truthy(mid.ary > 0.3, string.format('arrows (%.2f, %.2f)', mid.arx, mid.ary))
  end)

  it('lays a bent set end to end from its middle, and keeps its curve as a set', function()
    local L = barriers.LENGTH
    for _, n in ipairs({ 2, 3 }) do
      local row = barriers.curvedRow(10, 20, 1, 1, 0, n, L, 15)
      assert.equal(n, #row)
      -- each barrier's end meets the next one's start
      for k = 2, n do
        local a, b = row[k - 1], row[k]
        assert.near(a.x + a.arx * L / 2, b.x - b.arx * L / 2, 1e-6)
        assert.near(a.y + a.ary * L / 2, b.y - b.ary * L / 2, 1e-6)
        -- turned 15 degrees clockwise from the one before, along its arrows
        assert.near(15, barriers.signedAngle(a.arx, a.ary, b.arx, b.ary), 1e-6)
      end
      -- as a set and back: the same barriers
      for _, b in ipairs(row) do b.key, b.type, b.row = 'bend:1', 'bendOutside', { x = 10, y = 20, z = 1, arx = 1, ary = 0, curve = 15 } end
      local sets = barriers.toSets(row, 1)
      assert.equal(1, #sets)
      assert.equal(15, sets[1].curve)
      assert.near(10, sets[1].x, 1e-6); assert.near(20, sets[1].y, 1e-6)
      local back = barriers.fromSets(sets, L)
      for k = 1, n do
        assert.near(row[k].x, back[k].x, 1e-6); assert.near(row[k].y, back[k].y, 1e-6)
        assert.near(row[k].yaw, back[k].yaw, 1e-6)
      end
    end
    -- the middle barrier of three: at the set's middle, its arrows the set's
    local three = barriers.curvedRow(0, 0, 0, 0, 1, 3, L, 10)
    assert.near(0, three[2].x, 1e-6); assert.near(0, three[2].y, 1e-6); assert.near(1, three[2].ary, 1e-6)
  end)

  it('stands it at the road\'s edge where the ground drops away there', function()
    barriers.setGame({ ground = function(x, y) return y > 4.25 and -(barriers.BEND_DROP + 1) or 0 end })
    local g, e = bend(90)
    local list, why = planLine({ p(0, -100), p(0, 0), e }, g)
    assert.truthy(#list > 0, why)
    assert.truthy(why:find('a drop', 1, true), why)
    for _, b in ipairs(list) do assert.near(4 + barriers.BEND_EDGE + barriers.BEND_DEPTH / 2, b.y, 0.3) end
    barriers.setGame(nil)
  end)

  it('only on bends from BEND_MIN, and with only that row under TURN_MIN', function()
    local g, e = bend((barriers.BEND_MIN + barriers.TURN_MIN) / 2)
    local list, why = planLine({ p(0, -100), p(0, 0), e }, g)
    assert.truthy(#list > 0, why)
    for _, b in ipairs(list) do assert.equal('bendOutside', b.type) end
    -- (clear of the road out, close by straight ahead on a shallow bend:
    -- each barrier's ends past its edge)
    for _, b in ipairs(list) do
      for _, k in ipairs({ -1, 1 }) do
        local q = p(b.x + b.ax * k * barriers.LENGTH / 2, b.y + b.ay * k * barriers.LENGTH / 2)
        assert.truthy(barriers.segDist(p(0, 0), e, q) > 4 + barriers.BEND_EDGE, string.format('(%.1f, %.1f)', q.x, q.y))
      end
    end
    local _, e2 = bend(barriers.BEND_MIN - 10)
    assert.is_nil(barriers.corners({ p(0, -100), p(0, 0), e2 })[1], 'not a turn')
  end)

  it('stands none where the road carries on straight ahead', function()
    -- a crossroads: right, the road north carrying on (its onward row stands instead)
    local list = planLine({ p(0, -300), p(0, 0), p(300, 0) }, crossroads())
    assert.truthy(#list > 0)
    for _, b in ipairs(list) do assert.truthy(b.type ~= 'bendOutside', b.key) end
  end)
end)

describe('barriers.planCheckpoint, real roads (the Bosch Loop, Mulholland Drive, Le Bushey)', function()
  local roads = require('barriersRoads')

  -- plan one of barriersRoads' turns (its roads up at height z, if given)
  local function plan(case, z)
    local nodes = {}
    for id, n in pairs(case.nodes) do
      local links = {}
      for _, l in ipairs(n.links) do links[l] = true end
      nodes[id] = { pos = { x = n[1], y = n[2], z = z or 0 }, radius = n[3], links = links }
    end
    local function pts(list) local out = {}; for i, q in ipairs(list) do out[i] = p(q[1], q[2]) end; return out end
    local cpt = { pos = p(0, 0), width = 8, turn = case.turn, path = pts(case.path), span = pts(case.span),
                  start = case.start and p(case.start[1], case.start[2]), bendLength = case.bendLength }
    return barriers.planCheckpoint(cpt, p(case.prev[1], case.prev[2]), p(case.next[1], case.next[2]), { nodes = nodes }, 3.07)
  end

  it('blocks the road leaving a hairpin\'s apex on the outside, square across it', function()
    local list, why = plan(roads.hairpin)
    assert.truthy(why:find('1 road(s) blocked', 1, true), why)
    assert.equal(2, #list, why)
    for _, b in ipairs(list) do
      -- across the road east from the apex (node 64, at (12.3, 1.7)), where it leaves
      assert.truthy(math.sqrt((b.x - 12.3) ^ 2 + (b.y - 1.7) ^ 2) < 4, string.format('(%.1f, %.1f)', b.x, b.y))
      -- square to it (it heads about 77 degrees there), arrows to the right
      assert.near(77, b.yaw, 5)
      assert.equal('bendExit', b.type, 'off the outside of the hairpin (no bendOutside row with it)')
      assert.truthy(b.ary < -0.9, 'arrows south, to the right looking along it')
    end
  end)

  it('blocks the road straight on at a left turn', function()
    local list, why = plan(roads.leftTurn)
    assert.truthy(why:find('turn -77 deg (left), 1 road(s) blocked', 1, true), why)
    assert.equal(2, #list, why)
    for _, b in ipairs(list) do assert.truthy(b.arx > 0.9, 'arrows east: to the left looking south down it') end
    for _, b in ipairs(list) do assert.equal('onward', b.type) end
  end)

  it('stands a bend\'s row along its road, not along a wide side road joining at its apex', function()
    local list, why = plan(roads.wideSideRoadOnBend)
    local bend = {}
    for _, b in ipairs(list) do if b.type == 'bendOutside' then bend[#bend + 1] = b end end
    assert.truthy(#bend > 0, why)
    -- the road there runs about north (north by west); the side road east-west
    for _, b in ipairs(bend) do
      assert.truthy(b.ary > 0.9, string.format('arrows (%.2f, %.2f)', b.arx, b.ary))
    end
  end)

  it('stands no row at the head of a T on a bend where a side road joins at a shallow angle', function()
    local list, why = plan(roads.sideRoadOnBend)
    assert.equal(0, #notBend(list), why)
    assert.falsy(why:find('head of the T', 1, true), why)
  end)

  it('stands a row across a side road leaving at a shallow angle clear of the main road', function()
    local case = roads.shallowSideRoad
    local list, why = plan(case)
    assert.equal(2, #list, why)
    -- each barrier's ends: off the route's line by more than the main
    -- road's half width (5 m here)
    for _, b in ipairs(list) do
      for _, e in ipairs({ -1.5, 1.5 }) do
        local q = p(b.x + b.ax * e, b.y + b.ay * e)
        local near = math.huge
        for i = 1, #case.path - 1 do
          near = math.min(near, barriers.segDist(p(case.path[i][1], case.path[i][2]), p(case.path[i + 1][1], case.path[i + 1][2]), q))
        end
        assert.truthy(near > 5, string.format('%.1f m off the line', near))
      end
    end
  end)

  it('stands the long row at the road\'s height, not the turn\'s (the route map\'s, at no altitude)', function()
    local list, why = plan(roads.bigJunction, 130)
    assert.truthy(#list > 0, why)
    for _, b in ipairs(list) do assert.near(130, b.z, 1e-6) end
  end)

  it('gives a big junction one long row straight ahead, off the route', function()
    local case = roads.bigJunction
    local list, why = plan(case)
    assert.truthy(why:find('one long row straight ahead', 1, true), why)
    assert.truthy(#list >= 3, why)
    for _, b in ipairs(list) do assert.truthy(b.key:find('^long:'), b.key); assert.equal('bigJunction', b.type) end
    -- square to the way the route arrives (from prev), arrows to the right (a right turn)
    local fx, fy = -case.prev[1], -case.prev[2]
    local l = math.sqrt(fx * fx + fy * fy)
    fx, fy = fx / l, fy / l
    for _, b in ipairs(list) do
      assert.near(0, b.ax * fx + b.ay * fy, 1e-6)
      assert.truthy(b.arx * fy - b.ary * fx > 0.9, 'arrows right')
    end
    local rows = {}
    for _, b in ipairs(list) do
      rows[b.key:match('^(.*):%d+$')] = true
      -- none on the line driven
      for _, e in ipairs({ -1.5, 0, 1.5 }) do
        local q = p(b.x + b.ax * e, b.y + b.ay * e)
        local near = math.huge
        for i = 1, #case.path - 1 do
          near = math.min(near, barriers.segDist(p(case.path[i][1], case.path[i][2]), p(case.path[i + 1][1], case.path[i + 1][2]), q))
        end
        assert.truthy(near >= barriers.LINE_CLEAR, string.format('%s %.1f m off the line', b.key, near))
      end
      -- none over another row's
      for _, o in ipairs(list) do
        if o.key:match('^(.*):%d+$') ~= b.key:match('^(.*):%d+$') then
          assert.truthy(math.sqrt((b.x - o.x) ^ 2 + (b.y - o.y) ^ 2) >= barriers.ROW_OVERLAP, b.key .. ' over ' .. o.key)
        end
      end
    end
    local n = 0
    for _ in pairs(rows) do n = n + 1 end
    assert.truthy(n <= barriers.MAX_ROWS, n .. ' rows')
  end)

  it('blocks nothing on a bend with no junction, a road running alongside it', function()
    local list, why = plan(roads.bend)
    assert.equal(0, #list, why)
    assert.truthy(why:find('not a junction', 1, true), why)
  end)
end)

describe('barriers.roundabouts and planRoundabout', function()
  -- a roundabout: a ring of 8 nodes 25 m round the origin, one way
  -- clockwise; two-way roads 100 m out north, east, south and west
  local function roundabout(size)
    local nodes = {}
    local names = { 'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW' }
    size = size or 25
    for k, name in ipairs(names) do
      local a = math.rad((k - 1) * 45)   -- clockwise from north
      nodes[name] = { pos = p(size * math.sin(a), size * math.cos(a)), radius = 4, links = {} }
    end
    for k, name in ipairs(names) do
      local nxt = names[k % 8 + 1]
      nodes[name].links[nxt] = { oneWay = true, inNode = name, outNode = nxt }
    end
    for _, arm in ipairs({ { 'N', 0, 1 }, { 'E', 1, 0 }, { 'S', 0, -1 }, { 'W', -1, 0 } }) do
      local id = arm[1] .. 'arm'
      nodes[id] = { pos = p(arm[2] * 125, arm[3] * 125), radius = 4, links = {} }
      nodes[arm[1]].links[id] = true
    end
    return { nodes = nodes }
  end

  it('finds the roundabout the route drives, and which way round', function()
    -- in from the south, round past the west, out north: clockwise
    local g = roundabout()
    local line = { p(0, -125), p(0, -25), p(-17.7, -17.7), p(-25, 0), p(-17.7, 17.7), p(0, 25), p(0, 125) }
    local list = barriers.roundabouts(g, line)
    assert.equal(1, #list)
    local r = list[1]
    assert.equal('S', r.way[1], 'joins at the south')
    assert.equal('N', r.way[#r.way], 'leaves at the north')
    local _, why = barriers.planRoundabout(r, g, line, 3)
    assert.truthy(why:find('clockwise', 1, true), why)
    assert.truthy(why:find('1 road(s) off it blocked', 1, true), why)
  end)

  it('blocks the roads off it the route passes, and the ring past its exit, on a medium one', function()
    local g = roundabout()
    local line = { p(0, -125), p(0, -25), p(-17.7, -17.7), p(-25, 0), p(-17.7, 17.7), p(0, 25), p(0, 125) }
    local r = barriers.roundabouts(g, line)[1]
    local list = barriers.planRoundabout(r, g, line, 3)
    local rows = {}
    for _, b in ipairs(list) do rows[b.key:match('^([^:]+)')] = rows[b.key:match('^([^:]+)')] or b end
    assert.is_not_nil(rows.armWarm, 'the road west, passed')
    assert.is_nil(rows.armEarm, 'not the road east: the route doesn\'t go that way round')
    assert.is_nil(rows.armSarm, 'not the road joined by')
    assert.is_nil(rows.armNarm, 'nor the one left by')
    -- the road west: out past the ring's edge; clockwise, looking out
    -- (west) the arrows point right (north)
    local w = rows.armWarm
    assert.truthy(w.x < -25, 'outside the ring')
    assert.truthy(w.ary > 0.9, 'arrows north')
    -- past the exit: a medium roundabout (its island ISLAND_MEDIUM in
    -- radius or more), so whichever road off it it's left by
    assert.is_not_nil(rows.past, 'past the exit')
    -- straight ahead of the entry, on the island: in from the south, so on
    -- its south side, square to the way in; clockwise, its arrows west (the
    -- way round), none of it past the island's edge
    assert.is_nil(rows.behind, 'not across the ring behind the entry: the island has room')
    local isl = {}
    for _, b in ipairs(list) do if b.key:find('^island:') then isl[#isl + 1] = b end end
    assert.truthy(#isl >= 1 and #isl <= barriers.ISLAND_MAX, #isl)
    for _, b in ipairs(isl) do
      assert.truthy(b.y < 0 and math.abs(b.ay) < 1e-6, string.format('(%.1f, %.1f)', b.x, b.y))
      assert.truthy(b.arx < -0.9, 'arrows west')
      for _, e in ipairs({ -1.5, 1.5 }) do
        local ex, ey = b.x + b.ax * e, b.y + b.ay * e
        assert.truthy(math.sqrt(ex * ex + ey * ey) <= 25 * math.cos(math.rad(22.5)) - 4, 'on the island')
      end
    end
    -- each row's kind
    assert.equal('ringArm', w.type); assert.equal('ringIsland', isl[1].type)
  end)

  it('leaves a one-way road in unblocked (a split road\'s lane in) from a medium roundabout up, and blocks a one-way road out', function()
    local function westRow(link, size)
      size = size or 25
      local d = size / math.sqrt(2)
      local line = { p(0, -125), p(0, -size), p(-d, -d), p(-size, 0), p(-d, d), p(0, size), p(0, 125) }
      local g = roundabout(size)
      g.nodes.W.links.Warm = link
      local r = barriers.roundabouts(g, line)[1]
      for _, b in ipairs(barriers.planRoundabout(r, g, line, barriers.LENGTH)) do
        if b.key:find('^armWarm:') then return b end
      end
    end
    assert.is_nil(westRow({ oneWay = true, inNode = 'Warm', outNode = 'W' }), 'one way in: not blocked')
    assert.is_not_nil(westRow({ oneWay = true, inNode = 'W', outNode = 'Warm' }), 'one way out: blocked')
    -- a small one's (its island under ISLAND_MEDIUM in radius): blocked all the same
    assert.is_not_nil(westRow({ oneWay = true, inNode = 'Warm', outNode = 'W' }, 12), 'small: one way in blocked')
  end)

  it('stands the island\'s row by the edge faced coming in, on an oval roundabout entered along its length', function()
    -- an oval 80 m by 36 m (centre line), one way round; in from the east
    -- along its length, round clockwise past the south, out west
    local nodes, names = {}, {}
    for k = 1, 16 do
      local a = math.rad((k - 1) * 22.5)   -- from east, clockwise
      local id = 'R' .. k
      names[k] = id
      nodes[id] = { pos = p(40 * math.cos(a), -18 * math.sin(a)), radius = 4, links = {} }
    end
    for k = 1, 16 do
      local a, b = names[k], names[k % 16 + 1]
      nodes[a].links[b] = { oneWay = true, inNode = a, outNode = b }
    end
    nodes.Earm = { pos = p(140, 0), radius = 4, links = { R1 = true } }
    nodes.Warm = { pos = p(-140, 0), radius = 4, links = { R9 = true } }
    local g = { nodes = nodes }
    local line = { p(140, 0), p(40, 0), p(28.3, -12.7), p(0, -18), p(-28.3, -12.7), p(-40, 0), p(-140, 0) }
    local r = barriers.roundabouts(g, line)[1]
    local list, why = barriers.planRoundabout(r, g, line, 3)
    local isl = {}
    for _, b in ipairs(list) do if b.key:find('^island:') then isl[#isl + 1] = b end end
    assert.truthy(#isl >= 1, why)
    -- the island's east tip is 40 - 4 m from the middle: the row stands a
    -- few metres in from it, not half way to the middle (as sizing the
    -- island by its narrowest would)
    for _, b in ipairs(isl) do
      assert.truthy(b.x > 20 and b.x < 36, string.format('(%.1f, %.1f) %s', b.x, b.y, why))
      assert.truthy(b.ary < -0.9, 'arrows south: clockwise, round past the south')
    end
  end)

  -- an oval 80 m by 36 m (centre line) times scale, one way round
  -- clockwise; in at its east end's south side from the east-south-east
  -- (the edge there runs slantwise to the way in), round past the south,
  -- out west
  local function slantwise(scale)
    local nodes, names = {}, {}
    for k = 1, 16 do
      local a = math.rad((k - 1) * 22.5)
      names[k] = 'R' .. k
      nodes[names[k]] = { pos = p(40 * scale * math.cos(a), -18 * scale * math.sin(a)), radius = 4, links = {} }
    end
    for k = 1, 16 do
      local a, b = names[k], names[k % 16 + 1]
      nodes[a].links[b] = { oneWay = true, inNode = a, outNode = b }
    end
    local j = nodes.R2.pos
    nodes.Iarm = { pos = p(j.x + 80, j.y - 20), radius = 4, links = { R2 = true } }
    nodes.Warm = { pos = p(-140, 0), radius = 4, links = { R9 = true } }
    local g = { nodes = nodes }
    local line = { nodes.Iarm.pos }
    for k = 2, 9 do line[#line + 1] = nodes[names[k]].pos end
    line[#line + 1] = p(-140, 0)
    local r = barriers.roundabouts(g, line)[1]
    local list, why = barriers.planRoundabout(r, g, line, 3)
    local isl = {}
    for _, b in ipairs(list) do if b.key:find('^island:') then isl[#isl + 1] = b end end
    -- (the nearest of them to the ring's road)
    local lo = math.huge
    for _, b in ipairs(isl) do
      for k = 1, 16 do lo = math.min(lo, barriers.segDist(nodes[names[k]].pos, nodes[names[k % 16 + 1]].pos, b)) end
    end
    return isl, why, j, nodes.Iarm.pos, lo
  end

  it('faces a small roundabout\'s island row to the way in, by the edge faced, coming in slantwise to it', function()
    -- (60% size: its island under ISLAND_MEDIUM in radius)
    local isl, why, j, arm, lo = slantwise(0.6)
    assert.truthy(#isl >= 1, why)
    -- square to the way in (from the arm), facing it; its nearest barrier
    -- by the island's edge, not on across it; arrows the way round
    local fx, fy = j.x - arm.x, j.y - arm.y
    local fl = math.sqrt(fx * fx + fy * fy)
    fx, fy = fx / fl, fy / fl
    for _, b in ipairs(isl) do
      assert.truthy(math.abs(b.ax * fx + b.ay * fy) < 0.01, string.format('row along (%.2f, %.2f)', b.ax, b.ay))
      assert.truthy(b.ary < 0, 'arrows southish: clockwise')
    end
    assert.truthy(lo <= 4 + barriers.ISLAND_GAP + barriers.ISLAND_IN + 1.5, string.format('%.1f m from the ring', lo))
  end)

  it('stands a medium roundabout\'s island row at the head of the island, facing back at the join', function()
    -- (full size: its island ISLAND_MEDIUM or more in radius, under ISLAND_BIG)
    local isl, why, j, _, lo = slantwise(1)
    assert.truthy(#isl >= 2, why)
    -- the row's middle: square to the way from the join to it, and the
    -- island's nearest to the join (by the ring's road, in no more than
    -- ISLAND_IN); arrows the way round
    local mx, my = 0, 0
    for _, b in ipairs(isl) do mx, my = mx + b.x / #isl, my + b.y / #isl end
    local vx, vy = mx - j.x, my - j.y
    local vl = math.sqrt(vx * vx + vy * vy)
    for _, b in ipairs(isl) do
      assert.truthy(math.abs(b.ax * vx + b.ay * vy) / vl < 0.05, string.format('row along (%.2f, %.2f)', b.ax, b.ay))
      assert.truthy(b.ary < 0, 'arrows southish: clockwise')
    end
    assert.truthy(vl <= 4 + barriers.ISLAND_GAP + barriers.ISLAND_BACK + barriers.ISLAND_IN + 0.5, string.format('%.1f m from the join', vl))
    -- set back ISLAND_BACK from where it first fits: further from the join
    -- by that than without it
    local back = barriers.ISLAND_BACK
    barriers.ISLAND_BACK = 0
    local ok, near = pcall(slantwise, 1)
    barriers.ISLAND_BACK = back
    assert(ok, near)
    local nx, ny = 0, 0
    for _, b in ipairs(near) do nx, ny = nx + b.x / #near, ny + b.y / #near end
    local nl = math.sqrt((nx - j.x) ^ 2 + (ny - j.y) ^ 2)
    assert.near(back, vl - nl, 0.05)
    assert.truthy(lo <= 4 + barriers.ISLAND_GAP + barriers.ISLAND_IN + 1.5, string.format('%.1f m from the ring', lo))
  end)

  it('blocks the ring past the exit of a small roundabout only when left by its first road off', function()
    -- a small roundabout (its island under ISLAND_MEDIUM in radius); in from
    -- the south, round past the south-west, out west: clockwise
    local g = roundabout(12)
    local d = 12 / math.sqrt(2)
    local line = { p(0, -125), p(0, -12), p(-d, -d), p(-12, 0), p(-125, 0) }
    local r = barriers.roundabouts(g, line)[1]
    local list, why = barriers.planRoundabout(r, g, line, barriers.LENGTH)
    local past
    for _, b in ipairs(list) do if b.key:find('^past:') then past = past or b end end
    assert.is_not_nil(past, why)
    -- round the ring past the west, towards the north
    assert.truthy(past.x < 0 and past.y > 0, string.format('(%.1f, %.1f)', past.x, past.y))
    assert.equal('ringPast', past.type)
    -- left by its second road off (out north): none past the exit (one
    -- further round can be seen across it from the entry, as if it were the way)
    line = { p(0, -125), p(0, -12), p(-d, -d), p(-12, 0), p(-d, d), p(0, 12), p(0, 125) }
    r = barriers.roundabouts(g, line)[1]
    list, why = barriers.planRoundabout(r, g, line, barriers.LENGTH)
    for _, b in ipairs(list) do assert.is_nil(b.key:find('^past:'), why) end
    assert.truthy(why:find('1 road(s) off it blocked', 1, true), why)
  end)

  it('blocks the ring behind the entry of a small roundabout, its island too small for a row', function()
    local g = roundabout(9)
    local line = { p(0, -125), p(0, -9), p(-6.4, -6.4), p(-9, 0), p(-6.4, 6.4), p(0, 9), p(0, 125) }
    local r = barriers.roundabouts(g, line)[1]
    local list, why = barriers.planRoundabout(r, g, line, 3)
    local keys = {}
    for _, b in ipairs(list) do keys[b.key:match('^([^:]+)')] = b.type end
    assert.is_nil(keys.island, why)
    assert.equal('ringBehind', keys.behind, why)
    assert.truthy(why:find('its island too small', 1, true), why)
  end)

  it('finds a small roundabout whose road kinks where two roads join it', function()
    -- a real one (Milton Keynes), 74 m round: its nodes one way clockwise,
    -- bending 66 and 79 degrees at two of them; in from the south-east,
    -- round past the south-west road, out north-west
    local pts = { { -11.1, 3.4 }, { -10.7, 6.6 }, { -10.3, 8.1 }, { -9.1, 11.4 }, { -3.0, 11.8 }, { 0.3, 11.4 },
      { 2.4, 10.6 }, { 4.3, 9.4 }, { 8.2, 5.9 }, { 9.2, 3.7 }, { 9.7, 2.1 }, { 10.1, 0.5 }, { 10.2, -1.8 },
      { 10.1, -4.7 }, { 9.7, -6.9 }, { 8.6, -11.8 }, { 2.9, -11.6 }, { -0.2, -11.2 }, { -1.7, -10.7 },
      { -3.1, -10.1 }, { -5.6, -8.8 }, { -8.7, -6.3 }, { -10.3, -2.1 }, { -10.9, 0.8 } }
    local nodes = {}
    for k, q in ipairs(pts) do nodes['K' .. k] = { pos = p(q[1], q[2]), radius = 3, links = {} } end
    for k = 1, #pts do
      local a, b = 'K' .. k, 'K' .. (k % #pts + 1)
      nodes[a].links[b] = { oneWay = true, inNode = a, outNode = b }
    end
    nodes.SEarm = { pos = p(60, -80), radius = 3, links = { K16 = true } }
    nodes.NWarm = { pos = p(-60, 70), radius = 3, links = { K4 = true } }
    nodes.SWarm = { pos = p(-80, -40), radius = 3, links = { K22 = true } }
    local g = { nodes = nodes }
    local line = { nodes.SEarm.pos }
    for _, k in ipairs({ 16, 17, 18, 19, 20, 21, 22, 23, 24, 1, 2, 3, 4 }) do line[#line + 1] = nodes['K' .. k].pos end
    line[#line + 1] = nodes.NWarm.pos
    local list = barriers.roundabouts(g, line)
    assert.equal(1, #list)
    local rows, why = barriers.planRoundabout(list[1], g, line, 3)
    assert.truthy(why:find('gone round clockwise, 1 road(s) off it blocked', 1, true), why)
    local keys = {}
    for _, b in ipairs(rows) do keys[b.key:match('^([^:]+)')] = b.type end
    assert.equal('ringArm', keys.armSWarm, why)
  end)

  it('blocks a dead end off the ring by where the route leaves it, though its line passes its mouth', function()
    -- round the wrong way (south, past the east, out north), a coarse line
    -- cutting straight from the south to the north-east node, by which a
    -- road runs 8 m north-east to a dead end
    local g = roundabout()
    local ne = g.nodes.NE.pos
    g.nodes.stub = { pos = p(ne.x + 5.7, ne.y + 5.7), radius = 3, links = { NE = true } }
    local line = { p(0, -125), p(0, -25), p(ne.x, ne.y), p(0, 25), p(0, 125) }
    local r = barriers.roundabouts(g, line)[1]
    assert.equal('N', r.way[#r.way], 'leaves at the north')
    local list, why = barriers.planRoundabout(r, g, line, 3)
    local keys = {}
    for _, b in ipairs(list) do keys[b.key:match('^([^:]+)')] = b.type end
    assert.equal('ringArm', keys.armstub, why)
    assert.is_nil(keys.armNarm, 'not the road it leaves by')
  end)

  it('stands a big roundabout\'s island row along its edge just before the join', function()
    -- a big roundabout (about 500 m round), one way clockwise, its west side
    -- curving north-east the way the route comes in (62 degrees from east),
    -- which only clears the ring's road far round; out at the north
    local P = { { 80, 10 }, { 78, 35 }, { 82, 60 }, { 90, 85 }, { 103, 108 }, { 120, 127 }, { 140, 142 }, { 165, 152 },
      { 190, 155 }, { 215, 145 }, { 230, 120 }, { 235, 90 }, { 228, 60 }, { 212, 35 }, { 190, 18 }, { 160, 8 },
      { 130, 4 }, { 105, 4 } }
    local nodes = {}
    for k, q in ipairs(P) do nodes['R' .. k] = { pos = p(q[1], q[2]), radius = 4, links = {} } end
    for k = 1, #P do
      local a, b = 'R' .. k, 'R' .. (k % #P + 1)
      nodes[a].links[b] = { oneWay = true, inNode = a, outNode = b }
    end
    local a = math.rad(62)
    local j = nodes.R3.pos
    nodes.Iarm = { pos = p(j.x - math.cos(a) * 80, j.y - math.sin(a) * 80), radius = 4, links = { R3 = true } }
    nodes.Oarm = { pos = p(165, 250), radius = 4, links = { R8 = true } }
    local line = { nodes.Iarm.pos }
    for k = 3, 8 do line[#line + 1] = nodes['R' .. k].pos end
    line[#line + 1] = nodes.Oarm.pos
    local g = { nodes = nodes }
    local r = barriers.roundabouts(g, line)[1]
    local list, why = barriers.planRoundabout(r, g, line, 3)
    local isl = {}
    for _, b in ipairs(list) do if b.key:find('^island:') then isl[#isl + 1] = b end end
    assert.truthy(#isl >= 1, why)
    -- along the ring's road just before the join (the west side, coming
    -- north: south of it), by its edge, its arrows the way round (north)
    for _, b in ipairs(isl) do
      assert.truthy(b.y < j.y, string.format('(%.1f, %.1f): before the join', b.x, b.y))
      local near = math.huge
      for i = 1, #P do near = math.min(near, barriers.segDist(nodes['R' .. i].pos, nodes['R' .. (i % #P + 1)].pos, b)) end
      assert.truthy(near <= 4 + barriers.ISLAND_GAP + barriers.ISLAND_IN + 1, string.format('%.1f m from the ring', near))
      assert.truthy(b.ary > 0.9, string.format('arrows (%.2f, %.2f)', b.arx, b.ary))
    end
  end)

  it('has a small roundabout\'s island row of ISLAND_SMALL_MAX barriers', function()
    -- the octagon 12 m round its middle: its island about 13 m across (room
    -- for 3 at 85%)
    local g = roundabout(12)
    local line = { p(0, -125), p(0, -12), p(-8.5, -8.5), p(-12, 0), p(-8.5, 8.5), p(0, 12), p(0, 125) }
    local r = barriers.roundabouts(g, line)[1]
    local list, why = barriers.planRoundabout(r, g, line, 3)
    local isl = 0
    for _, b in ipairs(list) do if b.key:find('^island:') then isl = isl + 1 end end
    assert.equal(barriers.ISLAND_SMALL_MAX, isl, why)
  end)

  it('follows a route going round the wrong way (the quickest)', function()
    -- in from the south, round past the east (against the one way), out north
    local g = roundabout()
    local line = { p(0, -125), p(0, -25), p(17.7, -17.7), p(25, 0), p(17.7, 17.7), p(0, 25), p(0, 125) }
    local r = barriers.roundabouts(g, line)[1]
    local list, why = barriers.planRoundabout(r, g, line, 3)
    assert.truthy(why:find('anticlockwise', 1, true), why)
    local rows = {}
    for _, b in ipairs(list) do rows[b.key:match('^([^:]+)')] = rows[b.key:match('^([^:]+)')] or b end
    assert.is_not_nil(rows.armEarm, 'the road east, passed')
    assert.is_nil(rows.armWarm)
    -- anticlockwise: looking out (east) the arrows point left (north)
    assert.truthy(rows.armEarm.ary > 0.9, 'arrows north')
  end)

  it('makes the barriers for a roundabout on a run, and plans no turn there besides', function()
    local g = roundabout()
    local made = {}
    barriers.setGame({
      graph = function() return g end,
      make = function(b) local o = { b = b }; made[#made + 1] = o; return o end,
      move = function() end, remove = function() end, rebuild = function() end,
      range = function() return barriers.RANGE end,
    })
    barriers.reset()
    barriers.clear()
    -- in from the south, round past the west, out east: a right turn of 90
    -- degrees overall, at the roundabout
    local line = { p(0, -125), p(0, -25), p(-17.7, -17.7), p(-25, 0), p(-17.7, 17.7), p(0, 25), p(17.7, 17.7), p(25, 0), p(125, 0) }
    local cps = { cp(0, -125), cp(0, 25), cp(125, 0) }
    barriers.update(cps, false, p(0, -60), 0.1, 1, false, function() return line end)
    assert.truthy(barriers.count() > 0)
    for key in pairs(barriers.placed()) do assert.truthy(key:find('^ring:'), key) end
    barriers.setGame(nil)
  end)

  it('takes one-way streets round a town-centre block for a block, not a roundabout, though its corners are rounded', function()
    -- a triangle about 450 m round (as at Potters Bar): one-way, each corner
    -- rounded over three nodes so none bends past RING_BEND, round enough
    -- for RING_ROUND; the route down its east side and back up its north-west
    local corners = { p(150, 110), p(95, -65), p(5, 0) }
    local pts = {}
    for k = 1, 3 do
      local a, b, c = corners[(k - 2) % 3 + 1], corners[k], corners[k % 3 + 1]
      local function towards(q, d)
        local dx, dy = q.x - b.x, q.y - b.y
        local l = math.sqrt(dx * dx + dy * dy)
        return p(b.x + dx / l * d, b.y + dy / l * d)
      end
      pts[#pts + 1] = towards(a, 8)
      pts[#pts + 1] = towards(a, 2.5)
      pts[#pts + 1] = towards(c, 2.5)
      pts[#pts + 1] = towards(c, 8)
    end
    local nodes = {}
    for k, q in ipairs(pts) do nodes['B' .. k] = { pos = q, radius = 4, links = {} } end
    for k = 1, #pts do
      local a, b = 'B' .. k, 'B' .. (k % #pts + 1)
      nodes[a].links[b] = { oneWay = true, inNode = a, outNode = b }
    end
    local g = { nodes = nodes }
    local line = { p(200, 250), p(150, 110), p(95, -65), p(5, 0), p(-100, -100) }
    -- (it is round enough, and no node bends past RING_BEND: only bending
    -- evenly tells it apart)
    local area, len = 0, 0
    for k = 1, #pts do
      local a, b = pts[k], pts[k % #pts + 1]
      area = area + (a.x * b.y - b.x * a.y) / 2
      len = len + math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    end
    assert.truthy(math.abs(area) / len ^ 2 >= barriers.RING_ROUND and len <= barriers.RING_MAX)
    assert.is_false(barriers.bendsEvenly(pts))
    assert.equal(0, #barriers.roundabouts(g, line))
  end)

  it('takes a ring for a roundabout however few its nodes', function()
    for _, n in ipairs({ 6, 8, 21 }) do
      local pts = {}
      for k = 1, n do
        local a = 2 * math.pi * k / n
        pts[k] = p(16 * math.cos(a), 16 * math.sin(a))
      end
      assert.is_true(barriers.bendsEvenly(pts), n .. ' nodes')
    end
  end)

  it('ignores a loop of one-way roads the route doesn\'t drive', function()
    local g = roundabout()
    local line = { p(-125, -60), p(125, -60) }   -- passing south of it
    assert.equal(0, #barriers.roundabouts(g, line))
  end)

  it('finds the real roundabout on Get to Uncle Will\'s, not the longer loops out along its arms', function()
    local case = require('barriersRoads').roundabout
    local nodes = {}
    for id, n in pairs(case.nodes) do
      local links = {}
      for _, l in ipairs(n.links) do links[l] = true end
      nodes[id] = { pos = p(n[1], n[2]), radius = n[3], links = links }
    end
    for _, ow in ipairs(case.oneWay) do
      local f, t = ow[1], ow[2]
      if nodes[f].links[t] then nodes[f].links[t] = { oneWay = true, inNode = f, outNode = t }
      else nodes[t].links[f] = { oneWay = true, inNode = f, outNode = t } end
    end
    local line = {}
    for i, q in ipairs(case.path) do line[i] = p(q[1], q[2]) end
    local g = { nodes = nodes }
    local list = barriers.roundabouts(g, line)
    assert.equal(1, #list)
    local r = list[1]
    assert.near(176, r.len, 2)
    assert.equal(63, r.way[1], 'joins from the east')
    assert.equal(16, r.way[#r.way], 'leaves west')
    local rows, why = barriers.planRoundabout(r, g, line, 3.07)
    assert.truthy(why:find('clockwise, 1 road(s) off it blocked, a row on its island', 1, true), why)
    local keys = {}
    for _, b in ipairs(rows) do keys[b.key:match('^([^:]+)')] = true end
    assert.is_true(keys.arm77 and keys.island, why)
    -- (its road off it split in two: only the lane out blocked, not the lane in)
    assert.is_nil(keys.arm8, why)
    -- (a medium roundabout: past the exit too)
    assert.is_true(keys.past, why)
  end)
end)

describe('barriers exits (sideExit)', function()
  -- a road north up x = 0, the route along it; a road off east at the
  -- origin, its link data given (drivability, one way)
  local function tee(data, radius)
    local g = graph({ S = { 0, -200 }, J = { 0, 0 }, N = { 0, 200 }, E = { 100, 0 } },
      { { 'S', 'J' }, { 'J', 'N' }, { 'J', 'E' } }, radius)
    if data then g.nodes.J.links.E = data end
    return g
  end
  local line = { p(0, -200), p(0, 0), p(0, 200) }
  local function plan(g)
    local js = barriers.exitJunctions(g, line)
    assert.equal(1, #js, 'the junction the line runs through')
    return barriers.planExits(js[1], g, line)
  end

  it('blocks a road off the route with EXIT_FEWER fewer barriers than straight on, the race barrier', function()
    local list, why = plan(tee(nil, 4))
    assert.truthy(#list > 0, why)
    local L = barriers.LENGTHS.sideExit
    local onward = math.min(barriers.MAX_PER_ROAD, math.ceil(2 * 4 / L - 0.01))
    assert.equal(math.max(1, onward - barriers.EXIT_FEWER), #list, why)
    for _, b in ipairs(list) do
      assert.equal('sideExit', b.type)
      assert.truthy(b.x > 4, 'across the road east, off the route\'s')
      -- the race barrier's lines the way the route goes on (north)
      assert.truthy(b.ary > 0.9, string.format('arrows (%.2f, %.2f)', b.arx, b.ary))
    end
    assert.equal('/art/shapes/race/s_concrete_race_barrier.dae', barriers.SHAPES.sideExit)
  end)

  it('leaves out a road\'s row with a barrier end within LINE_CLEAR of the line', function()
    -- the line run off its road's middle, over toward the road off east
    local g = tee(nil, 4)
    local rowX = plan(g)[1].x
    local function along(x)
      local off = { p(x, -200), p(x, 0), p(x, 200) }
      local js = barriers.exitJunctions(g, off)
      assert.equal(1, #js)
      return barriers.planExits(js[1], g, off)
    end
    local list, why = along(rowX - barriers.LINE_CLEAR / 2)
    assert.equal(0, #list, why)
    assert.truthy(why:find('left open', 1, true), why)
    assert.truthy(#along(rowX - barriers.LINE_CLEAR * 1.5) > 0, 'clear of the line')
  end)

  it('blocks made roads only (EXIT_DRIVE), one way either way or not', function()
    assert.truthy(#plan(tee({ drivability = barriers.EXIT_DRIVE })) > 0, 'a minor road')
    assert.equal(0, #plan(tee({ drivability = barriers.EXIT_DRIVE - 0.1 })), 'a service road or track')
    assert.truthy(#plan(tee({ oneWay = true, inNode = 'E', outNode = 'J' })) > 0, 'one way in')
    assert.truthy(#plan(tee({ oneWay = true, inNode = 'J', outNode = 'E' })) > 0, 'one way out')
  end)

  it('sizes the row to the side road\'s own link, not the wide junction node, EXIT_MAX at most', function()
    local L = barriers.LENGTHS.sideExit
    -- a junction node as wide as a big main road, the side road off it narrow
    local g = tee({ inRadius = 3, outRadius = 3 }, 3)
    g.nodes.J.radius = barriers.MAX_PER_ROAD * L
    local list, why = plan(g)
    local own = math.ceil(2 * 3 / L - 0.01)
    assert.equal(math.max(1, own - barriers.EXIT_FEWER), #list, why)
    -- a wide side road: no more than EXIT_MAX
    local wide = barriers.MAX_PER_ROAD * L / 2
    list, why = plan(tee(nil, wide))
    assert.truthy(math.ceil(2 * wide / L - 0.01) - barriers.EXIT_FEWER > barriers.EXIT_MAX, 'a road that would take more')
    assert.equal(barriers.EXIT_MAX, #list, why)
  end)

  it('blocks a slip road joining the route\'s road at a shallow angle, not the route\'s road', function()
    -- a slip road off north-east, ARM_JOIN within the road north (one arm
    -- by angle), but clear of the line where it crosses ARM_RADIUS
    local r, ang = 2, math.rad(barriers.ARM_JOIN * 0.8)
    assert.truthy(barriers.ARM_RADIUS * math.sin(ang) > r + barriers.ON_ROAD, 'clear of the line')
    local g = graph({ S = { 0, -200 }, J = { 0, 0 }, N = { 0, 200 }, E = { 100 * math.sin(ang), 100 * math.cos(ang) } },
      { { 'S', 'J' }, { 'J', 'N' }, { 'J', 'E' } }, r)
    local list, why = plan(g)
    assert.truthy(#list > 0, why)
    for _, b in ipairs(list) do
      assert.truthy(b.x > r, string.format('on the slip road, not the route\'s (%.1f, %.1f)', b.x, b.y))
    end
  end)

  it('leaves open a road running back EXIT_LEAN or more past square to the route where its row stands, joining from behind', function()
    local r = 2
    -- a road off east, deg from the road south (from -1: behind; 1: ahead);
    -- its row square to it, its arrows north 90 - deg off the route's way
    local function slip(deg, from)
      local a = math.rad(deg)
      return graph({ S = { 0, -200 }, J = { 0, 0 }, N = { 0, 200 }, E = { 100 * math.sin(a), from * 100 * math.cos(a) } },
        { { 'S', 'J' }, { 'J', 'N' }, { 'J', 'E' } }, r)
    end
    local away, square = 90 - barriers.EXIT_LEAN - 3, 90 - barriers.EXIT_LEAN + 3
    local list, why = plan(slip(away, -1))
    assert.equal(0, #list, 'joining from behind (south, the way the route came)')
    assert.truthy(why:find('joining from behind', 1, true), why)
    assert.truthy(#plan(slip(square, -1)) > 0, 'nearer square to the route')
    assert.truthy(#plan(slip(away, 1)) > 0, 'splitting off ahead')
    -- straight back from the road left on (its arrows' way a toss-up), the
    -- route arriving from 30 degrees east of south; out past ARM_RADIUS,
    -- then bending off west (not back alongside the road arrived on)
    for _, off in ipairs({ 0, 3 }) do
      local a, o, out = math.rad(30), math.rad(off), barriers.ARM_RADIUS + 10
      local ax, ay = out * math.sin(o), -out * math.cos(o)
      local from = { 200 * math.sin(a), -200 * math.cos(a) }
      local g = graph({ S = from, J = { 0, 0 }, N = { 0, 200 }, A = { ax, ay }, B = { ax - 100, ay } },
        { { 'S', 'J' }, { 'J', 'N' }, { 'J', 'A' }, { 'A', 'B' } }, r)
      local bent = { p(from[1], from[2]), p(0, 0), p(0, 200) }
      local js = barriers.exitJunctions(g, bent)
      list, why = barriers.planExits(js[1], g, bent)
      assert.equal(0, #list, string.format('straight back, %d degrees east: %s', off, why))
      assert.truthy(why:find('joining from behind', 1, true), why)
    end
  end)

  it('leaves open a road off the side arrived from that curves round to run back alongside it', function()
    -- off west, just behind square (its row's lean under EXIT_LEAN), then
    -- bending to run south beside the road south (to = its far end)
    local function curving(to, flip)
      local f = flip or 1
      return graph({ S = { 0, -200 }, J = { 0, 0 }, N = { 0, 200 }, A = { -16, -0.5 * f }, B = { -20, -21 * f }, C = to },
        { { 'S', 'J' }, { 'J', 'N' }, { 'J', 'A' }, { 'A', 'B' }, { 'B', 'C' } }, 2)
    end
    local leaves = math.deg(math.atan2(16, 0.5))
    assert.truthy(90 - leaves < barriers.EXIT_LEAN and leaves < barriers.EXIT_BACK_SIDE, 'leaves on the side arrived from')
    assert.equal(0, #plan(curving({ -22, -120 })), 'runs back alongside')
    assert.truthy(#plan(curving({ -120, -30 })) > 0, 'runs off west')
    assert.truthy(#plan(curving({ -22, 120 }, -1)) > 0, 'the same ahead, running on alongside')
  end)

  it('blocks a junction in the middle of a long straight piece of the line', function()
    local g = tee()
    local long = { p(0, -4 * barriers.SCAN), p(0, 4 * barriers.SCAN) }
    local js = barriers.exitJunctions(g, long)
    assert.equal(1, #js)
    local list, why = barriers.planExits(js[1], g, long)
    assert.truthy(#list > 0, why)
  end)

  it('finds no junction off the line, nor one by a roundabout', function()
    local g = tee()
    assert.equal(0, #barriers.exitJunctions(g, { p(30, -200), p(30, 200) }), 'the line 30 m off')
    assert.equal(0, #barriers.exitJunctions(g, line, nil, nil, { { q = p(0, 10), radius = 10 } }), 'a roundabout there')
  end)

  it('leaves out an exit row where another row blocks that road', function()
    local list = {
      { x = 10, y = 1, type = 'sideExit' }, { x = 10, y = -1, type = 'onward' },
      { x = 10, y = 1 + barriers.EXIT_COVERED + 1, type = 'sideExit' },
      { x = -10, y = 0, type = 'sideExit' }, { x = -10, y = 1, type = 'bendOutside' },
    }
    local kept = barriers.dropCovered(list)
    assert.equal(4, #kept)
    for _, b in ipairs(kept) do assert.is_false(b.x == 10 and b.y == 1, 'the covered one') end
  end)

  it('stands exit rows only with them shown, and makes them as the race barrier', function()
    local made = {}
    barriers.setGame({
      graph = function() return tee() end,
      make = function(b) local o = { b = b }; made[#made + 1] = o; return o end,
      move = function() end, remove = function() end, rebuild = function() end,
      range = function() return barriers.RANGE end,
    })
    local cps = { cp(0, -200), cp(0, 200) }
    local function whole() return line end
    local ok, err = pcall(function()
      barriers.OPTIONAL_SHOWN.sideExit = false
      barriers.update(cps, false, p(0, -50), barriers.PLAN_EVERY, 1, false, whole)
      assert.equal(0, #made, 'hidden by default')
      barriers.OPTIONAL_SHOWN.sideExit = true
      barriers.update(cps, false, p(0, -50), barriers.PLAN_EVERY, 1, false, whole)
      assert.truthy(#made > 0, 'shown')
      for _, o in ipairs(made) do assert.equal('sideExit', o.b.type) end
    end)
    barriers.OPTIONAL_SHOWN.sideExit = false
    barriers.clear(false)
    barriers.setGame(nil)
    assert(ok, err)
  end)
end)

describe('barriers.cornerCandidates', function()
  local cps = { cp(0, -300), cp(0, 25), cp(300, 25) }

  it('names a turn after the checkpoint nearest it, and plans it from its own lines', function()
    local corners = barriers.corners({ p(0, -300), p(0, 0), p(300, 0) })
    local list = barriers.cornerCandidates(corners, cps, false, p(0, 0), 1e9, 0)
    assert.equal(1, #list)
    assert.equal('turn1', list[1].i)
    assert.equal('turn 25 m from ' .. barriers.label(2, 3, false), list[1].label)
    assert.near(-barriers.CORNER_REACH, list[1].prev.y, 1e-6)
    assert.near(barriers.CORNER_REACH, list[1].next.x, 1e-6)
    local at = barriers.cornerCandidates(barriers.corners({ p(0, -300), p(0, 25), p(300, 25) }), cps, false, p(0, 0), 1e9, 0)
    assert.equal('turn at ' .. barriers.label(2, 3, false), at[1].label)
  end)

  it('only within range, or keep more for one that had barriers', function()
    local corners = barriers.corners({ p(0, -300), p(0, 0), p(300, 0) })
    local car = p(0, -(barriers.RANGE + 50))
    assert.equal(0, #barriers.cornerCandidates(corners, cps, false, car, barriers.RANGE, barriers.RANGE_KEEP))
    assert.equal(1, #barriers.cornerCandidates(corners, cps, false, car, barriers.RANGE, barriers.RANGE_KEEP, { turn1 = true }))
  end)
end)

describe('barriers.update', function()
  local made, removed, moved, rebuilds, g

  before_each(function()
    made, removed, moved, rebuilds = {}, 0, 0, 0
    g = crossroads()
    barriers.setGame({
      graph = function() return g end,
      make = function(b) local o = { b = b }; made[#made + 1] = o; return o end,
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
    assert.equal(3, barriers.count(), 'straight on, three barriers')
    assert.equal(0, rebuilds)
    barriers.update(route, false, p(0, -100), barriers.REBUILD_AFTER, 1)
    assert.equal(1, rebuilds)
    barriers.update(route, false, p(0, -100), barriers.REBUILD_AFTER, 1)
    assert.equal(1, rebuilds, 'nothing changed since')
  end)

  it('plans the route map\'s turns, between checkpoints too', function()
    -- the checkpoints miss the junction (the middle one 40 m past it, on the
    -- road taken); the map turns at it
    local cps = { cp(0, -300), cp(40, 0), cp(300, 0) }
    local line = function() return { p(0, -300), p(0, 0), p(300, 0) } end
    barriers.update(cps, false, p(0, -100), 0.1, 1, false, line)
    assert.equal(3, barriers.count(), 'straight on, three barriers')
    for key in pairs(barriers.placed()) do assert.truthy(key:find('^turn1:'), key) end
  end)

  it('stands an optional row only with its setting on (OPTIONAL_SHOWN), planned all the same', function()
    local sets = { { cp = 2, type = 'bendOutside', x = 0, y = 8, z = 0, arx = 1, ary = 0, count = 3 } }
    barriers.OPTIONAL_SHOWN.bendOutside = false
    barriers.update(route, false, p(0, -100), 0.1, 1, false, nil, function() return sets end)
    assert.equal(0, barriers.count(), 'none stood')
    barriers.OPTIONAL_SHOWN.bendOutside = true
    barriers.update(route, false, p(0, -100), barriers.PLAN_EVERY, 1, false, nil, function() return sets end)
    assert.equal(3, barriers.count(), 'stood once it\'s on')
  end)

  it('stands a stored plan as it is, planning nothing, and only the sets within range', function()
    local planned = false
    local plan = barriers.planCheckpoint
    barriers.planCheckpoint = function(...) planned = true; return plan(...) end
    local sets = {
      { cp = 2, type = 'onward', x = 0, y = 8, z = 0, arx = 1, ary = 0, count = 3 },
      { cp = 3, type = 'tHead', x = 300, y = barriers.RANGE + 50, z = 0, arx = 0, ary = 1, count = 2 },
    }
    barriers.update(route, false, p(0, -100), 0.1, 1, false, nil, function() return sets end)
    barriers.planCheckpoint = plan
    assert.is_false(planned, 'nothing planned')
    assert.equal(3, barriers.count(), 'the near set\'s three; the far one out of range')
    local xs = {}
    for key, b in pairs(barriers.placed()) do
      assert.truthy(key:find('^cp2:set1:'), key)
      assert.near(8, b.y, 1e-6)
      xs[#xs + 1] = b.x
    end
    table.sort(xs)
    local L = barriers.LENGTH
    assert.near(-L, xs[1], 1e-6); assert.near(0, xs[2], 1e-6); assert.near(L, xs[3], 1e-6)
  end)

  it('stands barriers only within the player\'s distance (SHOW_RANGE), RANGE at most', function()
    local sets = { { cp = 2, type = 'onward', x = 0, y = 8, z = 0, arx = 1, ary = 0, count = 3 } }
    local function stored() return sets end
    local car = p(0, -100)
    local d = 108   -- (the car to the set)
    barriers.SHOW_RANGE = d - 10
    barriers.update(route, false, car, 0.1, 1, false, nil, stored)
    assert.equal(0, barriers.count(), 'past the distance')
    barriers.SHOW_RANGE = d + 10
    barriers.update(route, false, car, barriers.PLAN_EVERY, 1, false, nil, stored)
    assert.equal(3, barriers.count(), 'within it')
    -- (no further than RANGE, whatever it's set to)
    barriers.reset(); barriers.clear()
    sets[1].y = barriers.RANGE + 50
    barriers.SHOW_RANGE = barriers.RANGE + 200
    barriers.update(route, false, car, 0.1, 1, false, nil, stored)
    barriers.SHOW_RANGE = nil
    assert.equal(0, barriers.count(), 'past RANGE')
    assert.equal(barriers.RANGE, require('earthTimeTrial/settings').RANGES.barrierDistance[2], 'the setting\'s most')
  end)

  it('stands a stored set only once the road graph has a road near it (its ground loaded)', function()
    -- a set off the crossroads' roads, STORED_ROAD + 20 m east of its
    -- eastern end, the car near
    local x = 100 + barriers.STORED_ROAD + 20
    local sets = { { cp = 2, type = 'onward', x = x, y = 0, z = 0, arx = 0, ary = 1, count = 3 } }
    local function stored() return sets end
    barriers.update(route, false, p(x, -100), 0.1, 1, false, nil, stored)
    assert.equal(0, barriers.count(), 'not yet: no road there')
    -- its road loads
    local more = crossroads()
    more.nodes.E.links.F = true
    more.nodes.F = { pos = p(x + 100, 0), radius = 4, links = {} }
    g = more
    barriers.update(route, false, p(x, -100), barriers.PLAN_EVERY, 1, false, nil, stored)
    assert.equal(3, barriers.count(), 'stood once its road\'s there')
    -- (and stays, the road graph gone again)
    g = { nodes = {} }
    barriers.update(route, false, p(x, -90), barriers.PLAN_EVERY, 1, false, nil, stored)
    assert.equal(3, barriers.count(), 'kept')
  end)

  it('rebuilds the collision for barriers far off only every REBUILD_FAR_EVERY s, near ones once quiet', function()
    local sets = { { cp = 2, type = 'onward', x = 0, y = 8, z = 0, arx = 1, ary = 0, count = 3 } }
    local function stored() return sets end
    local far = p(0, -(barriers.REBUILD_NEAR + 50))
    barriers.update(route, false, far, 0.1, 1, false, nil, stored)
    assert.equal(3, barriers.count())
    local t = 0
    while t < barriers.REBUILD_FAR_EVERY - 1 do
      barriers.update(route, false, far, 0.5, 1, false, nil, stored); t = t + 0.5
    end
    assert.equal(0, rebuilds, 'not yet: all of them far off')
    barriers.update(route, false, far, 1.5, 1, false, nil, stored)
    assert.equal(1, rebuilds, 'within REBUILD_FAR_EVERY')
    -- near the car: once quiet
    sets[2] = { cp = 2, type = 'onward', x = 0, y = -60, z = 0, arx = 1, ary = 0, count = 1 }
    local near = p(0, -100)
    barriers.update(route, false, near, barriers.PLAN_EVERY, 1, false, nil, stored)
    barriers.update(route, false, near, barriers.REBUILD_AFTER, 1, false, nil, stored)
    assert.equal(2, rebuilds, 'once quiet')
  end)

  it('keeps a plan on a run, each turn once the map\'s driven past it, moved with a rebase', function()
    -- the route: north up x = 0, right at the crossroads, east; the map
    -- grows as it's driven
    local cps = { cp(0, -300), cp(40, 0), cp(300, 0) }
    local driven = { p(0, -300), p(0, -150) }
    local line = function() return driven end
    barriers.recordStart()
    barriers.record(cps, false, p(0, -150), 1, line, false)
    driven = { p(0, -300), p(0, 0), p(50, 0) }
    barriers.record(cps, false, p(50, 0), 1, line, false)
    -- the turn not yet settled: the map only 50 m past it; more driven
    driven = { p(0, -300), p(0, 0), p(50, 0), p(50 + barriers.SETTLED + 10, 0) }
    barriers.record(cps, false, p(150, 0), 1, line, false)
    -- the origin moves 10 m east before the finish: the checkpoints given there
    local shifted = { cp(10, -300), cp(50, 0), cp(310, 0) }
    local whole = function() return { p(10, -300), p(10, 0), p(310, 0) } end
    local all, complete, missing = barriers.recordFinish(shifted, false, p(310, 0), whole)
    assert.is_true(complete, tostring(missing))
    local sets, exits = splitExits(all)
    assert.equal(1, #sets, 'the row straight on')
    local st = sets[1]
    assert.equal('onward', st.type)
    assert.equal(2, st.cp, 'kept against the nearest checkpoint')
    assert.near(10, st.x, 1e-6, 'moved with the origin'); assert.truthy(st.y > 4)
    assert.equal(3, st.count)
    -- and the road off west (the turn's inside): an exit row, EXIT_FEWER
    -- fewer than straight on across a road as wide
    assert.equal(1, #exits, 'the exit west')
    assert.equal(math.max(1, st.count - barriers.EXIT_FEWER), exits[1].count)
    assert.truthy(exits[1].x < 10, 'west of the crossroads')
    assert.is_false(barriers.recording())
  end)

  it('keeps a plan with none standing (barriers off in the settings)', function()
    local cps = { cp(0, -300), cp(40, 0), cp(300, 0) }
    local whole = function() return { p(0, -300), p(0, 0), p(300, 0) } end
    barriers.recordStart()
    for _, y in ipairs({ -150, -60, 0 }) do
      barriers.update(nil, false, nil, barriers.PLAN_EVERY)
      barriers.record(cps, false, p(0, y), barriers.PLAN_EVERY, whole, true, 1)
    end
    local sets, complete = barriers.recordFinish(cps, false, p(300, 0), whole, 1)
    assert.is_true(complete)
    assert.equal(1, #splitExits(sets), 'the row straight on')
    assert.equal(0, #made, 'none stood')
  end)

  it('keeps the newest plan of a turn made with the car near, not one from before its roads loaded', function()
    -- the car set down at the start, the roads round the crossroads not in
    -- yet: planned with none (as after Start at Uncle Will's)
    local cps = { cp(0, -100), cp(40, 0), cp(300, 0) }
    local whole = function() return { p(0, -100), p(0, 0), p(300, 0) } end
    local full = g
    g = { nodes = {} }
    barriers.recordStart()
    barriers.record(cps, false, p(0, -100), 1, whole, true)
    -- the roads in a moment later, the car still near
    g = full
    barriers.record(cps, false, p(0, -60), barriers.PLAN_EVERY, whole, true)
    local all, complete = barriers.recordFinish(cps, false, p(300, 0), whole)
    assert.is_true(complete)
    local sets = splitExits(all)
    assert.equal(1, #sets, 'the row straight on, planned again with the roads there')
    assert.equal('onward', sets[1].type)
  end)

  it('keeps a junction\'s exits once when the node it\'s centred on moves as its roads load', function()
    local cps = { cp(0, -300), cp(40, 0), cp(300, 0) }
    local whole = function() return { p(0, -300), p(0, 0), p(300, 0) } end
    barriers.recordStart()
    barriers.record(cps, false, p(0, -60), 1, whole, true)
    -- the junction's node a few metres back down the road south now (more
    -- than the old 5 m, within ARM_RADIUS)
    local moved = crossroads()
    moved.nodes.J.pos = p(0, -barriers.ARM_RADIUS / 3)
    g = moved
    barriers.record(cps, false, p(0, -40), barriers.PLAN_EVERY, whole, true)
    local all = barriers.recordFinish(cps, false, p(300, 0), whole)
    local _, exits = splitExits(all)
    assert.equal(1, #exits, 'the exit west, once')
  end)

  it('keeps a turn\'s row near another part of the route that planning keeps (the whole map known)', function()
    -- right at the crossroads, east, then back west CROSS_NEAR + 5 m north
    -- of it: the row straight on is nearer it than CROSS_NEAR, the junction not
    local back = barriers.CROSS_NEAR + 5
    local cps = { cp(0, -300), cp(40, 0), cp(-300, back) }
    local whole = function() return { p(0, -300), p(0, 0), p(300, 0), p(300, back), p(-300, back) } end
    barriers.recordStart()
    barriers.record(cps, false, p(0, -60), 1, whole, true)
    local all = barriers.recordFinish(cps, false, p(-300, back), whole)
    local sets = splitExits(all)
    assert.equal(1, #sets, 'the row straight on')
    assert.truthy(back - sets[1].y < barriers.CROSS_NEAR, 'nearer the route\'s way back than CROSS_NEAR')
  end)

  it('leaves out of a kept plan the rows where the route crosses itself, and says a turn not planned', function()
    local cps = { cp(0, -300), cp(40, 0), cp(300, 300) }
    -- right at the crossroads, then later back through it on a diagonal
    local whole = function() return { p(0, -300), p(0, 0), p(300, 0), p(300, 300), p(-300, -300) } end
    barriers.recordStart()
    local sets, complete, missing = barriers.recordFinish(cps, false, p(0, -50), whole)
    assert.equal(0, #sets)
    -- (the far corners, 300 m off, weren't planned: the car was never near)
    assert.is_false(complete)
    assert.truthy(missing >= 1)
  end)

  it('plans the checkpoints when there\'s no route map', function()
    barriers.update(route, false, p(0, -100), 0.1, 1, false, function() return nil end)
    assert.equal(3, barriers.count())
    for key in pairs(barriers.placed()) do assert.truthy(key:find('^2:'), key) end
  end)

  it('stands them on the ground, keeping that height when they move', function()
    local grounds = 0
    local movedTo = {}
    barriers.setGame({
      graph = function() return g end,
      make = function(b) local o = { b = b }; made[#made + 1] = o; return o end,
      move = function(o, b) moved = moved + 1; movedTo[#movedTo + 1] = b end,
      remove = function() removed = removed + 1 end,
      rebuild = function() rebuilds = rebuilds + 1 end,
      range = function() return barriers.RANGE end,
      ground = function(x, y, z) grounds = grounds + 1; return z - 0.5 end,
    })
    barriers.update(route, false, p(0, -100), 0.1, 1)
    assert.equal(3, #made)
    for _, o in ipairs(made) do assert.near(-0.5, o.b.z, 1e-6, 'half a metre down, on the ground') end
    local measured = grounds
    assert.truthy(measured >= 3, 'measured when made')
    -- a rebase: the same barriers, moved; not measured again (it would find
    -- the barrier itself)
    for _, n in pairs(g.nodes) do n.pos = { x = n.pos.x + 10, y = n.pos.y, z = 0 } end
    g.index = nil
    local shifted = {}
    for i, c in ipairs(route) do shifted[i] = cp(c.pos.x + 10, c.pos.y) end
    barriers.update(shifted, false, p(10, -100), 0.01, 2)
    assert.equal(3, #movedTo)
    assert.equal(measured, grounds, 'not measured again')
    for _, b in ipairs(movedTo) do assert.near(-0.5, b.z, 1e-6) end
  end)

  it('keeps a plan made with the car nearer over one from further off', function()
    barriers.update(route, false, p(0, -100), 0.1, 1)
    assert.equal(3, barriers.count())
    -- further off, the road graph has lost the road straight on: a T
    g.nodes.N1, g.nodes.N = nil, nil
    g.nodes.J.links.N1 = nil
    g.index = nil
    barriers.update(route, false, p(0, -400), barriers.PLAN_EVERY, 1)
    assert.equal(3, barriers.count(), 'the nearer plan kept')
    for key in pairs(barriers.placed()) do assert.falsy(key:find(':T:'), key) end
    -- nearer again: planned afresh, now the head of the T (made once the
    -- old row's collision is rebuilt: it stood near)
    barriers.update(route, false, p(0, -50), barriers.PLAN_EVERY, 1)
    barriers.update(route, false, p(0, -50), barriers.REBUILD_AFTER, 1)
    barriers.update(route, false, p(0, -50), barriers.PLAN_EVERY, 1)
    local heads = 0
    for key in pairs(barriers.placed()) do if key:find(':T:') then heads = heads + 1 end end
    assert.is_true(heads > 0)
  end)

  it('lets a newer plan from about as near replace a kept one (the roads round it filling in)', function()
    -- the first plan, the road straight on not streamed in yet: a T
    local saved = { N1 = g.nodes.N1, N = g.nodes.N, link = g.nodes.J.links.N1 }
    g.nodes.N1, g.nodes.N = nil, nil
    g.nodes.J.links.N1 = nil
    g.index = nil
    barriers.update(route, false, p(0, -50), 0.1, 1)
    local heads = 0
    for key in pairs(barriers.placed()) do if key:find(':T:') then heads = heads + 1 end end
    assert.is_true(heads > 0, 'a T at first')
    -- the road in now; the car a little further off (within NEAR_SLACK)
    g.nodes.N1, g.nodes.N, g.nodes.J.links.N1 = saved.N1, saved.N, saved.link
    g.index = nil
    local d = 50 + barriers.NEAR_SLACK / 2
    barriers.update(route, false, p(0, -d), barriers.PLAN_EVERY, 1)
    barriers.update(route, false, p(0, -d), barriers.REBUILD_AFTER, 1)
    barriers.update(route, false, p(0, -d), barriers.PLAN_EVERY, 1)
    for key in pairs(barriers.placed()) do assert.falsy(key:find(':T:'), key) end
    assert.equal(3, barriers.count(), 'straight on, three barriers')
  end)

  it('makes no barrier where one stood until the collision is rebuilt (its ground would be the old one\'s top)', function()
    local grounds = {}
    barriers.setGame({
      graph = function() return g end,
      make = function(b) local o = { b = b }; made[#made + 1] = o; return o end,
      move = function() moved = moved + 1 end,
      remove = function() removed = removed + 1 end,
      rebuild = function() rebuilds = rebuilds + 1 end,
      range = function() return barriers.RANGE end,
      ground = function(x, y, z) grounds[#grounds + 1] = { x, y }; return z end,
    })
    barriers.update(route, false, p(0, -100), 0.1, 1)
    assert.equal(3, barriers.count())
    -- the junction moves 1.5 m east (the plan changes): the three move, and
    -- a barrier now planned where one stood waits
    for _, n in pairs(g.nodes) do n.pos = { x = n.pos.x + 1.5, y = n.pos.y, z = 0 } end
    g.index = nil
    local before = #made
    -- (widen the road so a fourth barrier is planned)
    for _, n in pairs(g.nodes) do n.radius = 6 end
    barriers.update(route, false, p(0, -100), barriers.PLAN_EVERY, 1)
    assert.equal(before, #made, 'none made next to where they stood')
    barriers.update(route, false, p(0, -100), barriers.REBUILD_AFTER, 1)
    barriers.update(route, false, p(0, -100), barriers.PLAN_EVERY, 1)
    assert.truthy(#made > before, 'made once rebuilt')
  end)

  it('keeps the nearer plan across a rebase, moved into the new frame', function()
    barriers.update(route, false, p(0, -100), 0.1, 1)
    -- the origin moves 10 m and, far off now, the road straight on is missing
    for _, n in pairs(g.nodes) do n.pos = { x = n.pos.x + 10, y = n.pos.y, z = 0 } end
    g.nodes.N1, g.nodes.N = nil, nil
    g.nodes.J.links.N1 = nil
    g.index = nil
    local shifted = {}
    for i, c in ipairs(route) do shifted[i] = cp(c.pos.x + 10, c.pos.y) end
    barriers.update(shifted, false, p(10, -400), 0.01, 2)
    assert.equal(3, barriers.count(), 'the nearer plan kept')
    for key, b in pairs(barriers.placed()) do
      assert.falsy(key:find(':T:'), key)
      assert.near(math.max(barriers.MOUTH_MIN, 4 + barriers.MOUTH_GAP), b.y, 1e-6)
    end
    local xs = {}
    for _, b in pairs(barriers.placed()) do xs[#xs + 1] = b.x end
    table.sort(xs)
    assert.near(10 - barriers.LENGTH, xs[1], 1e-6, 'moved 10 m with the origin'); assert.near(10 + barriers.LENGTH, xs[3], 1e-6)
  end)

  it('logs a checkpoint again only when its plan changes, not when an older one is kept', function()
    local lines = {}
    local realLog = rawget(_G, 'log')
    _G.log = function(_, _, msg) lines[#lines + 1] = msg end
    local ok, err = pcall(function()
      -- the car edging nearer and further: the same plan each time
      for k, y in ipairs({ -100, -101, -99, -102, -100 }) do
        barriers.update(route, false, p(0, y), barriers.PLAN_EVERY, 1)
      end
    end)
    _G.log = realLog
    assert(ok, err)
    local said = 0
    for _, l in ipairs(lines) do if l:find('checkpoint ' .. barriers.label(2, 3, false) .. ' (', 1, true) then said = said + 1 end end
    assert.equal(1, said)
  end)

  it('keeps the roads saved from a plan with more of them, not a later one with fewer (debugging)', function()
    local saved
    local realWrite = rawget(_G, 'jsonWriteFile')
    _G.jsonWriteFile = function(_, data) saved = data end
    barriers.SHOW_DEBUG = true
    local ok, err = pcall(function()
      barriers.update(route, false, p(0, -100), 0.1, 1)
      local key = 'checkpoint ' .. barriers.label(2, 3, false)
      local before = #saved.checkpoints[key].nodes
      -- far off now, the road straight on not loaded: planned again, with less
      g.nodes.N1, g.nodes.N = nil, nil
      g.nodes.J.links.N1 = nil
      g.index = nil
      barriers.update(route, false, p(0, -400), barriers.PLAN_EVERY, 1)
      assert.equal(before, #saved.checkpoints[key].nodes)
    end)
    _G.jsonWriteFile, barriers.SHOW_DEBUG = realWrite, false
    assert(ok, err)
  end)

  it('saves the roads round each checkpoint near the car, with what the game gives on links (debugging)', function()
    local saved
    local realWrite = rawget(_G, 'jsonWriteFile')
    _G.jsonWriteFile = function(_, data) saved = data end
    -- the game's links can be tables: one-way and so on
    g.nodes.J.links.N1 = { oneWay = true, drivability = 1 }
    -- (only with the debugging shown: none written without)
    barriers.update(route, false, p(0, -90), 0.1, 1)
    assert.is_nil(saved, 'no dump with the debugging not shown')
    barriers.clear()
    barriers.SHOW_DEBUG = true
    local ok, err = pcall(barriers.update, route, false, p(0, -90), 0.1, 1)
    _G.jsonWriteFile, barriers.SHOW_DEBUG = realWrite, false
    assert(ok, err)
    assert.is_not_nil(saved, 'the dump written')
    local e = saved.checkpoints['checkpoint ' .. barriers.label(2, 3, false)]
    assert.is_not_nil(e, 'the middle checkpoint, 90 m off, saved')
    assert.is_nil(saved.checkpoints['checkpoint ' .. barriers.label(1, 3, false)], 'the start, 210 m off, not yet')
    local found = false
    for _, n in ipairs(e.nodes) do
      for _, d in ipairs(n.data or {}) do
        if d.oneWay == true and d.drivability == 1 then found = true end
      end
    end
    assert.is_true(found, 'the link\'s one-way saved')
  end)

  it('saves the roads round each checkpoint near the car and its stored sets, on a stored plan (debugging)', function()
    local saved
    local realWrite = rawget(_G, 'jsonWriteFile')
    _G.jsonWriteFile = function(_, data) saved = data end
    barriers.SHOW_DEBUG = true
    local cp = route[2].pos
    local sets = { { cp = 2, type = 'onward', x = cp.x + 3, y = cp.y + 4, z = 0, arx = 1, ary = 0, count = 2 } }
    local ok, err = pcall(barriers.update, route, false, p(0, -90), 0.1, 1, false, nil, function() return sets end)
    _G.jsonWriteFile, barriers.SHOW_DEBUG = realWrite, false
    assert(ok, err)
    assert.is_not_nil(saved, 'the dump written')
    local e = saved.checkpoints['checkpoint ' .. barriers.label(2, 3, false)]
    assert.is_not_nil(e, 'the middle checkpoint saved')
    assert.truthy(#e.nodes > 0)
    assert.equal(1, #e.sets)
    assert.equal('onward', e.sets[1].type)
    assert.near(3, e.sets[1].x, 1e-6); assert.near(4, e.sets[1].y, 1e-6)
  end)

  it('keeps the debugging file through the barriers going off after a run, and starts it again for another route', function()
    local saved
    local realWrite = rawget(_G, 'jsonWriteFile')
    _G.jsonWriteFile = function(_, data) saved = data end
    barriers.SHOW_DEBUG = true
    local old = 'checkpoint ' .. barriers.label(2, 3, false)
    local ok, err = pcall(function()
      barriers.resetDump()
      barriers.update(route, false, p(0, -90), 0.1, 1)
      assert.is_not_nil(saved.checkpoints[old])
      -- off after the run, then on again (the next run, its plan stored now):
      -- what the first run saved is still there
      barriers.update(nil, false, nil, 0.1)
      barriers.update(route, false, p(300, -10), barriers.PLAN_EVERY, 1, false, nil,
        function() return { { cp = 3, type = 'onward', x = 300, y = 8, z = 0, arx = 1, ary = 0, count = 2 } } end)
      assert.is_not_nil(saved.checkpoints[old], 'the first run\'s roads kept')
      -- another route: its first two checkpoints (the second its finish)
      barriers.update(nil, false, nil, 0.1)
      barriers.resetDump()
      barriers.update({ route[1], route[2] }, false, p(0, -90), barriers.PLAN_EVERY, 1)
    end)
    _G.jsonWriteFile, barriers.SHOW_DEBUG = realWrite, false
    assert(ok, err)
    assert.is_not_nil(saved.checkpoints['checkpoint ' .. barriers.label(2, 2, false)], 'this route\'s')
    assert.is_nil(saved.checkpoints[old], 'not the last one\'s')
  end)

  it('keeps the debugging file through the same route opened again, and a game restarted on the same build', function()
    local saved, file
    local realWrite, realRead = rawget(_G, 'jsonWriteFile'), rawget(_G, 'jsonReadFile')
    _G.jsonWriteFile = function(_, data) saved = data; file = data end
    _G.jsonReadFile = function() return file end
    barriers.SHOW_DEBUG = true
    local old = 'checkpoint ' .. barriers.label(2, 3, false)
    local ok, err = pcall(function()
      barriers.resetDump('route A')
      barriers.update(route, false, p(0, -90), 0.1, 1)
      assert.is_not_nil(saved.checkpoints[old])
      assert.equal('route A', saved.route)
      -- opened again: kept
      barriers.update(nil, false, nil, 0.1)
      barriers.resetDump('route A')
      barriers.update(route, false, p(300, -10), barriers.PLAN_EVERY, 1, false, nil,
        function() return { { cp = 3, type = 'onward', x = 300, y = 8, z = 0, arx = 1, ary = 0, count = 2 } } end)
      assert.is_not_nil(saved.checkpoints[old], 'kept opened again')
      -- the game restarted (all gone but the file), the same route: the file's kept
      barriers.clear(false)
      barriers.resetDump('route A')
      barriers.update(route, false, p(300, -10), barriers.PLAN_EVERY, 1, false, nil,
        function() return { { cp = 3, type = 'onward', x = 300, y = 8, z = 0, arx = 1, ary = 0, count = 2 } } end)
      assert.is_not_nil(saved.checkpoints[old], 'kept from the file')
      -- the route changed: not
      barriers.clear(false)
      barriers.resetDump('route A changed')
      barriers.update(route, false, p(300, -10), barriers.PLAN_EVERY, 1, false, nil,
        function() return { { cp = 3, type = 'onward', x = 300, y = 8, z = 0, arx = 1, ary = 0, count = 2 } } end)
      assert.is_nil(saved.checkpoints[old], 'not another route\'s')
    end)
    _G.jsonWriteFile, _G.jsonReadFile, barriers.SHOW_DEBUG = realWrite, realRead, false
    barriers.resetDump()
    assert(ok, err)
  end)

  it('tilts them to follow the ground sloping along them', function()
    local made = {}
    barriers.setGame({
      graph = function() return g end,
      make = function(b) local o = { b = b }; made[#made + 1] = o; return o end,
      move = function() end, remove = function() end, rebuild = function() end,
      range = function() return barriers.RANGE end,
      -- the ground rising 1 m in 10 to the east
      ground = function(x, y, z) return x / 10 end,
    })
    barriers.update(route, false, p(0, -100), 0.1, 1)
    assert.equal(3, #made)
    local slope = math.deg(math.atan(1 / 10))
    for _, o in ipairs(made) do
      local b = o.b
      -- the row across the road north runs east-west: tilted by the slope,
      -- rising towards the model's +x if that's east
      local r = math.rad(b.yaw)
      local east = math.cos(r) > 0
      assert.near(east and slope or -slope, b.tilt, 1e-6)
      assert.near(b.x / 10, b.z, 1e-6, 'its middle on the ground')
    end
  end)

  it('stands them level on ground too steep or uneven to trust', function()
    local made = {}
    barriers.setGame({
      graph = function() return g end,
      make = function(b) local o = { b = b }; made[#made + 1] = o; return o end,
      move = function() end, remove = function() end, rebuild = function() end,
      range = function() return barriers.RANGE end,
      ground = function(x, y, z) return x end,   -- 45 degrees
    })
    barriers.update(route, false, p(0, -100), 0.1, 1)
    for _, o in ipairs(made) do assert.is_true(o.b.tilt == nil or o.b.tilt == 0) end
  end)

  it('stands one partly on a bank level on the ground below it, not on the bank over the road', function()
    -- where the first barrier goes, on flat ground
    local made = {}
    local function game(ground)
      barriers.setGame({
        graph = function() return g end,
        make = function(b) local o = { b = b }; made[#made + 1] = o; return o end,
        move = function() end, remove = function() end, rebuild = function() end,
        range = function() return barriers.RANGE end,
        ground = ground,
      })
    end
    game(function(x, y, z) return 0 end)
    barriers.update(route, false, p(0, -100), 0.1, 1)
    local first = made[1].b
    assert.is_not_nil(first.ax)
    -- again, with a bank 1.5 m up from just short of its middle on towards
    -- its +ax end: its middle and that end on the bank, the other on the road
    barriers.clear(); made = {}
    local function along(x, y) return (x - first.x) * first.ax + (y - first.y) * first.ay end
    game(function(x, y, z) return along(x, y) > -0.5 and 1.5 or 0 end)
    barriers.update(route, false, p(0, -100), 0.1, 1)
    for _, o in ipairs(made) do
      if math.abs(o.b.x - first.x) < 1e-6 and math.abs(o.b.y - first.y) < 1e-6 then
        assert.near(0, o.b.z, 1e-6, 'on the road, not on the bank')
        assert.is_true(o.b.tilt == nil or o.b.tilt == 0)
      end
    end
  end)

  it('plans again after a rebase, moving them', function()
    barriers.update(route, false, p(0, -100), 0.1, 1)
    local shifted = {}
    for id, n in pairs(g.nodes) do n.pos = { x = n.pos.x + 10, y = n.pos.y, z = 0 } end
    g.index = nil   -- (the game's graph is searched afresh in the new frame)
    for i, c in ipairs(route) do shifted[i] = cp(c.pos.x + 10, c.pos.y) end
    barriers.update(shifted, false, p(10, -100), 0.01, 2)
    assert.equal(3, moved)
    assert.equal(3, barriers.count())
  end)

  it('keeps them while the roads there aren\'t known, and removes them out of range', function()
    barriers.update(route, false, p(0, -100), 0.1, 1)
    local real = g
    g = nil
    barriers.update(route, false, p(0, -100), barriers.PLAN_EVERY, 1)
    assert.equal(3, barriers.count(), 'kept')
    g = real
    barriers.update(route, false, p(0, barriers.RANGE + barriers.RANGE_KEEP + 10), barriers.PLAN_EVERY, 1)
    assert.equal(0, barriers.count())
    assert.equal(3, removed)
  end)

  it('keeps them when a plan finds nothing (the roads streaming), not when the checkpoint moved', function()
    barriers.update(route, false, p(0, -100), 0.1, 1)
    local real = g
    g = { nodes = { A = { pos = { x = 5, y = 5, z = 0 }, radius = 4, links = {} } } }   -- roads round it gone
    barriers.update(route, false, p(0, -100), barriers.PLAN_EVERY, 1)
    assert.equal(3, barriers.count(), 'kept')
    g = real
    -- the checkpoint moved 100 m north, off the junction (editing it)
    local moved = { route[1], cp(0, 100), route[3] }
    barriers.update(moved, false, p(0, -100), barriers.PLAN_EVERY, 1)
    assert.equal(0, barriers.count())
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
