local gd = require('earthTimeTrial/gateDetector')

-- A 12 m gate at the origin facing north.
local gate = { pos = { x = 0, y = 0, z = 0 }, dir = { x = 0, y = 1, z = 0 }, width = 12 }

local function p(x, y, z) return { x = x, y = y, z = z or 0 } end

describe('crossing', function()
  it('detects a forward crossing and where it happened', function()
    assert.near(0.25, gd.crossing(gate, p(0, -1), p(0, 3)), 1e-9)
  end)

  it('ignores a backward crossing', function()
    assert.is_nil(gd.crossing(gate, p(0, 3), p(0, -1)))
  end)

  it('ignores a move that does not reach the line', function()
    assert.is_nil(gd.crossing(gate, p(0, -5), p(0, -1)))
  end)

  it('ignores a crossing outside the posts', function()
    assert.is_nil(gd.crossing(gate, p(7, -1), p(7, 1)))
    assert.truthy(gd.crossing(gate, p(5.9, -1), p(5.9, 1)))
  end)

  it('uses the crossing point, not the end points, for the posts test', function()
    -- diagonal move that ends outside the posts but crosses between them
    assert.truthy(gd.crossing(gate, p(-2, -10), p(10, 10)))
  end)

  it('checks the height tolerance', function()
    assert.is_nil(gd.crossing(gate, p(0, -1, 6), p(0, 1, 6)))
    assert.truthy(gd.crossing(gate, p(0, -1, 4), p(0, 1, 4)))
    local loose = { pos = gate.pos, dir = gate.dir, width = 12, heightTol = math.huge }
    assert.truthy(gd.crossing(loose, p(0, -1, 60), p(0, 1, 60)))
  end)

  it('handles a fast car and a low frame rate', function()
    -- 300 km/h at 10 fps: 8.3 m per frame
    assert.near(0.5, gd.crossing(gate, p(0, -4.15), p(0, 4.15)), 1e-9)
  end)

  it('works for a gate facing another way', function()
    local east = { pos = p(100, 50), dir = { x = 1, y = 0, z = 0 }, width = 10 }
    assert.truthy(gd.crossing(east, p(99, 52), p(101, 52)))
    assert.is_nil(gd.crossing(east, p(101, 52), p(99, 52)))
  end)
end)

describe('inBox', function()
  it('accepts a car just behind the line', function()
    assert.is_true(gd.inBox(gate, p(0, -5), 12, 2))
  end)
  it('rejects a car too far back, too far past or to the side', function()
    assert.is_false(gd.inBox(gate, p(0, -13), 12, 2))
    assert.is_false(gd.inBox(gate, p(0, 3), 12, 2))
    assert.is_false(gd.inBox(gate, p(7, -5), 12, 2))
  end)
end)

describe('posts', function()
  it('puts the posts either side of travel', function()
    local l, r = gd.posts(gate)
    assert.near(-6, l.x, 1e-9); assert.near(6, r.x, 1e-9)
  end)
end)
