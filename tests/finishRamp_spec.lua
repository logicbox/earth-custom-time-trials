local ramp = require('earthTimeTrial/finishRamp')

-- A stand-in for the game: records what's spawned and removed.
local spawned, removed
local function fakeBackend(fail)
  return {
    spawn = function(pos, dir)
      if fail then error('no such vehicle') end
      spawned[#spawned + 1] = { pos = pos, dir = dir }
      return 100 + #spawned
    end,
    remove = function(id) removed[#removed + 1] = id end,
  }
end

local function p(x, y, z) return { x = x, y = y, z = z or 0 } end
local north = { x = 0, y = 1 }

describe('finishRamp', function()
  before_each(function()
    spawned, removed = {}, {}
    ramp.setBackend(fakeBackend())
  end)

  it('spawns nothing until the car is near the finish', function()
    ramp.update(p(0, 0), north, p(0, -ramp.SPAWN_WITHIN - 10))
    assert.equal(0, #spawned); assert.is_nil(ramp.id())
  end)

  it('spawns one ramp near the finish, past the line and facing the way the route arrives', function()
    local finish = p(10, 20, 5)
    ramp.update(finish, north, p(10, 0))
    ramp.update(finish, north, p(10, 10))   -- once only
    assert.equal(1, #spawned)
    local s = spawned[1]
    assert.near(10, s.pos.x, 1e-9); assert.near(20 + ramp.PAST_LINE, s.pos.y, 1e-9); assert.equal(5, s.pos.z)
    assert.equal(0, s.dir.x); assert.equal(1, s.dir.y)
    assert.equal(101, ramp.id())
  end)

  it('removes it on clear, and spawns again for the next run', function()
    ramp.update(p(0, 0), north, p(0, -10))
    ramp.clear()
    assert.equal(101, removed[1]); assert.is_nil(ramp.id())
    ramp.clear()   -- nothing left: nothing more removed
    assert.equal(1, #removed)
    ramp.update(p(0, 0), north, p(0, -10))
    assert.equal(2, #spawned)
  end)

  it('gives up after a failed spawn until cleared', function()
    local calls = 0
    local b = fakeBackend(true)
    local spawn = b.spawn
    b.spawn = function(...) calls = calls + 1; return spawn(...) end
    ramp.setBackend(b)
    ramp.update(p(0, 0), north, p(0, -10))
    ramp.update(p(0, 0), north, p(0, -10))
    assert.equal(1, calls); assert.is_nil(ramp.id())
    ramp.clear()
    ramp.update(p(0, 0), north, p(0, -10))
    assert.equal(2, calls)
  end)

  it('works out where its reference node goes so its box is centred on the spot, its bottom on the ground', function()
    -- a box 6 m long (along y), 4 m wide, 2 m tall, centred 3 m ahead of and
    -- 1 m left of the node it was spawned by, its bottom at the node's height
    local axes = { [0] = { x = 1, y = 0, z = 0 }, { x = 0, y = 1, z = 0 }, { x = 0, y = 0, z = 1 } }
    local box = {
      getCenter = function() return { x = 9, y = 23, z = 6 } end,
      getHalfExtents = function() return { x = 2, y = 3, z = 1 } end,
      getAxis = function(_, i) return axes[i] end,
    }
    local r = ramp.refFor(box, p(10, 20, 5), 0, 0, 100)
    assert.near(1, r.x, 1e-9); assert.near(-3, r.y, 1e-9); assert.near(100, r.z, 1e-9)
  end)
end)
