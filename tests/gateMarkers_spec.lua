local gm = require('earthTimeTrial/gateMarkers')

-- A stand-in for the game's race marker: records what's done to it.
local made
local function fakeFactory()
  local m = { placed = 0, modes = {}, updates = 0, cleared = false }
  function m:setToCheckpoint(wp) self.placed = self.placed + 1; self.wp = wp end
  function m:setMode(mode) self.modes[#self.modes + 1] = mode; self.mode = mode end
  function m:update() self.updates = self.updates + 1 end
  function m:clearMarkers() self.cleared = true end
  made[#made + 1] = m
  return m
end

local function frame(wants)
  gm.beginFrame()
  for _, w in ipairs(wants) do gm.want(w[1], w[2], w[3] or 8, w[4], w[5] or 'default') end
  gm.endFrame(1 / 60, 1 / 60)
end

local function p(x, y, z) return { x = x, y = y, z = z or 0 } end

-- the marker made for the gate at y (markers are made in no set order)
local function at(y)
  for _, m in ipairs(made) do if m.wp.pos.y == y then return m end end
end

describe('gateMarkers', function()
  before_each(function()
    made = {}
    gm.setFactory(fakeFactory)
    gm.clear()
  end)

  it('makes a marker for each gate wanted, placed, coloured and updated', function()
    frame({ { 'cp1', p(1, 2, 3), 10, { x = 0, y = 1 }, 'start' }, { 'cp2', p(5, 5), 8, nil, 'default' } })
    assert.equal(2, gm.count())
    local a = at(2)
    assert.equal(5, a.wp.radius); assert.equal(3, a.wp.pos.z)
    assert.equal(1, a.wp.normal.y)
    assert.equal('start', a.mode); assert.equal(1, a.updates)
    assert.is_nil(at(5).wp.normal)   -- no direction: it turns to the camera
  end)

  it('keeps a marker from frame to frame, moving or recolouring it only when that changed', function()
    frame({ { 'cp1', p(0, 0) } })
    frame({ { 'cp1', p(0, 0) } })
    local m = made[1]
    assert.equal(1, #made); assert.equal(1, m.placed); assert.equal(1, #m.modes); assert.equal(2, m.updates)
    frame({ { 'cp1', p(0, 0 + gm.MOVE_EPS * 2), 8, nil, 'next' } })   -- a rebase moved it; now the one after
    assert.equal(2, m.placed); assert.equal('next', m.mode)
  end)

  it('removes a marker no longer wanted, and all of them on clear', function()
    frame({ { 'cp1', p(0, 0) }, { 'cp2', p(0, 10) } })
    local one, two = at(0), at(10)
    frame({ { 'cp2', p(0, 10) } })
    assert.is_true(one.cleared); assert.is_false(two.cleared); assert.equal(1, gm.count())
    gm.clear()
    assert.is_true(two.cleared); assert.equal(0, gm.count())
  end)

  it('does nothing without the game\'s markers', function()
    gm.setFactory(function() return nil end)
    frame({ { 'cp1', p(0, 0) } })
    assert.equal(0, gm.count())
  end)
end)
