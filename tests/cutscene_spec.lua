local cutscene = require('earthTimeTrial/cutscene')

local car = { x = 100, y = 200, z = 10 }
local north = { x = 0, y = 1 }

-- a stand-in for math.random: the values given, in turn
local function seq(...)
  local v, i = { ... }, 0
  return function() i = i % #v + 1; return v[i] end
end

local function dist(a, b)
  local dx, dy, dz = a.x - b.x, a.y - b.y, (a.z or 0) - (b.z or 0)
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

describe('cutscene', function()
  it('lasts its two shots, then is over', function()
    local c = cutscene.new(seq(0.5))
    assert.equal(cutscene.SHOT1 + cutscene.SHOT2, cutscene.duration())
    assert.equal(1, cutscene.at(c, 0, car, north).shot)
    assert.equal(2, cutscene.at(c, cutscene.SHOT1, car, north).shot)
    assert.is_nil(cutscene.at(c, cutscene.duration(), car, north))
  end)

  it('starts high behind the car, looking down at it', function()
    local c = cutscene.new(seq(0.5))   -- (straight behind: off1 0)
    local f = cutscene.at(c, 0, car, north)
    assert.near(car.z + cutscene.HIGH_UP, f.eye.z, 1e-9)
    assert.near(car.y - cutscene.HIGH_BACK, f.eye.y, 1e-9)   -- behind: south, facing north
    assert.near(car.x, f.eye.x, 1e-9)
    -- the look point is along the line to the car
    local ex, ey, ez = car.x - f.eye.x, car.y - f.eye.y, car.z - f.eye.z
    local lx, ly, lz = f.look.x - f.eye.x, f.look.y - f.eye.y, f.look.z - f.eye.z
    local cross = math.sqrt((ey * lz - ez * ly) ^ 2 + (ez * lx - ex * lz) ^ 2 + (ex * ly - ey * lx) ^ 2)
    assert.near(0, cross / (dist(f.eye, car) * dist(f.eye, f.look)), 1e-9)
  end)

  it('ends the first shot low behind, looking level past the car', function()
    local c = cutscene.new(seq(0.5))
    local f = cutscene.at(c, cutscene.SHOT1 - 1e-9, car, north)
    assert.near(car.z + cutscene.LOW_UP, f.eye.z, 1e-6)
    assert.near(cutscene.LOW_BACK, dist({ x = f.eye.x, y = f.eye.y }, { x = car.x, y = car.y }), 1e-6)
    assert.near(f.eye.z, f.look.z, 1e-3)    -- level: the horizon
    assert.truthy(f.look.y > car.y)        -- past the car, the way it faces
  end)

  it('swings round to nearly head on in the second shot, looking at the car', function()
    local c = cutscene.new(seq(0.9))   -- (right side, the largest quarter)
    local first = cutscene.at(c, cutscene.SHOT1, car, north)
    local last = cutscene.at(c, cutscene.duration() - 1e-9, car, north)
    for _, f in ipairs({ first, last }) do
      assert.near(cutscene.NEAR, dist({ x = f.eye.x, y = f.eye.y }, { x = car.x, y = car.y }), 1e-6)
      assert.near(car.z + cutscene.NEAR_UP, f.eye.z, 1e-9)
      assert.near(car.x, f.look.x, 1e-9); assert.near(car.y, f.look.y, 1e-9)
    end
    -- at a three-quarter to start with, in front and to one side
    local a = math.atan2(math.abs(first.eye.x - car.x), first.eye.y - car.y)
    assert.near(cutscene.QUARTER_MAX - 0.1 * (cutscene.QUARTER_MAX - cutscene.QUARTER_MIN), a, 1e-6)
    -- nearly head on at the end, on the same side
    local b = math.atan2(math.abs(last.eye.x - car.x), last.eye.y - car.y)
    assert.near(cutscene.END_MAX - 0.1 * (cutscene.END_MAX - cutscene.END_MIN), b, 1e-6)
    assert.truthy((first.eye.x - car.x) * (last.eye.x - car.x) > 0)
  end)

  it('picks its sides at random', function()
    local left = cutscene.new(seq(0.5, 0.1, 0.1, 0.5))
    local right = cutscene.new(seq(0.5, 0.9, 0.9, 0.5))
    assert.equal(-1, left.side2); assert.equal(1, right.side2)
    assert.near(-cutscene.SWING1, left.swing1, 1e-9); assert.near(cutscene.SWING1, right.swing1, 1e-9)
    local l = cutscene.at(left, cutscene.SHOT1, car, north)
    local r = cutscene.at(right, cutscene.SHOT1, car, north)
    assert.truthy((l.eye.x - car.x) * (r.eye.x - car.x) < 0)   -- opposite front quarters
  end)
end)
