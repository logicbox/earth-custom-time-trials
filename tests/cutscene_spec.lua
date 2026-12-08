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

  it('starts high behind the car, off to one side, looking down at it', function()
    local c = cutscene.new(seq(0.5))
    local f = cutscene.at(c, 0, car, north)
    assert.near(car.z + cutscene.HIGH_UP, f.eye.z, 1e-9)
    assert.near(cutscene.HIGH_BACK, dist({ x = f.eye.x, y = f.eye.y }, { x = car.x, y = car.y }), 1e-9)
    -- round from straight behind (south, facing north) by its offset
    local off = math.atan2(f.eye.x - car.x, -(f.eye.y - car.y))
    assert.near(math.abs(c.off1), math.abs(off), 1e-9)
    assert.truthy(math.abs(c.off1) >= cutscene.OFF1_MIN and math.abs(c.off1) <= cutscene.OFF1)
    -- the look point is along the line to the car
    local ex, ey, ez = car.x - f.eye.x, car.y - f.eye.y, car.z - f.eye.z
    local lx, ly, lz = f.look.x - f.eye.x, f.look.y - f.eye.y, f.look.z - f.eye.z
    local cross = math.sqrt((ey * lz - ez * ly) ^ 2 + (ez * lx - ex * lz) ^ 2 + (ex * ly - ey * lx) ^ 2)
    assert.near(0, cross / (dist(f.eye, car) * dist(f.eye, f.look)), 1e-9)
  end)

  -- the angle (radians) between the way the eye looks and the way to the car
  local function offView(f)
    local ex, ey, ez = car.x - f.eye.x, car.y - f.eye.y, car.z - f.eye.z
    local lx, ly, lz = f.look.x - f.eye.x, f.look.y - f.eye.y, f.look.z - f.eye.z
    local d = (ex * lx + ey * ly + ez * lz) / (dist(f.eye, car) * dist(f.eye, f.look))
    return math.acos(math.max(-1, math.min(1, d)))
  end

  it('ends the first shot lower, the view risen but the car still in the frame', function()
    local c = cutscene.new(seq(0.5))
    local f = cutscene.at(c, cutscene.SHOT1 - 1e-9, car, north)
    assert.near(car.z + cutscene.LOW_UP, f.eye.z, 1e-6)
    assert.near(cutscene.LOW_BACK, dist({ x = f.eye.x, y = f.eye.y }, { x = car.x, y = car.y }), 1e-6)
    local down = math.atan2(cutscene.LOW_UP, cutscene.LOW_BACK)
    local keep = math.rad(cutscene.FOV) / 2 * cutscene.KEEP
    assert.near(math.min(down, keep), offView(f), 1e-6)            -- the car below the middle, in frame
    assert.truthy(offView(f) < math.rad(cutscene.FOV) / 2)
    assert.truthy(f.look.z > car.z + cutscene.LOW_UP - cutscene.HORIZON * math.sin(down))   -- risen from the car
    -- and all through it
    for t = 0, cutscene.SHOT1 - 0.1, 0.25 do
      assert.truthy(offView(cutscene.at(c, t, car, north)) < math.rad(cutscene.FOV) / 2)
    end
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
    -- (in turn: shot 1's side and how far, its swing, shot 2's side, its start and end)
    local left = cutscene.new(seq(0.1, 0.5, 0.1, 0.1, 0.5, 0.5))
    local right = cutscene.new(seq(0.9, 0.5, 0.9, 0.9, 0.5, 0.5))
    assert.truthy(left.off1 < 0); assert.truthy(right.off1 > 0)
    assert.equal(-1, left.side2); assert.equal(1, right.side2)
    assert.near(-cutscene.SWING1, left.swing1, 1e-9); assert.near(cutscene.SWING1, right.swing1, 1e-9)
    local l1, r1 = cutscene.at(left, 0, car, north), cutscene.at(right, 0, car, north)
    assert.truthy((l1.eye.x - car.x) * (r1.eye.x - car.x) < 0)   -- shot 1 from opposite sides
    local l = cutscene.at(left, cutscene.SHOT1, car, north)
    local r = cutscene.at(right, cutscene.SHOT1, car, north)
    assert.truthy((l.eye.x - car.x) * (r.eye.x - car.x) < 0)   -- opposite front quarters
  end)

  it('has random numbers of its own', function()
    local seen = {}
    for _ = 1, 20 do
      local x = cutscene.random()
      assert.truthy(x >= 0 and x < 1)
      seen[x] = true
    end
    local n = 0
    for _ in pairs(seen) do n = n + 1 end
    assert.truthy(n > 15)
  end)

  it('sets the finish shot side on to the way the car is going, tracking it', function()
    local east = { x = 30, y = 0 }   -- (going east, though facing north: the way it goes counts)
    local right = cutscene.sideOf(east, north, 1)
    assert.near(0, right.x, 1e-9); assert.near(-1, right.y, 1e-9)   -- right of east: south
    local left = cutscene.sideOf(east, north, -1)
    assert.near(1, left.y, 1e-9)
    -- barely moving: the way it faces
    local still = cutscene.sideOf({ x = 0.1, y = 0 }, north, 1)
    assert.near(1, still.x, 1e-9); assert.near(0, still.y, 1e-9)
    -- the eye keeps its offset as the car goes on, looking at it
    local half = 0.9   -- (the car's half width: the gap is from its side)
    for _, at in ipairs({ car, { x = car.x + 50, y = car.y, z = car.z + 3 } }) do
      local f = cutscene.sideOn(at, right, half)
      assert.near(at.x, f.eye.x, 1e-9); assert.near(at.y - half - cutscene.SIDE_GAP, f.eye.y, 1e-9)
      assert.near(at.z + cutscene.SIDE_UP, f.eye.z, 1e-9)
      assert.near(at.x, f.look.x, 1e-9); assert.near(at.y, f.look.y, 1e-9)
    end
  end)
end)
