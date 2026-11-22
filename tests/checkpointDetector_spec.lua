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

  it('checks the height tolerance', function()
    assert.is_nil(gd.crossing(checkpoint, p(0, -9, 6), p(0, -1, 6)))
    assert.truthy(gd.crossing(checkpoint, p(0, -9, 4), p(0, -1, 4)))
    local loose = { pos = checkpoint.pos, width = 10, heightTol = math.huge }
    assert.truthy(gd.crossing(loose, p(0, -9, 60), p(0, -1, 60)))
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
    assert.is_nil(gd.crossing(checkpoint, p(0, -20, 6), p(0, 0, 6), north))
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

describe('start wall', function()
  -- an 8 m start at the origin, heading north: the wall runs across y = 4,
  -- 16 m wide, 20 cm thick
  local start = { pos = p(0, 0), width = 8 }
  local wall = gd.wall(start, { x = 0, y = 1 })
  local car = { dx = 0, dy = 0, fwd = { x = 0, y = 1 }, halfLength = 2.2, halfWidth = 0.9 }

  it('sits at the front edge of the start, twice as wide as it', function()
    assert.near(4, wall.center.y, 1e-9)
    assert.near(8, wall.halfWidth, 1e-9)
  end)

  it('is touched once any part of the car reaches its back face', function()
    -- bumper 2.2 m ahead of the centre; the back face is at 4 - 0.1
    assert.is_false(gd.touchesWall(wall, p(0, 3.9 - 2.2 - 0.01), car))
    assert.is_true(gd.touchesWall(wall, p(0, 3.9 - 2.2 + 0.01), car))
    -- a car past the wall is touching it too
    assert.is_true(gd.touchesWall(wall, p(0, 10), car))
  end)

  it('counts the car corners, and only within its width', function()
    -- turned 90 degrees, the car's side faces the wall: its half width counts
    local side = { dx = 0, dy = 0, fwd = { x = 1, y = 0 }, halfLength = 2.2, halfWidth = 0.9 }
    assert.is_false(gd.touchesWall(wall, p(0, 3.9 - 0.9 - 0.01), side))
    assert.is_true(gd.touchesWall(wall, p(0, 3.9 - 0.9 + 0.01), side))
    -- beyond the wall's ends, nothing to touch
    assert.is_false(gd.touchesWall(wall, p(9, 5), car))
  end)

  it('is 1.25 m tall', function()
    assert.near(1.25, wall.height, 1e-9)
  end)

  it('knows when more than half the car is through it', function()
    -- the wall's centre line is y = 4
    assert.is_false(gd.halfThroughWall(wall, p(0, 3.9), car))
    assert.is_true(gd.halfThroughWall(wall, p(0, 4.1), car))
    -- measured from the footprint's centre, not the car's position
    local offset = { dx = 0, dy = 1, fwd = { x = 0, y = 1 }, halfLength = 2.2, halfWidth = 0.9 }
    assert.is_true(gd.halfThroughWall(wall, p(0, 3.5), offset))
  end)

  it('follows the start heading', function()
    local east = gd.wall(start, { x = 1, y = 0 })
    assert.is_true(gd.touchesWall(east, p(4, 0)))
    assert.is_false(gd.touchesWall(east, p(0, 4)))
  end)
end)

describe('finish line', function()
  -- an 8 m finish at the origin
  local finish = { pos = p(0, 0), width = 8 }
  local car = { dx = 0, dy = 0, fwd = { x = 0, y = 1 }, halfLength = 2.2, halfWidth = 0.9 }

  it('stands on the edge of the finish nearest the car, square to it, twice as wide', function()
    local l = gd.finishLine(finish, p(0, -100), nil, nil)
    assert.near(0, l.center.x, 1e-9); assert.near(-4, l.center.y, 1e-9)
    assert.near(0, l.dir.x, 1e-9); assert.near(1, l.dir.y, 1e-9)
    assert.near(8, l.halfWidth, 1e-9)
    assert.is_nil(l.frozen)
  end)

  it('swings round the finish as the car moves', function()
    local l = gd.finishLine(finish, p(100, 0), nil, nil)    -- the car to the east
    assert.near(4, l.center.x, 1e-9); assert.near(0, l.center.y, 1e-9)
    assert.near(-1, l.dir.x, 1e-9)
  end)

  it('uses the car direction right on top of the finish', function()
    local l = gd.finishLine(finish, p(0.1, 0), { x = 0, y = 1 }, nil)
    assert.near(-4, l.center.y, 1e-9)
  end)

  it('stops turning within 20 m of the finish, and turns again beyond 30 m', function()
    local held = gd.finishLine(finish, p(0, -30), nil, nil)       -- 26 m from the edge
    assert.is_nil(held.frozen)
    held = gd.finishLine(finish, p(0, -23.9), nil, held)          -- 19.9 m: frozen, facing north
    assert.is_true(held.frozen)
    local l = gd.finishLine(finish, p(20, -5), nil, held)         -- off to the side, still close
    assert.near(-4, l.center.y, 1e-9); assert.near(1, l.dir.y, 1e-9)
    l = gd.finishLine(finish, p(30, 0), nil, l)                   -- 26 m east: still held
    assert.near(1, l.dir.y, 1e-9)
    l = gd.finishLine(finish, p(35, 0), nil, l)                   -- 31 m east: turns to face the car
    assert.near(-1, l.dir.x, 1e-9); assert.is_nil(l.frozen)
  end)

  it('is finished once any part of the car touches the line, timed inside the frame', function()
    local l = gd.finishLine(finish, p(0, -100), nil, nil)
    -- the near face is at -4.1; the bumper 2.2 m ahead of the centre
    assert.is_nil(gd.lineCrossing(l, p(0, -7), p(0, -6.4), car))
    local f = gd.lineCrossing(l, p(0, -6.4), p(0, -6.2), car)
    assert.near(0.5, f, 1e-9)
  end)

  it('counts a car clipping the end of the line', function()
    local l = gd.finishLine(finish, p(0, -100), nil, nil)
    -- the car's centre 8.5 m to the side: its left side (0.9 m) reaches 7.6 m, inside the 8 m half-width
    assert.truthy(gd.lineCrossing(l, p(8.5, -7), p(8.5, -3), car))
    -- 9 m to the side misses
    assert.is_nil(gd.lineCrossing(l, p(9, -7), p(9, -3), car))
  end)

  it('does not count passing over it on a bridge', function()
    local l = gd.finishLine(finish, p(0, -100), nil, nil)
    assert.is_nil(gd.lineCrossing(l, p(0, -7, 12), p(0, -3, 12), car))
  end)
end)

describe('placing the car at the start', function()
  -- an 8 m start at the origin heading north: the wall's back face at y = 3.9
  local wall = gd.wall({ pos = p(0, 0), width = 8 }, { x = 0, y = 1 })

  it('puts the front of the footprint just behind the wall, centred', function()
    local car = { dx = 0, dy = 0, fwd = { x = 0, y = 1 }, halfLength = 2.2, halfWidth = 0.9 }
    local at = gd.startPlacement(wall, car, 0.15)
    assert.near(0, at.x, 1e-9)
    assert.near(3.9 - 0.15 - 2.2, at.y, 1e-9)
  end)

  it('allows for the footprint being off the car position, whichever way the car faces now', function()
    -- the box centre 0.5 m ahead of and 0.1 m right of the car's position, the car facing east
    local car = { dx = 0.5, dy = -0.1, fwd = { x = 1, y = 0 }, halfLength = 2.2, halfWidth = 0.9 }
    local at = gd.startPlacement(wall, car, 0.15)
    -- turned north: the box centre is 0.5 m north and 0.1 m east of the car
    assert.near(-0.1, at.x, 1e-9)
    assert.near(3.9 - 0.15 - 2.2 - 0.5, at.y, 1e-9)
    -- and the car set down there doesn't touch the wall
    local placed = { dx = 0.1, dy = 0.5, fwd = { x = 0, y = 1 }, halfLength = 2.2, halfWidth = 0.9 }
    assert.is_false(gd.touchesWall(wall, at, placed))
    assert.is_true(gd.touchesWall(wall, { x = at.x, y = at.y + 0.16 }, placed))
  end)
end)
