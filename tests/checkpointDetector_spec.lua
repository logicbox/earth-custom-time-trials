local gd = require('earthTimeTrial/checkpointDetector')

-- A 10 m checkpoint cylinder (radius 5) at the origin.
local checkpoint = { pos = { x = 0, y = 0, z = 0 }, width = 10 }

local function p(x, y, z) return { x = x, y = y, z = z or 0 } end

describe('crossing', function()
  it('detects entering the cylinder and where it happened', function()
    -- from 9 m south to 1 m south: touches the edge at 5 m, half way
    assert.near(0.5, gd.crossing(checkpoint, p(0, -9), p(0, -1)), 1e-9)
  end)

  it('counts from any direction', function()
    assert.near(0.5, gd.crossing(checkpoint, p(9, 0), p(1, 0)), 1e-9)
    assert.near(0.5, gd.crossing(checkpoint, p(0, 9), p(0, 1)), 1e-9)
  end)

  it('ignores a move that does not reach the edge', function()
    assert.is_nil(gd.crossing(checkpoint, p(0, -20), p(0, -6)))
  end)

  it('ignores a move that passes beside it', function()
    assert.is_nil(gd.crossing(checkpoint, p(5.1, -10), p(5.1, 10)))
    assert.truthy(gd.crossing(checkpoint, p(4.9, -10), p(4.9, 10)))
  end)

  it('ignores a move away from it', function()
    assert.is_nil(gd.crossing(checkpoint, p(0, -6), p(0, -20)))
  end)

  it('returns 0 when the move starts inside', function()
    assert.equal(0, gd.crossing(checkpoint, p(0, 1), p(0, 3)))
  end)

  it('catches a fast car going right through in one frame', function()
    -- 300 km/h at 10 fps: 8.3 m per frame, in one side and out the other
    assert.near((10 - 5) / 20, gd.crossing(checkpoint, p(0, -10), p(0, 10)), 1e-9)
  end)

  it('checks the height: the tolerance below, its own height above', function()
    local below, above = gd.HEIGHT_TOL, gd.HEIGHT_ABOVE
    assert.is_nil(gd.crossing(checkpoint, p(0, -9, -below - 1), p(0, -1, -below - 1)))
    assert.truthy(gd.crossing(checkpoint, p(0, -9, -below + 1), p(0, -1, -below + 1)))
    assert.truthy(gd.crossing(checkpoint, p(0, -9, above - 1), p(0, -1, above - 1)))   -- a jump through it
    assert.is_nil(gd.crossing(checkpoint, p(0, -9, above + 1), p(0, -1, above + 1)))   -- a bridge over it
    local loose = { pos = checkpoint.pos, width = 10, heightTol = math.huge }
    assert.truthy(gd.crossing(loose, p(0, -9, -above * 2), p(0, -1, -above * 2)))
  end)

  it('works for a cylinder away from the origin', function()
    local c = { pos = p(100, 50), width = 8 }
    assert.truthy(gd.crossing(c, p(90, 51), p(101, 51)))
    assert.is_nil(gd.crossing(c, p(90, 55), p(110, 55)))
  end)
end)

describe('crossing with the car footprint', function()
  -- a car 4 m long and 2 m wide (half 2 x 1), driving north, its footprint
  -- centred on its position; the checkpoint has radius 5
  local north = { dx = 0, dy = 0, fwd = { x = 0, y = 1 }, halfLength = 2, halfWidth = 1 }
  local P = gd.PENETRATION

  it('counts clipping the edge by the threshold', function()
    -- passing with the car's side just over the threshold inside the circle
    local x = 5 + 1 - P - 0.005
    assert.truthy(gd.crossing(checkpoint, p(x, -10), p(x, 10), north))
    -- the car's centre point alone would be far outside
    assert.is_nil(gd.crossing(checkpoint, p(x, -10), p(x, 10)))
  end)

  it('does not count less than the threshold inside', function()
    local x = 5 + 1 - P + 0.005
    assert.is_nil(gd.crossing(checkpoint, p(x, -10), p(x, 10), north))
  end)

  it('times the moment the front of the car gets the threshold in', function()
    -- head on from 20 m south: the bumper (2 m ahead of the centre) is P
    -- inside when the centre is at y = -(5 - P) - 2
    local f = gd.crossing(checkpoint, p(0, -20), p(0, 0), north)
    assert.near((20 - (5 - P) - 2) / 20, f, 1e-9)
  end)

  it('rounds the corners', function()
    -- passing diagonally by the car's front-right corner: counts only once
    -- that corner itself is the threshold inside the circle
    local k = (5 - P + 0.005) / math.sqrt(2)   -- corner just short of P in
    local cx, cy = -(k + 1), -(k + 2)           -- centre that puts the corner there
    assert.is_nil(gd.crossing(checkpoint, p(cx - 10, cy), p(cx, cy), north))
    k = (5 - P - 0.005) / math.sqrt(2)
    cx, cy = -(k + 1), -(k + 2)
    assert.truthy(gd.crossing(checkpoint, p(cx - 10, cy), p(cx, cy), north))
  end)

  it('turns the footprint with the car', function()
    -- the same car driving east: 4 m long east-west, so it reaches only 1 m
    -- north of its centre; passing just under 6 m south of the checkpoint's
    -- centre, it needs the threshold of overlap
    local east = { dx = 0, dy = 0, fwd = { x = 1, y = 0 }, halfLength = 2, halfWidth = 1 }
    assert.is_nil(gd.crossing(checkpoint, p(-10, -(6 - P + 0.005)), p(10, -(6 - P + 0.005)), east))
    assert.truthy(gd.crossing(checkpoint, p(-10, -(6 - P - 0.005)), p(10, -(6 - P - 0.005)), east))
  end)

  it('uses the footprint centre, not the car position', function()
    -- the footprint's centre 3 m east of the car's position
    local offset = { dx = 3, dy = 0, fwd = { x = 0, y = 1 }, halfLength = 2, halfWidth = 1 }
    assert.truthy(gd.crossing(checkpoint, p(-(9 - P - 0.005), -10), p(-(9 - P - 0.005), 10), offset))
    assert.is_nil(gd.crossing(checkpoint, p(8.5, -10), p(8.5, 10), offset))
  end)

  it('still checks the height', function()
    local z = gd.HEIGHT_ABOVE + 1
    assert.is_nil(gd.crossing(checkpoint, p(0, -20, z), p(0, 0, z), north))
  end)
end)

describe('inside', function()
  it('accepts a car within the radius and height', function()
    assert.is_true(gd.inside(checkpoint, p(3, -3)))
  end)
  it('rejects a car outside the radius or too high', function()
    assert.is_false(gd.inside(checkpoint, p(4, -4)))
    assert.is_false(gd.inside(checkpoint, p(0, 0, 6)))
  end)
end)

describe('start line', function()
  local start = { pos = p(0, 0), width = 8 }

  it('runs across the front edge of the start, along its heading', function()
    local line = gd.startLine(start, { x = 0, y = 1 })
    assert.near(0, line.center.x, 1e-9); assert.near(4, line.center.y, 1e-9)
    local east = gd.startLine(start, { x = 1, y = 0 })
    assert.near(4, east.center.x, 1e-9); assert.near(0, east.center.y, 1e-9)
    assert.near(1, east.dir.x, 1e-9)
  end)
end)

describe('placing the car at the start', function()
  -- an 8 m start at the origin heading north: the start line at y = 4
  local line = gd.startLine({ pos = p(0, 0), width = 8 }, { x = 0, y = 1 })

  it('puts the front of the footprint just behind the start line, centred', function()
    local car = { dx = 0, dy = 0, fwd = { x = 0, y = 1 }, halfLength = 2.2, halfWidth = 0.9 }
    local at = gd.startPlacement(line, car, 0.25)
    assert.near(0, at.x, 1e-9)
    assert.near(4 - 0.25 - 2.2, at.y, 1e-9)
    assert.near(4 - gd.START_GAP - 2.2, gd.startPlacement(line, car).y, 1e-9)
  end)

  it('allows for the footprint being off the car position, whichever way the car faces now', function()
    -- the box centre 0.5 m ahead of and 0.1 m right of the car's position, the car facing east
    local car = { dx = 0.5, dy = -0.1, fwd = { x = 1, y = 0 }, halfLength = 2.2, halfWidth = 0.9 }
    local at = gd.startPlacement(line, car, 0.25)
    -- turned north: the box centre is 0.5 m north and 0.1 m east of the car,
    -- so the front of the box is 0.25 m behind the line, centred
    assert.near(-0.1, at.x, 1e-9)
    assert.near(4 - 0.25 - 2.2 - 0.5, at.y, 1e-9)
  end)
end)

describe('gates', function()
  -- a 10 m gate at the origin facing north: its line runs east-west, x -5..5
  local gate = { pos = { x = 0, y = 0, z = 0 }, width = 10, gate = { x = 0, y = 1 } }
  local PEN = gd.PENETRATION

  it('counts the car crossing the line, where it happened', function()
    assert.near(0.5, gd.crossing(gate, p(0, -1), p(0, 1)), 1e-9)
  end)

  it('counts from either side', function()
    assert.near(0.5, gd.crossing(gate, p(0, 1), p(0, -1)), 1e-9)
  end)

  it('ignores coming up to the line without crossing it, or passing beside it', function()
    assert.is_nil(gd.crossing(gate, p(0, -9), p(0, -0.01)))
    assert.is_nil(gd.crossing(gate, p(5.1, -1), p(5.1, 1)))
    assert.truthy(gd.crossing(gate, p(4.9, -1), p(4.9, 1)))
  end)

  it("doesn't count driving along beside the line, however close to its centre", function()
    -- a gate is a line, not a circle: 1 m south of it, east to west, is nothing
    assert.is_nil(gd.crossing(gate, p(-9, -1), p(9, -1)))
    assert.truthy(gd.crossing({ pos = gate.pos, width = 10 }, p(-9, -1), p(9, -1)))   -- a cylinder would
  end)

  it('counts any part of the footprint reaching over the line by PENETRATION', function()
    -- a 4 m long, 2 m wide car heading north, its centre on its position
    local shape = { fwd = { x = 0, y = 1 }, halfLength = 2, halfWidth = 1 }
    -- its nose (2 m ahead) reaches the line plus PENETRATION when the centre is 2 - PEN short of it
    local t = gd.crossing(gate, p(0, -4), p(0, 0), shape)
    assert.near((4 - 2 + PEN) / 4, t, 1e-9)
    -- clipping the gate's end: the car's side 1 m from its centre
    assert.truthy(gd.crossing(gate, p(5 + 1 - PEN * 2, -4), p(5 + 1 - PEN * 2, 4), shape))
    assert.is_nil(gd.crossing(gate, p(5 + 1, -4), p(5 + 1, 4), shape))
  end)

  it('keeps the height limits', function()
    local over, under = gd.HEIGHT_ABOVE + 1, -gd.HEIGHT_TOL - 1
    assert.is_nil(gd.crossing(gate, p(0, -1, over), p(0, 1, over)))
    assert.is_nil(gd.crossing(gate, p(0, -1, under), p(0, 1, under)))
    assert.truthy(gd.crossing(gate, p(0, -1, gd.HEIGHT_ABOVE - 1), p(0, 1, gd.HEIGHT_ABOVE - 1)))
  end)

  it('has its start zone behind and just past the line, within its width', function()
    assert.is_true(gd.inside(gate, p(0, -gd.START_BEHIND)))
    assert.is_true(gd.inside(gate, p(4.9, gd.START_AHEAD)))
    assert.is_false(gd.inside(gate, p(0, -gd.START_BEHIND - 0.1)))
    assert.is_false(gd.inside(gate, p(0, gd.START_AHEAD + 0.1)))
    assert.is_false(gd.inside(gate, p(5.1, 0)))
  end)

  it('puts a gate start\'s line on the gate itself', function()
    local line = gd.startLine(gate, { x = 0, y = 1 })
    assert.near(0, line.center.y, 1e-9)
  end)
end)
