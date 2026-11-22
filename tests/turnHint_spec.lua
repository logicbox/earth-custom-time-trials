local turnHint = require('earthTimeTrial/turnHint')

local function p(x, y) return { x = x, y = y } end

describe('turnHint', function()
  -- the next checkpoint at the origin; the car 100 m south of it, heading north
  local car, north = p(0, -100), { x = 0, y = 1 }

  it('says ahead when the route carries straight on', function()
    local h = turnHint.hint(car, north, p(0, 0), p(5, 200))
    assert.equal('ahead', h.kind)
    assert.near(math.deg(math.atan2(5, 200)), h.angle, 1e-9)
  end)

  it('says right or left, positive to the right', function()
    local r = turnHint.hint(car, north, p(0, 0), p(100, 0))
    assert.equal('right', r.kind); assert.near(90, r.angle, 1e-9)
    local l = turnHint.hint(car, north, p(0, 0), p(-100, 20))
    assert.equal('left', l.kind); assert.truthy(l.angle < 0)
  end)

  it('says back for a hairpin', function()
    local h = turnHint.hint(car, north, p(0, 0), p(10, -150))
    assert.equal('back', h.kind)
    assert.truthy(math.abs(h.angle) > 135)
  end)

  it('reads the same from any direction of approach', function()
    -- approach from the east heading west: the next leg runs north, a right turn
    local h = turnHint.hint(p(100, 0), { x = -1, y = 0 }, p(0, 0), p(0, 100))
    assert.equal('right', h.kind); assert.near(90, h.angle, 1e-9)
    -- the same leg approached from the west heading east is a left turn
    local h2 = turnHint.hint(p(-100, 0), { x = 1, y = 0 }, p(0, 0), p(0, 100))
    assert.equal('left', h2.kind); assert.near(-90, h2.angle, 1e-9)
  end)

  it('measures against the approach line, not where the car happens to point', function()
    -- the car is swerving (pointing north-east) on its way in from the south
    local h = turnHint.hint(car, { x = 0.7071, y = 0.7071 }, p(0, 0), p(100, 0))
    assert.near(90, h.angle, 1e-9)
  end)

  it('uses the car direction when close to the checkpoint', function()
    -- 5 m away, slightly to the side: the approach line would say 'left'-ish,
    -- the car (heading north) says the next leg is a right turn
    local h = turnHint.hint(p(4, -3), north, p(0, 0), p(100, 0))
    assert.near(90, h.angle, 1e-9)
  end)

  it('gives nothing when the two checkpoints are in the same place', function()
    assert.is_nil(turnHint.hint(car, north, p(0, 0), p(0, 0)))
  end)

  it('classifies angles', function()
    assert.equal('ahead', turnHint.kind(30)); assert.equal('right', turnHint.kind(31))
    assert.equal('left', turnHint.kind(-135)); assert.equal('back', turnHint.kind(-136))
  end)
end)
