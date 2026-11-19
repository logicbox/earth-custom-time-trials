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
    local c = { pos = p(100, 50), width = 7.3 }
    assert.truthy(gd.crossing(c, p(90, 51), p(101, 51)))
    assert.is_nil(gd.crossing(c, p(90, 55), p(110, 55)))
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
