local roadSnap = require('earthTimeTrial/roadSnap')

-- a flat world: game x, y in m east and north of (0, 0); 1 degree = 100 km
local function deps(opts)
  opts = opts or {}
  return {
    toGame = function(lat, lon) return { x = lon * 1e5, y = lat * 1e5, z = 0 } end,
    toGeo = function(p) return p.y / 1e5, p.x / 1e5 end,
    closestEdge = opts.edge and function() return opts.edge[1], opts.edge[2] end,
    route = opts.route and function() return opts.route end,
    distance = function(a1, o1, a2, o2) return math.sqrt(((a2 - a1) * 1e5) ^ 2 + ((o2 - o1) * 1e5) ^ 2) end,
  }
end

describe('roadSnap', function()
  -- a road running east-west along y = 0
  local road = { { x = -100, y = 0 }, { x = 100, y = 0 } }

  it('projects onto a road segment, clamped to its ends', function()
    local qx, qy, d = roadSnap.projectOnEdge(road[1], road[2], 10, 7)
    assert.near(10, qx, 1e-9); assert.near(0, qy, 1e-9); assert.near(7, d, 1e-9)
    local ex, _, ed = roadSnap.projectOnEdge(road[1], road[2], 130, 0)
    assert.near(100, ex, 1e-9); assert.near(30, ed, 1e-9)
  end)

  it('moves a GPS point onto the nearest road in the graph, within 20 m', function()
    local lat, lon, how, d = roadSnap.snap({ lat = 12e-5, lon = 5e-5 }, deps({ edge = road }))
    assert.equal('road', how); assert.near(12, d, 1e-6)
    assert.near(0, lat, 1e-12); assert.near(5e-5, lon, 1e-12)
  end)

  it('takes the GPS route\'s end when the road is further or not loaded', function()
    local route = { version = 3, points = { { 0, 0 }, { 40e-5, 5e-5 } } }
    local lat, lon, how, d = roadSnap.snap({ lat = 0, lon = 5e-5, routeVersion = 3 }, deps({ route = route }))
    assert.equal('route', how); assert.near(40, d, 1e-6)
    assert.near(40e-5, lat, 1e-12); assert.near(5e-5, lon, 1e-12)
    -- the route is for another destination: kept as it is
    local _, _, how2 = roadSnap.snap({ lat = 0, lon = 5e-5, routeVersion = 4 }, deps({ route = route }))
    assert.is_nil(how2)
  end)

  it('waits while the GPS route is being planned', function()
    local none, why = roadSnap.snap({ lat = 0, lon = 0, planning = true }, deps())
    assert.is_nil(none); assert.equal('planning', why)
  end)

  it('leaves a road over 20 m away to the GPS route', function()
    local _, _, how = roadSnap.snap({ lat = 25e-5, lon = 5e-5 }, deps({ edge = road }))
    assert.is_nil(how)
  end)

  it('keeps a point with no road close by', function()
    local far = { { x = -100, y = 500 }, { x = 100, y = 500 } }
    local lat, lon, how = roadSnap.snap({ lat = 0, lon = 0 }, deps({ edge = far }))
    assert.is_nil(how); assert.equal(0, lat); assert.equal(0, lon)
  end)
end)
